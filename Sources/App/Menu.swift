import HijackCore
import AppKit
import ApplicationServices
import Carbon
import MetricKit
import ServiceManagement
import Sparkle

// MARK: menu (the whole UI)

/// Shown where an update control would be, in a build that has no update key.
var noUpdateKeyText: String { L("这个版本没有更新密钥，不能检查更新", "This build has no update key") }

/// Records what the last check found, so `hijack version` can print it. Sparkle keeps no such record itself.
final class UpdateRecorder: NSObject, SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        UserDefaults.standard.set(
            UpdateFound(display: item.displayVersionString, build: item.versionString).asDefaults, forKey: UpdateFound.defaultsKey)
    }
    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        UserDefaults.standard.removeObject(forKey: UpdateFound.defaultsKey)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let passwordRecovery = PasswordRecovery()
    let engine: Engine = Engine.live()
    let m: Model = .shared
    let menu: NSMenu = NSMenu()
    var item: NSStatusItem?
    var watch: SettingsWatch?
    /// In-app updates (Sparkle). One controller for the app's life; it owns the scheduled check.
    /// A build without SUPublicEDKey (the key file still the placeholder) has no updater: Sparkle would
    /// refuse to start and show an alert on every launch.
    static let hasUpdateKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
    let updateRecorder = UpdateRecorder()
    lazy var updater: SPUStandardUpdaterController? =
        AppDelegate.hasUpdateKey
        ? SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: updateRecorder, userDriverDelegate: nil) : nil
    let metricsRecorder = MetricsRecorder()

    func applicationDidFinishLaunching(_ n: Notification) {
        logInApp = true
        menu.delegate = self
        applyAppearance()
        // Pick up icon/Dock changes made from the CLI or a hand edit.
        // Settings apply when their files change (config, a voice tool's own settings): no polling.
        // The config folder must exist before the watch starts: the watch covers only folders that exist (FM-18).
        try? FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let watch = SettingsWatch(paths: [configURL] + voiceSettingsFiles) { [weak self] in
            Config.shared.reload(); self?.applyAppearance(); self?.engine.refresh()
            NotificationCenter.default.post(name: .hijackSettingsChanged, object: nil)
        }
        self.watch = watch
        trace("watching settings in \(watch.roots.joined(separator: ", "))")
        // Registered before start(): start() can post .hijackStateChanged before this function returns
        // (waiting for Accessibility, or the tap install itself), and the icon must see it (review-4 M1).
        NotificationCenter.default.addObserver(forName: .hijackStateChanged, object: nil, queue: .main) { [weak self] _ in
            self?.updateIcon()
        }
        engine.start()
        _ = updater  // created now, so the scheduled check starts at launch
        MXMetricManager.shared.add(metricsRecorder)  // never on the tap path: Sources/Metrics.swift writes off the main thread
        // Sleep, wake and lock land in the log, to line them up with a session that stops working.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] event in
            guard let self else { return }
            self.passwordRecovery.activated(
                event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, engine: self.engine)
        }
        // After wake and after unlock the engine also reconciles: a session across sleep stops, the trigger is re-read (FM-25).
        for (name, text) in [
            (NSWorkspace.willSleepNotification, "system sleep"), (NSWorkspace.didWakeNotification, "system wake"),
            (NSWorkspace.screensDidSleepNotification, "screens sleep"), (NSWorkspace.screensDidWakeNotification, "screens wake"),
            (NSWorkspace.sessionDidResignActiveNotification, "session inactive"),
            (NSWorkspace.sessionDidBecomeActiveNotification, "session active"),
        ] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                log(text)
                self?.passwordRecovery.reset()
                if name == NSWorkspace.willSleepNotification { self?.engine.systemWillSleep() }
                if name == NSWorkspace.didWakeNotification { self?.engine.reconcileAfterWake(.systemWake) }
            }
        }
        for (name, text) in [("com.apple.screenIsLocked", "screen locked"), ("com.apple.screenIsUnlocked", "screen unlocked")] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                log(text)
                self?.passwordRecovery.reset()
                if text == "screen locked" { self?.engine.screenLocked() }
                if text == "screen unlocked" { self?.engine.reconcileAfterWake(.screenUnlock) }
            }
        }
        // W11 (docs/adr/0024): the system's input-source change. In follow mode a switch into the voice source that
        // Hijack did not make is the tool starting itself: the one signal left when its key listener swallows the
        // physical talk key before our tap sees it (field, 2026-10-19 19:50). Main queue, never the tap callback.
        DistributedNotificationCenter.default().addObserver(
            forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.passwordRecovery.changed(self.engine)
            self.engine.inputSourceChanged()
        }
        // Secure Input can only be read live (Accessibility's own); keep state.json fresh at the one other
        // natural moment besides a menu open — the end of a dictation (docs/hci-review-faults.md §5 item 4).
        NotificationCenter.default.addObserver(forName: .hijackActivity, object: nil, queue: .main) { [weak self] n in
            // An app tool's "done" post can come from inside the tap callback (NSNotificationCenter's .main
            // queue runs inline when the post is already on main): hop off it before the file I/O (review-4 M2).
            guard (n.userInfo?["phase"] as? String) == "done" else { return }
            DispatchQueue.main.async { self?.writeSecureInputState() }
        }
        // Reopens Hijack after an installer replaces it (brew can't: its install sandbox denies launching apps).
        // The system keeps the plist from registration time, so re-register when the bundled one changes.
        // Review-5 #16, review-6 M2: read the status first and register from .notRegistered (never
        // registered) or .notFound (the reviewer found a never-registered agent on macOS 27.0 reports
        // .notFound, not .notRegistered) — the old code compared against `!= .enabled`, so a pending
        // .requiresApproval re-ran unregister+register on every launch with nothing for it to fix, and
        // every error from either call was swallowed (try?).
        let plist = "com.zl190.hijack.relauncher.plist"
        let relauncher = SMAppService.agent(plistName: plist)
        let current = (try? Data(contentsOf: Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LaunchAgents/" + plist)))?
            .base64EncodedString()
        let plistChanged = UserDefaults.standard.string(forKey: "relauncherPlist") != current
        switch relauncher.status {
        case .notRegistered, .notFound:
            do {
                try relauncher.register()
                UserDefaults.standard.set(current, forKey: "relauncherPlist")
            } catch { log("relauncher agent register failed: \(error)") }
        case .enabled where plistChanged:
            do {
                try relauncher.unregister()
                try relauncher.register()
                UserDefaults.standard.set(current, forKey: "relauncherPlist")
            } catch { log("relauncher agent re-register failed: \(error)") }
        case .enabled:
            break
        case .requiresApproval:
            log("relauncher agent needs approval in System Settings › General › Login Items")
        @unknown default:
            log("relauncher agent status unknown")
        }
        // Review-6 M2 ("same for the login item"): Open at Login (Settings.swift) only ever registers or
        // unregisters on an explicit toggle — unlike the relauncher, there is no launch-time auto-register
        // to fix here, since the user, not Hijack, decides whether this one is on. Still log the same two
        // cases the relauncher does, so a pending approval or a future status shows up in the field log
        // even when Settings is never opened.
        switch SMAppService.mainApp.status {
        case .requiresApproval:
            log("login item needs approval in System Settings › General › Login Items")
        case .notRegistered, .notFound, .enabled:
            break
        @unknown default:
            log("login item status unknown")
        }
        if !AXIsProcessTrusted() {  // first run: the window explains what's missing; the system prompt adds us to the list
            SettingsWindowController.show()
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
        }
    }

    // Opening the app again (Finder / Spotlight / LaunchBar / Dock) shows the settings window,
    // so everything stays reachable with both icons hidden.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        SettingsWindowController.show()
        return false
    }

    // FM-10 at the source: a clean quit (menu Quit, ⌘Q, SIGTERM via main.swift) must release a held talk
    // key before the process exits, not rely on the next launch's clearStuckModifier() to find it stuck.
    func applicationWillTerminate(_ n: Notification) {
        engine.stopForQuit()
        flushLog()
    }

    // Menu bar icon + Dock icon follow the config.
    func applyAppearance() {
        updateIcon()
        let policy: NSApplication.ActivationPolicy = Config.shared.showDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if policy == .regular { installMainMenu(); SettingsWindowController.shared?.window?.makeKeyAndOrderFront(nil) }
        }
    }

    // With a Dock icon Hijack is a regular app, so it gets the standard app menu (Settings… ⌘, and Quit ⌘Q).
    func installMainMenu() {
        let main = NSMenu(), appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(checkForUpdatesItem())
        let settings = NSMenuItem(title: L("设置…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        let restart = NSMenuItem(title: L("重启 \(appName)", "Restart \(appName)"), action: #selector(restartApp), keyEquivalent: "")
        restart.target = self
        appMenu.addItem(restart)
        appMenu.addItem(.separator())
        appMenu.addItem(
            NSMenuItem(title: L("隐藏 \(appName)", "Hide \(appName)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(
            NSMenuItem(title: L("退出 \(appName)", "Quit \(appName)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        let windowItem = NSMenuItem(); main.addItem(windowItem)
        let windowMenu = NSMenu(title: L("窗口", "Window"))
        windowMenu.addItem(NSMenuItem(title: L("关闭", "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowItem.submenu = windowMenu
        NSApp.mainMenu = main
    }

    @objc func openSettings() { SettingsWindowController.show() }
    /// Sparkle enables and disables this item itself (it is off while a check runs).
    func checkForUpdatesItem() -> NSMenuItem {
        let i = NSMenuItem(
            title: L("检查更新…", "Check for Updates…"), action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        if let updater { i.target = updater } else { i.isEnabled = false; i.toolTip = noUpdateKeyText }
        return i
    }
    @objc func recordShortcut() { SettingsWindowController.show(tab: 0); SettingsStore.shared.startRecording(.trigger) }
    @objc func recordTalkKey() { SettingsWindowController.show(tab: 1); SettingsStore.shared.startRecording(.voiceKey(m.voiceID)) }

    /// Two icon states only (Idle, Off): §3.1 ruled out a third "Active" state as main-thread cost on every
    /// talk-key edge (FM-26). Off covers both a dead key listener (FM-02) and missing/revoked Accessibility.
    func updateIcon() {
        guard Config.shared.showMenuBarIcon else {
            if let it = item { NSStatusBar.system.removeStatusItem(it); item = nil }
            return
        }
        let it = item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if item == nil { it.menu = menu; item = it }
        let state = IconState.of(trusted: AXIsProcessTrusted(), tapActive: engine.tap.isEnabled, tapInstalled: engine.tapInstalled)
        let resource = state == .idle ? "HijackMenuTemplate" : "HijackMenuTemplate-Off"
        let icon =
            Bundle.main.image(forResource: resource)
            ?? NSImage(systemSymbolName: state == .idle ? "mic" : "mic.slash", accessibilityDescription: appName)
        icon?.isTemplate = true  // follows light/dark menu bar
        icon?.size = NSSize(width: 18, height: 18)
        icon?.accessibilityDescription = state == .idle ? L("Hijack", "Hijack") : L("Hijack：快捷键无效", "Hijack: shortcut not working")
        it.button?.image = icon
    }

    /// Secure Input (Carbon's own call) at the two moments state.json is refreshed for it: a menu open, and
    /// the end of a dictation. The CLI reads it from there — see the comment on `AppState.secureInput`.
    func writeSecureInputState() {
        let on = engine.tap.secureInputOn
        AppState.write(
            trusted: AXIsProcessTrusted(), tapActive: engine.tap.isEnabled,
            secureInput: on, secureInputApp: on ? NSWorkspace.shared.frontmostApplication?.localizedName : nil)
    }

    // Rebuilt every time it opens, so it always shows the live state.
    // Layout: status · how you dictate (mode, shortcut) · dictation source (+ its key, its start style) · app.
    func menuNeedsUpdate(_ menu: NSMenu) {
        Config.shared.reload()
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ action: Selector? = nil, on: Bool = false, to: NSMenu? = nil, value: String? = nil, indent: Int = 0)
            -> NSMenuItem
        {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self; i.state = on ? .on : .off; i.representedObject = value; i.indentationLevel = indent
            (to ?? menu).addItem(i); return i
        }
        func header(_ title: String, to: NSMenu? = nil) {
            if #available(macOS 14.0, *) { (to ?? menu).addItem(NSMenuItem.sectionHeader(title: title)) } else { add(title, to: to) }
        }
        let c = m.c, name = m.voiceName, key = m.trigger.name

        // Refresh state.json for Secure Input here too, so a CLI check right after the user looks is fresh.
        writeSecureInputState()

        // Status — derived from the same state the engine uses. At most one fault line replaces the normal
        // status line (docs/hci-review-faults.md §3.2): a dead key listener first, then a stuck session,
        // then a recording in progress (review-6 S2: ranked below the first two, since recording works
        // whether or not the tap is active, and a stuck session traps the very next press), then Secure
        // Input. "No Accessibility" is checked first; it already has its own line and is the more
        // fundamental cause when both are true.
        let stillHolding = MenuFaults.stillHoldingTalkKey(
            toggle: engine.plan.toggle, isActive: engine.machine.isActive,
            keyIsPhysicallyDown: engine.tap.keyIsDown(engine.plan.trigger.code),
            talkKeyName: engine.plan.forwardKey.name)
        let secureApp =
            engine.tap.secureInputOn ? (NSWorkspace.shared.frontmostApplication?.localizedName ?? L("另一个 app", "Another app")) : nil
        let fault = MenuFaults.firstLine(
            tapActive: engine.tap.isEnabled, stillHoldingTalkKey: stillHolding, secureInputApp: secureApp, recordingPaused: engine.paused)
        if !AXIsProcessTrusted() {
            // Review-6 S4: a menu item cannot wrap, so the full accessibilityNotTrustedGuidance sentence
            // (M1) widened the whole menu. Name the step only here; the full text stays in Settings' Try
            // It card and `hijack doctor`.
            add(L("⚠︎ 辅助功能未生效，点这里看怎么修", "⚠︎ Accessibility not in effect — how to fix"), #selector(openAccessibility))
        } else if let fault {
            switch fault {
            case .recordingPaused:
                add(L("正在录制快捷键，听写暂停", "Recording a shortcut; dictation paused"))
            case .keyListenerOff:
                add(
                    L("⚠︎ 系统关掉了按键监听，快捷键无效，点这里重新打开 Hijack", "⚠︎ macOS turned off the key listener; the shortcut does nothing — Reopen Hijack"),
                    #selector(relaunchApp))
            case .stillHolding(let talkKey):
                add(L("⚠︎ Hijack 还按着\(talkKey)，点这里松开", "⚠︎ Hijack is still holding \(talkKey) — Release"), #selector(releaseStuckSession))
            case .secureInput(let app):
                add(
                    L(
                        "⚠︎ \(app)开着安全输入（常见于密码框），关掉前快捷键无效",
                        "⚠︎ \(app) has Secure Input on (often a password field). The shortcut won't work until it's off"))
            }
        } else if m.toggleMode {
            add(L("点按\(key)用\(name)听写", "Tap \(key) to dictate with \(name)"))
        } else if m.followMode {
            add(L("按住\(key)说话，\(name)自己接手，说完 Hijack 切回", "Hold \(key): \(name) takes over, Hijack switches back after"))
        } else {
            add(L("按住\(key)用\(name)听写", "Hold \(key) to dictate with \(name)"))
        }
        if let err = c.errorText {  // settings can't be changed until the file is fixed
            add("⚠︎ " + err + L("，点这里打开", " — Open…"), #selector(openConfig))
        }
        let readable = m.provider.readsSettings
        if m.userVoiceKey == nil && (m.detectedVoiceKey == nil || !readable) {
            add(
                m.detectedVoiceKey.map {
                    L("⚠︎ \(name)里的说话键用的是默认值\($0.name)，请确认一致", "⚠︎ \(name)'s talk key is assumed to be \($0.name) — make sure it matches")
                }
                    ?? L("⚠︎ 读不到\(name)里的说话键，请在「语音来源」里选", "⚠︎ Can't detect \(name)'s talk key — pick it under Voice Source"))
        }
        menu.addItem(.separator())

        // How you dictate: a plain mode switch. Each title names the mode; one small line under the switch says what
        // the chosen mode does, so the titles stay short (owner, 2026-10-19). Auto (ADR 0025) shows what it resolved to.
        header(L("听写方式", "How You Dictate"))
        func hint(_ text: String) {
            let h = add(text)
            h.attributedTitle = NSAttributedString(
                string: text,
                attributes: [  // a description, aligned with the titles above
                    .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.secondaryLabelColor,
                ])
        }
        let modeNames = [
            "hold": L("按住说话", "Hold to Talk"), "follow": L("跟随\(name)", "Follow \(name)"),
            "toggle": L("点按开始，再点停止", "Tap to Start, Tap to Stop"),
        ]
        add(
            L("自动（当前：\(modeNames[m.resolvedMode] ?? m.resolvedMode)）", "Auto (now: \(modeNames[m.resolvedMode] ?? m.resolvedMode))"),
            #selector(setTriggerMode(_:)), on: m.autoMode, value: "auto")
        for mode in ["hold", "follow", "toggle"] {
            add(modeNames[mode] ?? mode, #selector(setTriggerMode(_:)), on: !m.autoMode && m.resolvedMode == mode, value: mode)
        }
        switch m.resolvedMode {
        case "follow":
            hint(
                m.autoMode && m.provider.installedVersion != nil
                    ? L(
                        "\(name) \(m.provider.installedVersion ?? "")自己接管说话键，Hijack 只负责说完切回",
                        "\(name) \(m.provider.installedVersion ?? "") takes its talk key itself; Hijack only switches back after")
                    : L("\(name)自己开始，Hijack 只负责说完切回", "\(name) starts itself; Hijack only switches back after"))
        case "toggle":  // how to stop, as a plain description (the switch itself lives in Settings → Dictation)
            hint(c.stopOnAnyKey ? L("再点一下，或按任意键停止", "Tap again or press any key to stop") : L("再点一下停止", "Tap again to stop"))
        default:  // hold; in auto mode say why, since an unreadable version also lands here (review 0025 M2)
            if m.autoMode {
                hint(
                    m.provider.installedVersion.map {
                        L("\(name) \($0)：按住说，Hijack 替你按说话键", "\(name) \($0): Hijack presses the talk key for you")
                    }
                        ?? L("读不到\(name)的版本，按「按住说话」处理", "\(name)'s version is unknown, so Hold to Talk is assumed"))
            }
        }
        if m.followMode {  // W11: the trigger is the talk key; the shortcut setting is not used, so no submenu to pick one
            add(L("快捷键：\(key)（\(name)的说话键）", "Shortcut: \(key) (\(name)'s talk key)"))
        } else {
            let keys = NSMenu()
            add(
                L("同\(name)里的说话键（\(m.forwardKey.name)）", "Same as \(name)'s Talk Key (\(m.forwardKey.name))"), #selector(setTrigger(_:)),
                on: m.customTrigger == nil, to: keys, value: "auto")
            keys.addItem(.separator())
            for id in quickKeys {
                // Every id in quickKeys resolves; see KeysTests.testW5_QuickKeysAlwaysResolveToANamedKey.
                // swift-format-ignore: NeverForceUnwrap
                let k = KeySpec.named(id)!; add(k.name, #selector(setTrigger(_:)), on: m.customTrigger == k, to: keys, value: id)
            }
            if let t = m.customTrigger, t.quickID.map(quickKeys.contains) != true { add(t.name, on: true, to: keys) }
            keys.addItem(.separator())
            add(L("其他按键…", "Other Key…"), #selector(recordShortcut), to: keys)
            add(L("快捷键：\(key)", "Shortcut: \(key)")).submenu = keys
        }
        menu.addItem(.separator())

        // Dictation source — only voice tools that are installed; its key and start style live here too.
        let src = NSMenu()
        var listed = Set<String>()
        for p in installedProviders() {
            add(p.name, #selector(setVoiceSource(_:)), on: m.voiceID == p.id, to: src, value: p.id)
            listed.insert(p.id)
        }
        if !listed.contains(m.voiceID) { add(L("\(name)（配置文件）", "\(name) (Config File)"), on: true, to: src) }
        src.addItem(.separator())
        header(L("\(name)里的说话键", "\(name)'s Talk Key"), to: src)
        let found = m.detectedVoiceKey
        let autoTitle: String = {
            guard let k = found else { return L("自动检测（没读到）", "Auto-Detect (Not Found)") }
            return readable ? L("\(k.name)（自动检测）", "\(k.name) (Auto-Detected)") : L("\(k.name)（默认，未验证）", "\(k.name) (Default, Unverified)")
        }()
        add(autoTitle, #selector(setVoiceKey(_:)), on: m.userVoiceKey == nil, to: src, value: "auto")
        for id in quickKeys where KeySpec.named(id) != found {
            // Every id in quickKeys resolves; see KeysTests.testW5_QuickKeysAlwaysResolveToANamedKey.
            // swift-format-ignore: NeverForceUnwrap
            let k = KeySpec.named(id)!; add(k.name, #selector(setVoiceKey(_:)), on: m.userVoiceKey == k, to: src, value: id)
        }
        if let u = m.userVoiceKey, u.quickID.map(quickKeys.contains) != true { add(u.name, on: true, to: src) }
        add(L("其他按键…", "Other Key…"), #selector(recordTalkKey), to: src)
        // Start style: only when the source can't simply be held (or the user changed it).
        if m.voiceStyle != "hold" || c.voiceStyles[m.voiceID] != nil {
            src.addItem(.separator())
            header(L("\(name)的启动方式", "How \(name) Starts"), to: src)
            let names = ["hold": L("按住", "Hold"), "tap": L("单击", "Single Tap"), "doubleTap": L("双击", "Double Tap")]
            for code in ["hold", "tap", "doubleTap"] {
                add(names[code] ?? code, #selector(setVoiceStyle(_:)), on: m.voiceStyle == code, to: src, value: code)
            }
        }
        add(L("语音来源：\(name)", "Voice Source: \(name)")).submenu = src
        menu.addItem(.separator())

        // Everything set once (login item, icons, language, config file, timings) lives in Settings.
        menu.addItem(checkForUpdatesItem())
        let settings = add(L("设置…", "Settings…"), #selector(openSettings))
        settings.keyEquivalent = ","; settings.keyEquivalentModifierMask = .command
        // No auto icon, so the titles stay aligned. The API is in the macOS 27 SDK (Xcode 27, Swift 6.4);
        // older toolchains skip it at compile time, and older systems skip it at run time.
        #if compiler(>=6.4)
            if #available(macOS 27.0, *) { settings.preferredImageVisibility = .hidden }
        #endif
        // Always there, like Squirrel's Deploy: when a dictation fails and the fault lines above show nothing,
        // the one thing the user can do without a terminal is start a fresh process. The W8 self-relaunch
        // does the same on one signature and at most once per 10 minutes; this has no such limit.
        add(L("重启 \(appName)", "Restart \(appName)"), #selector(restartApp))
        menu.addItem(.separator())
        menu.addItem(
            NSMenuItem(title: L("退出 \(appName)", "Quit \(appName)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    // Menu actions edit the config file (the source of truth).
    func pick(_ sender: NSMenuItem) -> KeySpec? {
        (sender.representedObject as? String).flatMap { $0 == "auto" ? nil : KeySpec.named($0) }
    }
    @objc func setTrigger(_ sender: NSMenuItem) {
        let c = Config.shared; c.reload(); c.trigger = pick(sender); c.save()
        log("trigger set to \(m.trigger.name)")
    }
    @objc func setVoiceKey(_ sender: NSMenuItem) {
        let c = Config.shared; c.reload(); c.voiceKeys[c.voiceInput] = pick(sender); c.save()
        log("voice key set to \(m.forwardKey.name)")
    }
    @objc func setTriggerMode(_ sender: NSMenuItem) {
        let c = Config.shared; c.reload(); c.triggerMode = sender.representedObject as? String ?? "hold"; c.save()
        log("trigger mode set to \(c.triggerMode)")
    }
    @objc func setVoiceStyle(_ sender: NSMenuItem) {
        let c = Config.shared; c.reload()
        let v = sender.representedObject as? String
        c.voiceStyles[c.voiceInput] = v == "auto" ? nil : v; c.save()
        log("voice style for \(c.voiceInput) set to \(m.voiceStyle)")
    }
    @objc func setVoiceSource(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        let c = Config.shared; c.reload(); c.voiceInput = id; c.save()
        log("voice source set to \(id)")
    }
    @objc func openConfig() {
        Config.shared.reload()
        if !FileManager.default.fileExists(atPath: configURL.path) { Config.shared.save() }
        NSWorkspace.shared.open(configURL)
    }
    @objc func openAccessibility() {
        // accessibilityURL (Settings.swift) is the same literal, already optional.
        if let accessibilityURL { NSWorkspace.shared.open(accessibilityURL) }
    }

    // FM-02: the key listener is off and the retry already failed (Engine.reenableTap). Quitting and
    // reopening installs a fresh tap; it is also the fix the menu line and `hijack doctor` give.
    // openApplication(at:) alone activates the already-running copy instead of starting a new one
    // (createsNewApplicationInstance defaults to false), so terminating right after it would just quit
    // Hijack with nothing to reopen it (review-4 M4). A detached `open -b` after this process has exited
    // starts a fresh one instead.
    @objc func relaunchApp() {
        log("menu: relaunching after the key listener was found off")
        relaunchProcess(selfInitiated: false)  // Sources/App/System.swift, shared with the W8 self-relaunch
    }

    /// The menu's Restart Hijack. The `restart:` line is what `hijack stats` counts as a manual restart; the
    /// next `started:` line then says nothing special (only the W8 self-relaunch marks itself).
    @objc func restartApp() {
        // Logged only once the relauncher is running, so a restart that never happened is not counted.
        // relaunchProcess logs its own failure line; the alert is the user's only sign that the click did nothing.
        guard relaunchProcess(selfInitiated: false) else {
            let a = NSAlert()
            a.messageText = L("重启失败", "Couldn't restart \(appName)")
            a.informativeText = L("Hijack 没能重新打开自己，请退出后手动打开。", "Hijack could not reopen itself. Quit it and open it again by hand.")
            a.runModal()
            return
        }
        log("restart: requested from the menu")
    }

    // FM-01, FM-04, FM-25: the engine still thinks a session is active, but the physical key is already up.
    @objc func releaseStuckSession() { engine.stopStuckSession() }
}
