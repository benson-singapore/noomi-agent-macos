import Foundation

/// The pages behind `/music`, `/youtube` and `/search`, there without any setting up.
enum BuiltinSites {
    static let musicID = UUID(uuidString: "4E4F4F4D-0000-4000-8000-000000000001")!
    static let youtubeID = UUID(uuidString: "4E4F4F4D-0000-4000-8000-000000000002")!

    static let searchID = UUID(uuidString: "4E4F4F4D-0000-4000-8000-000000000003")!
    static let openID = UUID(uuidString: "4E4F4F4D-0000-4000-8000-000000000004")!
    /// Videos and search results are laid out for a desktop, and cramped in anything much smaller.
    private static let desktop = CGSize(width: 1080, height: 840)

    /// The addresses the user put in place of the built-in ones, by command word. Kept in step with
    /// the preferences by `AppSettings`. `/open` has none: it takes whatever address is typed.
    static var overrides: [String: String] = [:]

    /// The commands whose page can be changed.
    static let replaceable = ["music", "youtube", "search"]

    /// The built-in pages, each with the user's own address if there is one.
    static var entries: [WebPanelEntry] {
        base.map { entry in
            var entry = entry
            if let command = entry.command, replaceable.contains(command),
               let custom = overrides[command]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                entry.url = custom
            }
            return entry
        }
    }

    /// The address a built-in page starts with, before anything is changed.
    static func defaultURL(_ command: String) -> String { base.first { $0.command == command }?.url ?? "" }

    private static let base: [WebPanelEntry] = [
        WebPanelEntry(id: musicID, name: "音乐", url: "https://music.youtube.com/search?q=noomi",
                      width: WebPanelEntry.portrait.width, height: WebPanelEntry.portrait.height,
                      glassBackground: false, command: "music", aliases: "音乐 听歌", icon: "🎵"),
        WebPanelEntry(id: youtubeID, name: "YouTube", url: "https://www.youtube.com/results?search_query=noomi",
                      width: desktop.width, height: desktop.height,
                      glassBackground: false, command: "youtube", aliases: "yt 视频", icon: "📺"),
        WebPanelEntry(id: searchID, name: "Google", url: "https://www.google.com/search?q=noomi",
                      width: desktop.width, height: desktop.height,
                      glassBackground: false, command: "search", aliases: "google 搜索", icon: "🔍"),
        WebPanelEntry(id: openID, name: "浏览", url: "https://www.google.com/",
                      width: desktop.width, height: desktop.height,
                      glassBackground: false, command: "open", aliases: "网址", icon: "🌐"),
    ]

    static func isBuiltin(_ id: UUID) -> Bool { entries.contains { $0.id == id } }

    /// These stay behind the badge from the moment they are opened.
    static func playsMedia(_ id: UUID) -> Bool { id == musicID || id == youtubeID }

    /// Presses a play button on YouTube Music once the page has drawn one, and stops as soon as
    /// something plays. It depends on the site's element names, so a redesign leaves the page silent.
    static func autoplay(random: Bool) -> String {
        let groups = random
            ? ["ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer",
               "ytmusic-two-row-item-renderer ytmusic-play-button-renderer"]
            : ["ytmusic-card-shelf-renderer .actions-container button",
               "ytmusic-responsive-list-item-renderer ytmusic-play-button-renderer"]
        let list = groups.map { "'\($0)'" }.joined(separator: ",")
        return """
        (function () {
          var tries = 0;
          var timer = setInterval(function () {
            var media = document.querySelector('video');
            if ((media && !media.paused) || ++tries > 10) { clearInterval(timer); return; }
            var groups = [\(list)];
            for (var i = 0; i < groups.length; i++) {
              var found = document.querySelectorAll(groups[i]);
              if (found.length) {
                found[\(random ? "Math.floor(Math.random() * found.length)" : "0")].click();
                return;
              }
            }
          }, 2000);
        })();
        """
    }
}
