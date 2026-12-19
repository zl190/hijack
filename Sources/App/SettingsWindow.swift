import AppKit
import SwiftUI

private final class SettingsTabs: NSTabViewController {
    override func tabView(_ tabView: NSTabView, willSelect tabViewItem: NSTabViewItem?) {
        SettingsStore.shared.stopRecording()
        super.tabView(tabView, willSelect: tabViewItem)
    }
}

final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static var shared: SettingsWindowController?

    // Review-5 #18: the tab titles and symbols, as (symbol, title-provider) pairs in the same order the
    // tabs were added — kept so relocalizeChrome() can rebuild each tab's label and the window's title
    // from L() again after a language change, instead of only at launch.
    private var tabSymbols: [(symbol: String, title: () -> String)] = []

    static func show(tab: Int? = nil) {
        let c = shared ?? SettingsWindowController()
        shared = c
        if let tab, let tabs = c.window?.contentViewController as? NSTabViewController { tabs.selectedTabViewItemIndex = tab }
        SettingsStore.shared.refresh(); SettingsStore.shared.startLive()
        NSApp.activate(ignoringOtherApps: true)  // accessory apps otherwise open it behind other windows
        c.window?.makeKeyAndOrderFront(nil)
    }

    convenience init() {
        let store = SettingsStore.shared
        let tabs = SettingsTabs()
        tabs.tabStyle = .toolbar
        func tab<V: View>(_ title: String, _ symbol: String, _ view: V) -> NSTabViewItem {
            let host = NSHostingController(rootView: view)
            if #available(macOS 13.0, *) { host.sizingOptions = .preferredContentSize }
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            return item
        }
        tabs.addTabViewItem(tab(L("听写", "Dictation"), "mic", DictationTab(store: store)))
        tabs.addTabViewItem(tab(L("语音来源", "Voice Source"), "waveform", SourcesTab(store: store)))
        tabs.addTabViewItem(tab(L("通用", "General"), "gearshape", GeneralTab(store: store)))
        tabs.addTabViewItem(tab(L("高级", "Advanced"), "slider.horizontal.3", AdvancedTab(store: store)))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        tabs.canPropagateSelectedChildViewControllerTitle = false  // keep one title; the toolbar shows the tab
        window.title = L("\(appName) 设置", "\(appName) Settings")
        window.isReleasedWhenClosed = false
        self.init(window: window)
        window.delegate = self
        window.center()
        tabSymbols = [
            ("mic", { L("听写", "Dictation") }), ("waveform", { L("语音来源", "Voice Source") }),
            ("gearshape", { L("通用", "General") }), ("slider.horizontal.3", { L("高级", "Advanced") }),
        ]
        // AppDelegate posts this (object: nil) on every settings change, including a language switch.
        NotificationCenter.default.addObserver(forName: .hijackSettingsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.relocalizeChrome()
        }
    }

    // Review-5 #18: the window title and tab labels were only ever set once, at the language the app
    // launched with. Rebuild them from L() on every settings change (a language switch posts the same
    // notification as everything else), so they follow the picker with no relaunch.
    func relocalizeChrome() {
        guard let tabs = window?.contentViewController as? NSTabViewController else { return }
        for (item, (_, title)) in zip(tabs.tabViewItems, tabSymbols) {
            let t = title()
            item.label = t
            item.image?.accessibilityDescription = t
        }
        window?.title = L("\(appName) 设置", "\(appName) Settings")
    }

    func windowDidResignKey(_ n: Notification) { SettingsStore.shared.stopRecording() }
    func windowWillClose(_ n: Notification) { SettingsStore.shared.stopRecording(); SettingsStore.shared.stopLive() }

    deinit { NotificationCenter.default.removeObserver(self) }
}
