import HijackCore
import AppKit
import ServiceManagement
import Sparkle
import SwiftUI

/// In-app updates: two Sparkle settings and a manual check. Sparkle stores both values itself.
struct UpdatesCard: View {
    private var updater: SPUUpdater? { (NSApp.delegate as? AppDelegate)?.updater?.updater }
    @State private var checksAutomatically = true
    @State private var downloadsAutomatically = false
    var body: some View {
        Card(title: L("更新", "Updates")) {
            if updater == nil {
                Row(title: L("此版本需手动更新", "Update Manually"), hint: appVersion, divider: false) {
                    if let url = releasePage {
                        Link(L("查看最新版本", "View Latest Release"), destination: url)
                    }
                }
            } else {
                Row(
                    title: L("自动检查更新", "Check for Updates Automatically"),
                    hint: L("每天一次，发现新版本会先问你", "Once a day. Sparkle asks before it installs")
                ) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { checksAutomatically },
                            set: { v in
                                updater?.automaticallyChecksForUpdates = v; checksAutomatically = v
                            })
                    ).toggleStyle(.switch).labelsHidden()
                        .accessibilityLabel(L("自动检查更新", "Check for Updates Automatically"))
                }
                Row(title: L("自动下载并安装", "Download and Install Automatically")) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { downloadsAutomatically },
                            set: { v in
                                updater?.automaticallyDownloadsUpdates = v; downloadsAutomatically = v
                            })
                    ).toggleStyle(.switch).labelsHidden()
                        .accessibilityLabel(L("自动下载并安装", "Download and Install Automatically"))
                }
                Row(title: L("当前版本", "Version"), hint: appVersion, divider: false) {
                    Button(L("现在检查", "Check Now")) { updater?.checkForUpdates() }
                }
            }
        }
        .onAppear {
            checksAutomatically = updater?.automaticallyChecksForUpdates ?? true
            downloadsAutomatically = updater?.automaticallyDownloadsUpdates ?? false
        }
    }
}

struct GeneralTab: View {
    @ObservedObject var store: SettingsStore
    var body: some View {
        Page(store: store) {
            Card {
                Row(title: L("辅助功能权限", "Accessibility"), divider: false) {
                    if store.trusted {
                        Label(L("已允许", "Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button(L("去允许…", "Allow…")) { if let accessibilityURL { NSWorkspace.shared.open(accessibilityURL) } }
                    }
                }
            }
            Card {
                Row(title: L("开机启动", "Open at Login"), divider: store.loginItemStatus != .requiresApproval) {
                    Toggle(
                        "",
                        isOn: Binding(
                            get: { store.launchAtLogin },
                            set: { on in
                                // Review-5 #16: SMAppService errors were swallowed (try?), so a failed
                                // register/unregister left the toggle wrong with no trace in the log.
                                do {
                                    if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                                } catch {
                                    log("login item \(on ? "register" : "unregister") failed: \(error)")
                                }
                                store.refresh()
                            })
                    ).toggleStyle(.switch).labelsHidden()
                        .accessibilityLabel(L("开机启动", "Open at Login"))
                }
                // .requiresApproval: macOS registered it but the user hasn't approved it in System
                // Settings yet. The toggle alone showed this as plainly off, with no reason given.
                if store.loginItemStatus == .requiresApproval {
                    Row(title: L("需要在「系统设置 › 通用 › 登录项」里允许", "Needs approval in System Settings › General › Login Items"), divider: false) {
                        Button(L("去设置…", "Open Settings…")) { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                Row(title: L("在菜单栏显示图标", "Show in Menu Bar")) {
                    Toggle("", isOn: Binding(get: { store.showMenuBarIcon }, set: { v in store.edit { $0.showMenuBarIcon = v } }))
                        .toggleStyle(.switch).labelsHidden()
                        .accessibilityLabel(L("在菜单栏显示图标", "Show in Menu Bar"))
                }
                Row(
                    title: L("在 Dock 显示图标", "Show in Dock"),
                    hint: !store.showMenuBarIcon && !store.showDockIcon
                        ? L("两个图标都关了：再次打开 Hijack 就能回到这里", "Both icons off: open Hijack again to come back here") : nil
                ) {
                    Toggle("", isOn: Binding(get: { store.showDockIcon }, set: { v in store.edit { $0.showDockIcon = v } })).toggleStyle(
                        .switch
                    ).labelsHidden()
                        .accessibilityLabel(L("在 Dock 显示图标", "Show in Dock"))
                }
                Row(title: L("语言", "Language"), divider: false) {
                    Picker("", selection: Binding(get: { store.language }, set: { v in store.edit { $0.language = v } })) {
                        Text(L("跟随系统", "System")).tag("system"); Text("English").tag("en"); Text("中文").tag("zh")
                    }.labelsHidden().frame(width: 130)
                        .accessibilityLabel(L("语言", "Language"))
                }
            }
            UpdatesCard()
            Card {
                Row(title: L("配置文件", "Config File"), hint: "~/.config/hijack/config.json", divider: false) {
                    Button(L("在编辑器中打开", "Open in Editor")) { (NSApp.delegate as? AppDelegate)?.openConfig() }
                }
            }
        }
    }
}

struct AdvancedTab: View {
    @ObservedObject var store: SettingsStore
    func stepper(
        _ value: Double, range: ClosedRange<Double>, step: Double, label: String, set: @escaping (Config, Double) -> Void
    ) -> some View {
        Stepper(value: Binding(get: { value }, set: { v in store.edit { set($0, (v * 100).rounded() / 100) } }), in: range, step: step) {
            Text(String(format: L("%.2g 秒", "%.2g s"), value)).monospacedDigit().frame(width: 52, alignment: .trailing)
        }
        .accessibilityLabel(label)
        .accessibilityValue(String(format: L("%.2g 秒", "%.2g s"), value))
    }
    var body: some View {
        Page(store: store) {
            Card(title: L("听写时间", "Timing")) {
                let delayTitle = store.follows ? L("短按阈值", "Short Press Threshold") : L("启动前等待", "Start Delay")
                Row(
                    title: delayTitle,
                    hint: store.follows
                        ? L("仅用于识别短按，不会延迟\(store.currentName)开始听写。", "Identifies short presses without delaying \(store.currentName).")
                        : L("Hijack 等待这段时间再按下说话键。", "Hijack waits this long before pressing the talk key.")
                ) {
                    stepper(store.holdDelay, range: holdDelayRange, step: 0.05, label: delayTitle) {
                        $0.holdDelay = $1
                    }
                }
                Row(title: L("最多等文字上屏", "Longest wait for the text"), hint: L("说长段话时可以调大", "Raise it for long dictations")) {
                    stepper(
                        store.restoreTimeout, range: restoreTimeoutRange, step: 0.5, label: L("最多等文字上屏", "Longest wait for the text")
                    ) { $0.restoreTimeout = $1 }
                }
                Row(
                    title: L("语音工具没有窗口时等待", "Wait when the voice tool shows no window"),
                    hint: L("看不到它何时上屏完，就固定等这么久", "Hijack can't tell when it's done, so it waits this long"), divider: false
                ) {
                    stepper(
                        store.fallbackDelay, range: fallbackDelayRange, step: 0.5,
                        label: L("语音工具没有窗口时等待", "Wait when the voice tool shows no window")
                    ) { $0.fallbackDelay = $1 }
                }
            }
            Card {
                Row(title: L("日志", "Log"), hint: "~/Library/Logs/Hijack.log", divider: false) {
                    Button(L("在访达中显示", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([logURL]) }
                }
            }
        }
    }
}
