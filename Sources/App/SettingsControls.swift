import HijackCore
import AppKit
import SwiftUI

// MARK: views

struct KeyRecorder: View {
    @ObservedObject var store: SettingsStore
    let target: RecordTarget
    let key: KeySpec
    @FocusState private var focused: Bool
    var body: some View {
        let on = store.recording == target
        let label =
            target == .trigger
            ? L("录制听写快捷键", "Record dictation shortcut") : L("录制\(store.currentName)的说话键", "Record \(store.currentName) talk key")
        Button {
            on ? store.stopRecording() : store.startRecording(target)
        } label: {
            Text(on ? L("按下想用的键…（Esc 取消）", "Press a Key… (Esc Cancels)") : key.name)
                .font(.system(size: 12, weight: .medium))
                .frame(minWidth: 96).padding(.horizontal, 8).frame(height: 22)
                .foregroundStyle(on ? Color.accentColor : .primary)
                .background(RoundedRectangle(cornerRadius: 6).fill(on ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.18)))
        }.buttonStyle(.plain)
            .accessibilityLabel(on ? L("取消录制", "Cancel recording") : label)
            .accessibilityValue(on ? L("正在录制", "Recording") : key.name)
            .accessibilityHint(on ? L("按 Esc 取消", "Press Escape to cancel") : L("按下要使用的按键", "Press the key you want to use"))
            .focused($focused)
            .onAppear { if on { focused = true } }
            .onChange(of: on) { recording in if recording { focused = true } }
            .onChange(of: focused) { active in if !active && store.recording == target { store.stopRecording() } }
            .onDisappear { if store.recording == target { store.stopRecording() } }
    }
}

struct Card<Content: View>: View {
    var title: String? = nil
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.headline).accessibilityAddTraits(.isHeader).padding(.leading, 2) }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)  // every card spans the page, whatever its content
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
        }
        .accessibilityElement(children: .contain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 1)
    }
}

private struct SettingsHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct SettingsScroll<Content: View>: View {
    @State private var height: CGFloat = 450
    @ViewBuilder let content: Content
    var body: some View {
        let available = NSScreen.main?.visibleFrame.height ?? 800
        ScrollView {
            content.background(
                GeometryReader { proxy in
                    Color.clear.preference(key: SettingsHeight.self, value: proxy.size.height)
                })
        }
        .onPreferenceChange(SettingsHeight.self) { if $0 > 0 { height = $0.rounded(.up) } }
        .frame(width: 540, height: min(height, max(250, available - 140)))
    }
}

/// One row: title (and optional hint) on the left, control on the right; rows inside a card are divided.
struct Row<Trailing: View>: View {
    let title: String
    var hint: String? = nil
    var divider: Bool = true
    @ViewBuilder let trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let hint { Text(hint).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 8)
                trailing
            }.padding(.vertical, 9)
            if divider { Divider().opacity(0.5) }
        }
    }
}

/// The page every tab sits on.
struct Page<Content: View>: View {
    @ObservedObject var store: SettingsStore
    @ViewBuilder let content: Content
    var body: some View {
        let stack = VStack(alignment: .leading, spacing: 16) {
            if let e = store.configError {
                Label(e, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.orange.opacity(0.16)))
            }
            content
        }.padding(20)
        SettingsScroll { stack }
            .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// One option of a single choice, as a full-width row: icon, title, a line of explanation, ✓ when chosen.
struct ChoiceRow: View {
    let icon: String, title: String
    var detail: String? = nil
    let selected: Bool
    var divider: Bool = true
    let action: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 12) {
                    Image(systemName: icon).font(.title3).frame(width: 26).foregroundStyle(selected ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                        if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if selected { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Color.accentColor) }
                }.padding(.vertical, 9).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .accessibilityValue(detail ?? "")
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            if divider { Divider().opacity(0.5) }
        }
    }
}
