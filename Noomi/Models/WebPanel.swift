import Foundation

/// A web page that opens in a phone-sized window beside the character.
struct WebPanelEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "新页面"
    var url = ""
    /// Carbon key code and modifier mask of the shortcut; no shortcut while `hotKeyLabel` is empty.
    var hotKeyCode = 0
    var hotKeyModifiers = 0
    var hotKeyLabel = ""
    var width = 390.0
    var height = 760.0
    /// Makes the page's own background see-through so the panel's glass shows. On unless switched off.
    var glassBackground: Bool?

    var useGlass: Bool { glassBackground ?? true }

    var hasHotKey: Bool { !hotKeyLabel.isEmpty }

    /// The address, with `https://` assumed when none was typed.
    var resolvedURL: URL? {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), url.host() != nil else { return nil }
        return url
    }
}
