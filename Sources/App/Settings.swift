import HijackCore
import AppKit
import SwiftUI

let accessibilityURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")

struct DictationTab: View {
    @ObservedObject var store: SettingsStore
    var body: some View {
        Page(store: store) {
            Card(title: L("听写方式", "How You Dictate")) {
                let version = store.model.provider.installedVersion ?? L("版本未知", "version unknown")
                let autoMode =
                    store.model.provider.takesTalkKeyItself
                    ? L("跟随\(store.currentName)", "Follow \(store.currentName)") : L("按住说话", "Hold to Talk")
                ChoiceRow(
                    icon: "wand.and.stars", title: L("自动", "Auto"),
                    detail: L("\(store.currentName) \(version) 使用「\(autoMode)」。", "\(store.currentName) \(version) uses \(autoMode)."),
                    selected: store.modeIsAuto
                ) { store.edit { $0.triggerMode = "auto" } }
                ChoiceRow(
                    icon: "hand.raised", title: L("按住说话", "Hold to Talk"), detail: L("按住说，松开停", "Hold the key while you speak"),
                    selected: store.triggerMode == "hold"
                ) { store.edit { $0.triggerMode = "hold" } }
                // W11 (docs/adr/0024): the tool starts itself on its own physical talk key; Hijack only switches back.
                ChoiceRow(
                    icon: "arrow.uturn.backward", title: L("跟随\(store.currentName)", "Follow \(store.currentName)"),
                    detail: store.followDetail,
                    selected: store.triggerMode == "follow"
                ) { store.edit { $0.triggerMode = "follow" } }
                ChoiceRow(
                    icon: "hand.tap", title: L("点按开始，再点停止（免按）", "Tap to Start, Tap to Stop"),
                    detail: L("点一下开始，再点一下停止", "Tap once to start, again to stop"),
                    selected: store.triggerMode == "toggle", divider: store.effectiveMode == "toggle"
                ) { store.edit { $0.triggerMode = "toggle" } }
                if store.effectiveMode == "toggle" {
                    Row(title: L("按任意键也可停止", "Any Key Also Stops"), divider: false) {
                        Toggle("", isOn: Binding(get: { store.stopOnAnyKey }, set: { v in store.edit { $0.stopOnAnyKey = v } }))
                            .toggleStyle(.switch).labelsHidden()
                            .accessibilityLabel(L("按任意键也可停止", "Any Key Also Stops"))
                    }
                }
            }
            Card(title: L("快捷键", "Shortcut")) {
                if store.follows {  // W11: the talk key is the trigger; the shortcut setting is not used
                    Row(
                        title: L("\(store.currentName)的说话键", "\(store.currentName) Talk Key"),
                        hint: L("在「语音来源」中更改。", "Change this in Voice Source."),
                        divider: false
                    ) {
                        Text(store.effectiveTrigger.name).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    }
                } else {
                    Row(
                        title: L("按这个键听写", "Key you press"),
                        hint: store.trigger == nil ? L("同\(store.currentName)里的说话键", "Same as \(store.currentName)'s talk key") : nil,
                        divider: store.trigger != nil
                    ) {
                        KeyRecorder(store: store, target: .trigger, key: store.effectiveTrigger).disabled(store.currentSource == nil)
                    }
                }
                if store.trigger != nil, !store.follows {
                    Row(title: L("改回同说话键（\(store.model.forwardKey.name)）", "Use Talk Key (\(store.model.forwardKey.name))"), divider: false)
                    {
                        Button(L("改回", "Reset")) { store.edit { $0.trigger = nil } }
                    }
                }
                if let t = store.trigger, !store.follows, !t.modifierOnly, t.mods.isEmpty, t.code < 96 {
                    Label(
                        L("单独一个普通键当快捷键，平时打字按到它也会触发", "A plain key alone also triggers while you type"),
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.callout).foregroundStyle(.orange).padding(.vertical, 8)
                }
            }
            Card(title: L("试一下", "Try It")) {
                if !store.trusted {
                    Row(
                        title: L("辅助功能未生效", "Accessibility isn't working"), hint: accessibilityNotTrustedGuidance,
                        divider: store.currentSource == nil
                    ) {
                        Button(L("去系统设置…", "Open System Settings…")) {
                            if let accessibilityURL { NSWorkspace.shared.open(accessibilityURL) }
                        }
                    }
                }
                if store.currentSource == nil {
                    MissingTool(store: store)
                } else if store.trusted {
                    HStack(spacing: 12) {
                        if store.live.isEmpty {
                            Image(systemName: "mic").font(.title3).foregroundStyle(.secondary).frame(width: 28)
                        } else {
                            Bars(live: store.live == L("正在听…", "Listening…")).frame(width: 28)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                store.live.isEmpty
                                    ? (store.effectiveMode == "toggle"
                                        ? L(
                                            "点按\(store.effectiveTrigger.name)，说一句，再点一下",
                                            "Tap \(store.effectiveTrigger.name), say something, tap again")
                                        : L("按住\(store.effectiveTrigger.name)说一句", "Hold \(store.effectiveTrigger.name) and say something"))
                                    : store.live)
                            if !store.last.isEmpty { Text(store.last).font(.footnote).foregroundStyle(.secondary) }
                        }
                        Spacer()
                    }.padding(.vertical, 12)
                }
            }
        }
    }
}

struct Bars: View {
    let live: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(paused: !live || reduceMotion)) { t in
            HStack(spacing: 2.5) {
                ForEach(0..<5) { i in
                    let phase = t.date.timeIntervalSinceReferenceDate * 7 + Double(i) * 0.9
                    Capsule().frame(width: 3, height: live ? 4 + 10 * abs(sin(phase)) : 4)
                }
            }.frame(width: 26, height: 16).foregroundStyle(live ? Color.accentColor : .secondary).accessibilityHidden(true)
        }
    }
}

struct MissingTool: View {
    @ObservedObject var store: SettingsStore

    var body: some View {
        Row(
            title: L("未找到\(store.currentName)", "\(store.currentName) Not Found"),
            hint: store.sources.isEmpty
                ? L(
                    "请安装或启用微信输入法、搜狗输入法、豆包输入法或 Handy。原配置已保留。",
                    "Install or enable WeType, Sogou, Doubao or Handy. Your settings are saved.")
                : L("请在「语音来源」中选择已安装的工具，或重新启用此工具。", "Choose an installed tool in Voice Source or re-enable this one."),
            divider: false
        ) {
            if let url = URL(string: "https://github.com/zl190/hijack/blob/main/docs/usage.md") {
                Link(L("使用指南", "User Guide"), destination: url)
            }
        }
    }
}

struct SourcesTab: View {
    @ObservedObject var store: SettingsStore
    private var styleNames: [String: String] {
        ["hold": L("按住", "Hold"), "tap": L("单击", "Single Tap"), "doubleTap": L("双击", "Double Tap")]
    }

    var body: some View {
        Page(store: store) {
            if store.currentSource == nil {
                Card(title: L("已配置的工具", "Configured Tool")) { MissingTool(store: store) }
            }
            if !store.sources.isEmpty {
                Card(title: L("已安装的工具", "Installed Tools")) {
                    ForEach(Array(store.sources.enumerated()), id: \.element.id) { i, src in
                        let app = src.id.hasPrefix("app:")
                        ChoiceRow(
                            icon: app ? "app" : "keyboard", title: src.name,
                            detail: app ? L("独立听写应用", "Dictation app") : L("输入法", "Input method"),
                            selected: src.id == store.voiceInput, divider: i < store.sources.count - 1
                        ) { store.edit { $0.voiceInput = src.id } }
                    }
                }
            }
            if let source = store.currentSource {
                Card(title: source.name) {
                    Row(
                        title: L("说话键", "Talk Key"),
                        hint: store.follows
                            ? store.followDetail
                            : L(
                                "请与\(source.name)中的设置保持一致。听写时 Hijack 会代按此键。", "Match the key in \(source.name). Hijack presses it for you."),
                        divider: !store.follows
                    ) {
                        VStack(alignment: .trailing, spacing: 4) {
                            KeyRecorder(store: store, target: .voiceKey(source.id), key: store.model.forwardKey)
                            if source.userKey != nil {
                                Button(L("恢复自动检测", "Use Auto-Detect")) { store.edit { $0.voiceKeys[source.id] = nil } }
                                    .buttonStyle(.link).font(.footnote)
                            } else {
                                Text(
                                    source.detectedKey == nil
                                        ? L("未检测到，请录制", "Record the key to confirm")
                                        : source.readsSettings ? L("自动检测", "Auto-Detected") : L("默认值，未验证", "Default, Unverified")
                                )
                                .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if !store.follows {
                        Row(title: L("启动方式", "Starts With"), divider: false) {
                            Picker(
                                "", selection: Binding(get: { source.style }, set: { v in store.edit { $0.voiceStyles[source.id] = v } })
                            ) {
                                ForEach(["hold", "tap", "doubleTap"], id: \.self) { Text(styleNames[$0] ?? $0).tag($0) }
                            }.pickerStyle(.segmented).labelsHidden().frame(width: 246)
                                .accessibilityLabel(L("启动方式", "Starts With"))
                        }
                    }
                }
            }
        }
    }
}
