import Foundation

/// A web page that opens in a small window beside the character.
struct WebPanelEntry: Codable, Identifiable, Equatable {
    /// 9:16 and 16:9 for the page, plus the 44 points of the title bar.
    static let portrait = CGSize(width: 405, height: 764)
    static let landscape = CGSize(width: 1080, height: 652)
    /// The word that, searched for on a site, marks where the words go in its address.
    private static let marker = "noomi"

    var id = UUID()
    var name = ""
    var url = ""
    /// Carbon key code and modifier mask of the shortcut; no shortcut while `hotKeyLabel` is empty.
    var hotKeyCode = 0
    var hotKeyModifiers = 0
    var hotKeyLabel = ""
    var width = 390.0
    var height = 760.0
    /// Makes the page's own background see-through so the panel's glass shows. On unless switched off.
    var glassBackground: Bool?
    // Optional, so that pages saved by earlier versions still load.
    /// Typed as "/command" in the input.
    var command: String?
    /// Further words for the command, separated by spaces.
    var aliases: String?
    var icon: String?

    /// What was typed as an address: a web address, with `https://` assumed, or else words to search for.
    static func address(from text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let looksLikeHost = !text.contains(where: \.isWhitespace) && (text.contains(".") || text.hasPrefix("localhost"))
        let full = text.contains("://") ? text : looksLikeHost ? "https://" + text : nil
        if let full {
            guard let url = URL(string: full), ["http", "https"].contains(url.scheme?.lowercased()),
                  url.host() != nil else { return nil }
            return url
        }
        var search = URLComponents(string: "https://www.google.com/search")
        search?.queryItems = [URLQueryItem(name: "q", value: text)]
        return search?.url
    }

    var useGlass: Bool { glassBackground ?? true }

    var hasHotKey: Bool { !hotKeyLabel.isEmpty }

    /// What to call it where no name was given: its command, or its address.
    var title: String {
        if !name.isEmpty { return name }
        return !commandName.isEmpty ? commandName : resolvedURL?.host() ?? "新页面"
    }

    var commandName: String { Self.words(command).first ?? "" }

    var aliasNames: [String] { Self.words(aliases) }

    private static func words(_ text: String?) -> [String] {
        (text ?? "").lowercased().split(whereSeparator: { $0.isWhitespace || "/,，、".contains($0) }).map(String.init)
    }

    /// The address with `{q}` where the words to search for go; nil when the page cannot be searched.
    /// Only a page with a command is read this way, so that an ordinary address is never rewritten.
    var searchTemplate: String? {
        let text = address
        guard !commandName.isEmpty, !text.isEmpty else { return nil }
        if text.contains("{q}") { return text }
        let keys = "q|query|search|search_query|searchterm|term|keyword|keywords|kw|k|wd|word|key|text|s"
        let pattern = "(?i)(?<=[?&#](?:\(keys))=)\(Self.marker)(?=$|&|#)"
            + "|(?<=/(?:search|s|tag)/)\(Self.marker)(?=/?($|\\?|#))"
        // Never the site's own name.
        guard let scheme = text.range(of: "://"),
              let path = text[scheme.upperBound...].firstIndex(where: { "/?#".contains($0) }),
              let found = text.range(of: pattern, options: .regularExpression, range: path..<text.endIndex)
        else { return nil }
        return text.replacingCharacters(in: found, with: "{q}")
    }

    /// The address, with `https://` assumed when none was typed.
    private var address: String {
        let text = url.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.contains("://") ? text : "https://" + text
    }

    /// The page to open when there is nothing to search for.
    var resolvedURL: URL? {
        if let template = searchTemplate {
            guard let parts = URLComponents(string: template.replacingOccurrences(of: "{q}", with: "q")),
                  let scheme = parts.scheme, let host = parts.host else { return nil }
            var home = URLComponents()
            home.scheme = scheme
            home.host = host
            home.port = parts.port
            home.path = "/"
            return home.url
        }
        guard let url = URL(string: address), url.host() != nil else { return nil }
        return url
    }

    func searchURL(_ query: String) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let template = searchTemplate,
              let words = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: template.replacingOccurrences(of: "{q}", with: words))
    }
}
