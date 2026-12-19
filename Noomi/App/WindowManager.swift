import AppKit
import SwiftUI

/// Regular windows (settings, history) for an app that has no Dock icon.
final class WindowManager {
    private let model: AppModel
    private var windows: [String: NSWindow] = [:]
    private lazy var viewer = MediaViewer(model: model)

    init(model: AppModel) {
        self.model = model
    }

    func showSettings() {
        show("settings", title: "Noomi 设置", size: SettingsTabs.size) {
            SettingsTabs(model: model)
        }
        windows["settings"]?.toolbarStyle = .preference
        (windows["settings"]?.contentViewController as? SettingsTabs)?.checkForUpdates()
    }

    func showWardrobe() {
        showSettings()
        (windows["settings"]?.contentViewController as? SettingsTabs)?.selectedTabViewItemIndex = SettingsTabs.wardrobe
    }

    func showMedia(_ items: [MediaItem], at index: Int) {
        viewer.show(items, at: index)
    }

    func showHistory() {
        show("history", title: "聊天记录", size: NSSize(width: 760, height: 540)) {
            NSHostingController(rootView: HistoryView(model: model))
        }
    }

    private func show(_ id: String, title: String, size: NSSize, content: () -> NSViewController) {
        let window = windows[id] ?? {
            let window = NSWindow(contentViewController: content())
            window.title = title
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(size)
            window.center()
            windows[id] = window
            return window
        }()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}
