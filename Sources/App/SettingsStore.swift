import HijackCore
import AppKit
import ApplicationServices
import ServiceManagement
import SwiftUI

// MARK: settings window — a view of ~/.config/hijack/config.json (the file stays the source of truth).
// Every change is written to the file at once; hand edits show up within a second.

enum RecordTarget: Equatable {
    case trigger
    case voiceKey(String)
}

struct SourceRow: Identifiable {
    let id: String, name: String
    let detectedKey: KeySpec?, userKey: KeySpec?, readsSettings: Bool
    let style: String
}

final class SettingsStore: ObservableObject {
    static let shared: SettingsStore = SettingsStore()

    @Published var triggerMode: String = "auto"
    @Published var stopOnAnyKey: Bool = true
    @Published var trigger: KeySpec?
    @Published var voiceInput: String = ""
    @Published var sources: [SourceRow] = []
    @Published var showMenuBarIcon: Bool = true
    @Published var showDockIcon: Bool = false
    @Published var launchAtLogin: Bool = false
    @Published var loginItemStatus: SMAppService.Status = .notRegistered  // review-5 #16: surfaces .requiresApproval
    @Published var language: String = "system"
    @Published var holdDelay: Double = 0.2
    @Published var restoreTimeout: Double = 5.0
    @Published var fallbackDelay: Double = 2.5
    @Published var trusted: Bool = false
    @Published var configError: String?
    @Published var recording: RecordTarget?
    @Published var live: String = ""  // what the engine is doing right now
    @Published var last: String = ""  // how the last dictation went

    private var timer: Timer?
    /// While the window is open: Accessibility permission and the running state have no file to watch.
    func startLive() {
        timer?.invalidate(); timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }
    func stopLive() { timer?.invalidate(); timer = nil }
    private var monitor: Any?

    init() {
        refresh()
        NotificationCenter.default.addObserver(forName: .hijackSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        NotificationCenter.default.addObserver(forName: .hijackActivity, object: nil, queue: .main) { [weak self] n in
            let phase = n.userInfo?["phase"] as? String ?? "", detail = n.userInfo?["detail"] as? String ?? ""
            switch phase {
            case "switching": self?.live = L("切到\(detail)…", "Switching to \(detail)…")
            case "listening": self?.live = L("正在听…", "Listening…")
            // FM-09: the voice tool's own mic has read "off" for 1s while the key is held (Engine.sampleWhileHeld).
            case "notListening": self?.live = L("\(detail)还没开始听…", "\(detail) isn't listening yet…")
            case "finishing": self?.live = L("说完了，等文字上屏…", "Done talking, waiting for the text…")
            default: self?.live = ""; self?.last = detail.isEmpty ? L("完成", "Done") : detail
            }
        }
    }

    var engine: Engine? { (NSApp.delegate as? AppDelegate)?.engine }
    var model: Model { Model.shared }

    // Pull everything from the config file (and the system) into the published copies.
    func refresh() {
        let c = Config.shared; c.reload()
        if voiceInput != c.voiceInput || triggerMode != c.triggerMode { stopRecording() }
        triggerMode = c.triggerMode; stopOnAnyKey = c.stopOnAnyKey; trigger = c.trigger
        voiceInput = c.voiceInput
        showMenuBarIcon = c.showMenuBarIcon; showDockIcon = c.showDockIcon; language = c.language
        holdDelay = c.holdDelay; restoreTimeout = c.restoreTimeout; fallbackDelay = c.fallbackDelay
        configError = c.errorText
        loginItemStatus = SMAppService.mainApp.status
        launchAtLogin = loginItemStatus == .enabled
        trusted = AXIsProcessTrusted()
        var rows = installedProviders()
        if !rows.contains(where: { $0.id == c.voiceInput }) {
            let configured = voiceProvider(for: c.voiceInput)
            if configured.isInstalled { rows.append(configured) }
        }
        if recording != nil, !rows.contains(where: { $0.id == c.voiceInput }) { stopRecording() }
        sources = rows.map { p in
            let d = p.detected()
            return SourceRow(
                id: p.id, name: p.name, detectedKey: d.key, userKey: c.voiceKeys[p.id], readsSettings: p.readsSettings,
                style: c.voiceStyles[p.id] ?? d.style ?? "hold")
        }
    }

    // Change the config file, then re-read it and apply side effects (icons).
    @discardableResult
    func edit(_ change: (Config) -> Void) -> Bool {
        stopRecording()
        let saved = Config.shared.edit(change)
        refresh()
        if saved { (NSApp.delegate as? AppDelegate)?.applyAppearance() }
        return saved
    }

    var currentSource: SourceRow? { sources.first { $0.id == voiceInput } }
    var currentName: String { currentSource?.name ?? model.voiceName }
    var follows: Bool { effectiveMode == "follow" }
    var followDetail: String {
        if model.provider.switchesInputSource {
            return L(
                "由\(currentName)启动听写，结束后 Hijack 切回原输入法。",
                "\(currentName) starts dictation. Hijack restores your input source when you finish.")
        }
        return L("由\(currentName)启动听写，输入法保持不变。", "\(currentName) starts dictation. Your input source stays the same.")
    }
    var effectiveTrigger: KeySpec { model.trigger }  // follow mode: the talk key, whatever `trigger` says (W11)
    /// What the draft `triggerMode` runs as (ADR 0025): the rows that depend on follow mode key off this, not the raw value.
    var effectiveMode: String { DictationMode.resolve(configured: triggerMode, toolTakesTalkKey: model.provider.takesTalkKeyItself) }
    var modeIsAuto: Bool { DictationMode.isAuto(triggerMode) }

    // MARK: key recording — any key, any combo, or a modifier alone (left/right told apart)

    func startRecording(_ target: RecordTarget) {
        stopRecording()
        guard currentSource != nil else { return }
        recording = target
        engine?.onKeyRecordingTimeout = { [weak self] in self?.stopRecording() }
        engine?.pauseForKeyRecording()
        var downModifier: Int?, sawOtherKey = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self, let target = self.recording else { return e }
            if e.type == .keyDown {
                sawOtherKey = true
                // Esc with no modifier cancels the recording.
                if e.keyCode == 53 && e.modifierFlags.intersection([.command, .control, .shift, .option, .function]).isEmpty {
                    self.stopRecording(); return nil
                }
                let flags = e.modifierFlags
                var mods = Set<Mod>()
                if flags.contains(.control) { mods.insert(.ctrl) }
                if flags.contains(.option) { mods.insert(.option) }
                if flags.contains(.shift) { mods.insert(.shift) }
                if flags.contains(.command) { mods.insert(.command) }
                if flags.contains(.function) && !(122...126).contains(Int(e.keyCode)) && Int(e.keyCode) < 96 { mods.insert(.fn) }
                self.finish(target, KeySpec(code: Int(e.keyCode), mods: mods))
                return nil
            }
            // flagsChanged: a modifier pressed and released on its own is the key itself
            let code = Int(e.keyCode)
            guard let n = KeySpec(code: code).named, n.flag != nil else { return nil }
            let isDown = n.device == 0 ? e.modifierFlags.contains(.function) : (UInt64(e.modifierFlags.rawValue) & n.device) != 0
            if isDown {
                downModifier = code; sawOtherKey = false
            } else if downModifier == code && !sawOtherKey {
                self.finish(target, KeySpec(code: code))
            }
            return nil
        }
    }

    private func finish(_ target: RecordTarget, _ key: KeySpec) {
        let saved = edit { config in
            switch target {
            case .trigger: config.trigger = key
            case .voiceKey(let id): config.voiceKeys[id] = key
            }
        }
        if saved { log("settings: recorded \(key.name) for \(target)") }
    }

    func stopRecording() {
        guard recording != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil; recording = nil; engine?.resumeFromKeyRecording()
    }
}
