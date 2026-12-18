import AppKit
import SwiftUI

/// The native preferences layout: tabs sit in the title bar, above a single surface.
final class SettingsTabs: NSTabViewController {
    static let size = NSSize(width: 620, height: 560)
    static let wardrobe = 2

    convenience init(model: AppModel) {
        self.init()
        tabStyle = .toolbar
        // The window keeps its own title instead of taking the tab's.
        canPropagateSelectedChildViewControllerTitle = false
        add("AI 模型", "brain", AISettings(model: model))
        add("语音 TTS", "waveform", VoiceSettings(model: model))
        add("换装", "tshirt", WardrobeSettings(model: model))
        add("外观与行为", "slider.horizontal.3", LookSettings(model: model))
        add("网页面板", "macwindow", WebPanelSettings(model: model))
        add("主动聊天", "bubble.left.and.text.bubble.right", ProactiveSettings(model: model))
        add("番茄钟", "timer", PomodoroSettings(model: model))
        add("关于", "info.circle", AboutSettings())
    }

    private func add(_ title: String, _ symbol: String, _ view: some View) {
        let page = NSHostingController(rootView: view.frame(minWidth: 580, minHeight: 500))
        // One size for every page, so switching tabs does not resize the window.
        page.sizingOptions = []
        page.preferredContentSize = Self.size
        let item = NSTabViewItem(viewController: page)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        addTabViewItem(item)
    }
}
