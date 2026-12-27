import Foundation

/// Something the model asked the app to do, written at the end of its reply as `[[noomi: music 童话]]`.
struct AIAction: Equatable {
    /// A command word, as typed after a slash.
    var command: String
    var args: String
}

/// A page that is playing sound, as far as the page itself says.
struct NowPlaying: Equatable {
    var site: String
    var title: String
    var artist: String
    var playing: Bool

    /// Read from inside the page: what it tells the system's media controls, or its own title.
    /// Only a page that is playing, or has told the controls what it was playing, answers.
    static let script = """
    (function () {
      var m = navigator.mediaSession && navigator.mediaSession.metadata;
      var live = Array.from(document.querySelectorAll('video,audio')).some(function (v) { return !v.paused && !v.ended; });
      if (!live && !(m && m.title)) return null;
      return JSON.stringify({
        title: (m && m.title) || document.title,
        artist: (m && m.artist) || '',
        playing: live
      });
    })();
    """

    init(site: String, title: String, artist: String, playing: Bool) {
        self.site = site
        self.title = title
        self.artist = artist
        self.playing = playing
    }

    init?(site: String, json: String) {
        guard let object = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any],
              let title = (object["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty
        else { return nil }
        self.init(site: site, title: title, artist: (object["artist"] as? String) ?? "",
                  playing: object["playing"] as? Bool ?? false)
    }
}

enum AIActions {
    /// Sets a reminder; what follows it is JSON, see `ScheduleSkill`.
    static let taskCommand = "task"
    /// Changes what is remembered about the user, likewise in JSON; see `MemorySkill`.
    static let memoryCommand = "memory"

    /// The commands the model may use. Anything that changes settings or opens an arbitrary address
    /// is left out: a reply can come from a server the user does not control.
    private static let clock: [(id: String, hint: String)] = [
        ("focus", "focus 分钟 事情：开始专注（番茄钟），分钟和事情可省略，例如 focus 45 写周报"),
        ("break", "break 分钟：开始休息"),
        ("pause", "pause：暂停计时"),
        ("resume", "resume：继续计时"),
        ("next", "next：进入下一个阶段"),
        ("skip", "skip：跳过当前阶段"),
        ("end", "end：结束番茄钟"),
    ]

    @MainActor
    static func allowed(clock pomodoro: Pomodoro, sites: [WebPanelEntry]) -> [SlashCommand] {
        let own = Set(clock.map(\.id))
        let open = SlashCommands.sitePrefix + BuiltinSites.openID.uuidString
        return SlashCommands.ordered(for: pomodoro, sites: sites).filter {
            own.contains($0.id) || ($0.id.hasPrefix(SlashCommands.sitePrefix) && $0.id != open)
        }
    }

    /// Added to the character's setting, so that the model knows what the app can do for the user.
    @MainActor
    static func instructions(clock pomodoro: Pomodoro, sites: [WebPanelEntry]) -> String {
        let commands = allowed(clock: pomodoro, sites: sites)
        var lines: [String] = []
        for command in commands {
            if let own = clock.first(where: { $0.id == command.id }) {
                lines.append("- " + own.hint)
            } else if command.usage != nil {
                lines.append("- \(command.name) 关键词：\(command.title)，不带关键词就只是打开")
            } else {
                lines.append("- \(command.name)：\(command.title)")
            }
        }
        return """
        【Noomi 的动作】你住在桌面应用 Noomi 里，可以替用户操作这个应用。需要时，在回复的最后单独写一行动作标记，应用会自动执行，并把标记从文字和朗读里去掉：
        [[noomi: 命令 参数]]
        可用的命令：
        \(lines.joined(separator: "\n"))
        规则：
        1. 只有用户明确想做这件事时才写标记。用户只是聊到某首歌、某件事，不要擅自动手，可以问一句“要我放来听听吗？”，等用户答应了再写。
        2. 先用你自己的口吻回应一两句，再写标记；一次最多写两个。
        3. 放歌时参数写歌名，知道歌手就带上，例如 [[noomi: music 周杰伦 晴天]]。想随便听听就不带参数。
        4. 不要对用户解释或提起这个标记；用户问你会什么，用平常的话说。
        """
    }

    /// What is playing, in a form the model can use when the user says "this song".
    static func context(_ playing: [NowPlaying]) -> String? {
        let items = playing.sorted { $0.playing && !$1.playing }
        guard !items.isEmpty else { return nil }
        let lines = items.map { item in
            let who = item.artist.isEmpty ? "" : " — \(item.artist)"
            return "\(item.site)：《\(item.title)》\(who)\(item.playing ? "" : "（已暂停）")"
        }
        return """
        【用户正在听/看】
        \(lines.joined(separator: "\n"))
        用户说“这首歌”“这个视频”时，指的就是上面这个。用户夸它或想聊它，就顺着聊，别机械地复述标题。
        """
    }

    // MARK: Reading the markers

    private static let tag = try! NSRegularExpression(
        // The JSON of a reminder or a memory may hold brackets, which do not end the marker.
        pattern: #"[ \t]*\[\[\s*noomi\s*[:：]\s*((?:task|memory)\s*\{[^}\n]*\}|[^\]\n]*?)\s*\]\]"#, options: [.caseInsensitive])
    /// A sound to be heard with the sentence behind it, as `[[sfx: fried_egg]]`.
    static let sound = try! NSRegularExpression(
        pattern: #"[ \t]*\[\[\s*sfx\s*[:：]\s*([^\]\n]*?)\s*\]\]"#, options: [.caseInsensitive])
    /// The start of a marker that is still being written; it must not show or be read out.
    static let unfinished = try! NSRegularExpression(
        pattern: #"\[\[?(?:\s*noomi\s*[:：]\s*(?:task|memory)\s*\{[^}\n]*\}?\s*|n(?:o(?:o(?:m(?:i[^\]\n]*)?)?)?)?|s(?:f(?:x[^\]\n]*)?)?)?\]?$"#, options: [.caseInsensitive])

    static func strip(_ text: String) -> String {
        guard text.contains("[[") else { return text }
        return [tag, sound].reduce(text) { text, marker in
            marker.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
    }

    static func extract(_ text: String) -> [AIAction] {
        guard text.contains("[[") else { return [] }
        let ns = text as NSString
        return tag.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            let body = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
            // The space before the JSON is easily forgotten.
            if let command = [taskCommand, memoryCommand].first(where: { body.lowercased().hasPrefix($0) }),
               let brace = body.firstIndex(of: "{") {
                return AIAction(command: command, args: String(body[brace...]))
            }
            guard let space = body.firstIndex(where: { $0.isWhitespace }) else {
                return body.isEmpty ? nil : AIAction(command: clean(body), args: "")
            }
            return AIAction(command: clean(String(body[..<space])),
                            args: body[space...].trimmingCharacters(in: .whitespaces))
        }
    }

    private static func clean(_ word: String) -> String {
        word.hasPrefix("/") ? String(word.dropFirst()) : word
    }
}
