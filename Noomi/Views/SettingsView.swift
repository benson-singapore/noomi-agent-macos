import AppKit
import SwiftUI

/// The native preferences layout: tabs sit in the title bar, above a single surface.
final class SettingsTabs: NSTabViewController {
    static let size = NSSize(width: 680, height: 560)
    static let wardrobe = 2
    static let tasks = 7
    static let memory = 8
    private static let aboutTitle = "关于"
    private let updates = ReleaseUpdates()
    private var updateCheck: Task<Void, Never>?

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
        add("定时任务", "alarm", ScheduleSettings(model: model))
        add("记忆", "brain.head.profile", MemorySettings(model: model))
        add(Self.aboutTitle, "info.circle", AboutSettings(updates: updates, checkForUpdates: { [weak self] in
            self?.checkForUpdates()
        }))
    }

    func checkForUpdates() {
        updateCheck?.cancel()
        updates.status = .checking
        updateCheck = Task { [weak self] in
            do {
                let release = try await ReleaseUpdates.newerRelease()
                guard let self, !Task.isCancelled else { return }
                updates.availableRelease = release
                updates.status = .complete
                markAbout()
            } catch {
                guard !Task.isCancelled else { return }
                self?.updates.status = .failed
            }
        }
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        // The dotted icon is not a template, so it is told whether to look selected.
        markAbout()
    }

    /// A small dot at the top right of the 关于 icon while there is a newer release. The toolbar's own
    /// badge is bigger and can't be placed.
    private func markAbout() {
        guard let index = tabViewItems.firstIndex(where: { $0.label == Self.aboutTitle }) else { return }
        let selected = index == selectedTabViewItemIndex
        let plain = NSImage(systemSymbolName: "info.circle", accessibilityDescription: Self.aboutTitle)
        guard updates.availableRelease != nil else {
            tabViewItems[index].image = plain
            return
        }
        let dotted = NSImage(size: NSSize(width: 28, height: 24), flipped: false) { _ in
            let color: NSColor = selected ? .controlAccentColor : .secondaryLabelColor
            plain?.withSymbolConfiguration(.init(paletteColors: [color]))?
                .draw(in: NSRect(x: 4, y: 2, width: 20, height: 20))
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: NSRect(x: 21, y: 17, width: 6, height: 6)).fill()
            return true
        }
        dotted.accessibilityDescription = "\(Self.aboutTitle)，有新版本"
        tabViewItems[index].image = dotted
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

@Observable
final class ReleaseUpdates {
    enum Status {
        case idle, checking, complete, failed
    }

    struct Release: Decodable {
        let tag: String
        let page: URL

        enum CodingKeys: String, CodingKey {
            case tag = "tag_name"
            case page = "html_url"
        }
    }

    static var currentVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    static let repository = URL(string: "https://github.com/benson-singapore/noomi-agent-macos")!
    static let releasesPage = repository.appendingPathComponent("releases")

    var availableRelease: Release?
    var status: Status = .idle

    static func newerRelease() async throws -> Release? {
        let endpoint = URL(string: "https://api.github.com/repos/benson-singapore/noomi-agent-macos/releases/latest")!
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw URLError(.badServerResponse) }

        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let currentVersion, let installed = versionComponents(currentVersion),
              let published = versionComponents(release.tag)
        else { throw URLError(.cannotParseResponse) }
        return installed.lexicographicallyPrecedes(published) ? release : nil
    }

    private static func versionComponents(_ version: String) -> [Int]? {
        let number = version.first?.lowercased() == "v" ? version.dropFirst() : version[...]
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        var components = parts.compactMap { Int($0) }
        guard !components.isEmpty, components.count == parts.count, components.allSatisfy({ $0 >= 0 })
        else { return nil }
        while components.last == 0 { components.removeLast() }
        return components
    }
}
