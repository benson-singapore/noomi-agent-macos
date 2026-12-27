import Foundation

/// A command typed as "/name": exact, local, never sent to the model.
struct SlashCommand: Identifiable, Equatable {
    let id: String
    /// What follows the slash.
    var name: String
    var aliases: [String] = []
    var icon: String
    var title: String
    /// How arguments are written, if there are any.
    var usage: String?

    func matches(prefix: String) -> Bool {
        let key = prefix.lowercased()
        return key.isEmpty || name.hasPrefix(key) || aliases.contains { $0.lowercased().hasPrefix(key) }
    }

    func matches(exactly word: String) -> Bool {
        let key = word.lowercased()
        return name == key || aliases.contains { $0.lowercased() == key }
    }
}

/// What has been typed after a slash.
struct SlashInput: Equatable {
    var word: String
    var args: String
    var hasArgs: Bool
}

enum SlashCommands {
    /// Starts the id of a command that opens a page.
    static let sitePrefix = "site:"

    /// Splits "/focus 45 write" into the word and the arguments; nil when it is not a slash command.
    static func parse(_ draft: String) -> SlashInput? {
        guard draft.hasPrefix("/"), !draft.hasPrefix("//") else { return nil }
        let body = draft.dropFirst()
        guard !body.contains("\n") else { return nil }
        if let space = body.firstIndex(where: { $0 == " " || $0 == "　" }) {
            return SlashInput(word: String(body[..<space]), args: body[body.index(after: space)...].trimmingCharacters(in: .whitespaces), hasArgs: true)
        }
        return SlashInput(word: String(body), args: "", hasArgs: false)
    }

    /// Every command, the ones that make sense right now first.
    @MainActor
    static func ordered(for clock: Pomodoro, sites: [WebPanelEntry]) -> [SlashCommand] {
        var table: [SlashCommand] = [
            .init(id: "focus", name: "focus", aliases: ["专注", "番茄", "番茄钟", "开始"], icon: "🍅",
                  title: "开始专注（可带分钟和事情）", usage: "/focus 45 写周报"),
            .init(id: "break", name: "break", aliases: ["休息"], icon: "☕️",
                  title: "开始休息（可带分钟，/break 长）", usage: "/break 10"),
            .init(id: "pause", name: "pause", aliases: ["暂停"], icon: "⏸",
                  title: clock.isActive && !clock.paused ? "暂停（还剩 \(Pomodoro.clock(clock.remaining))）" : "暂停计时"),
            .init(id: "resume", name: "resume", aliases: ["继续"], icon: "▶️",
                  title: clock.paused ? "继续计时（还剩 \(Pomodoro.clock(clock.remaining))）" : "继续计时"),
            .init(id: "next", name: "next", aliases: ["下一轮", "确认"], icon: "⏭",
                  title: clock.upNext == .focus ? "开始下一个专注" : clock.upNext != nil ? "开始休息" : "开始下一轮"),
            .init(id: "skip", name: "skip", aliases: ["跳过"], icon: "⏩",
                  title: clock.phase == .focus ? "提前休息" : clock.phase != nil || clock.upNext == .focus ? "跳过休息，直接专注" : "跳过这一段"),
            .init(id: "end", name: "end", aliases: ["结束", "取消"], icon: "⏹", title: "结束番茄钟"),
            .init(id: "progress", name: "progress", aliases: ["进度", "统计"], icon: "📊", title: "看看进度和今天完成了几个"),
            .init(id: "task", name: "task", aliases: ["提醒", "任务", "定时任务"], icon: "⏰",
                  title: "设置提醒，不带内容则查看列表", usage: "/task 明天上午10点提醒我发邮件"),
            .init(id: "new", name: "new", aliases: ["新会话"], icon: "✏️", title: "开始新会话"),
            .init(id: "stop", name: "stop", aliases: ["中断", "停止回复"], icon: "✋", title: "停止回复和朗读"),
            .init(id: "call", name: "call", aliases: ["通话", "打电话", "挂断"], icon: "📞", title: "开始或挂断语音通话"),
            .init(id: "wardrobe", name: "wardrobe", aliases: ["换装", "形象"], icon: "👗", title: "打开快速换装"),
            .init(id: "history", name: "history", aliases: ["记录", "历史", "聊天记录"], icon: "🕘", title: "打开聊天记录"),
            .init(id: "memory", name: "memory", aliases: ["记忆", "我的记忆"], icon: "🧠", title: "查看和管理记忆"),
            .init(id: "settings", name: "settings", aliases: ["设置"], icon: "⚙️", title: "打开设置"),
            .init(id: "help", name: "help", aliases: ["帮助", "命令"], icon: "❓", title: "列出所有命令"),
        ]
        // Built-in commands keep their words; a page cannot take one over.
        var taken = Set(table.flatMap { [$0.name] + $0.aliases })
        for site in BuiltinSites.entries + sites {
            let name = site.commandName
            guard !name.isEmpty, !taken.contains(name) else { continue }
            let aliases = site.aliasNames.filter { !taken.contains($0) }
            taken.formUnion([name] + aliases)
            let title = site.id == BuiltinSites.musicID ? "随机听歌，或搜索并播放"
                : site.id == BuiltinSites.searchID ? "用 Google 搜索"
                : site.id == BuiltinSites.openID ? "打开一个网址"
                : site.searchTemplate != nil ? "打开或搜索 \(site.title)" : "打开 \(site.title)"
            table.append(.init(id: sitePrefix + site.id.uuidString, name: name, aliases: aliases,
                               icon: site.icon.flatMap { $0.isEmpty ? nil : String($0.prefix(2)) } ?? "🌐",
                               title: title, usage: site.id == BuiltinSites.openID ? "/\(name) youtube.com"
                                   : site.searchTemplate == nil ? nil : "/\(name) 关键词"))
        }
        let order: [String]
        if clock.isAwaiting {
            order = ["next", "skip", "end", "progress", "focus", "break"]
        } else if clock.isActive, clock.paused {
            order = ["resume", "end", "skip", "progress"]
        } else if clock.isActive {
            order = ["pause", "end", "skip", "progress"]
        } else {
            order = ["focus", "break", "progress", "task", sitePrefix + BuiltinSites.musicID.uuidString, sitePrefix + BuiltinSites.youtubeID.uuidString, sitePrefix + BuiltinSites.searchID.uuidString, sitePrefix + BuiltinSites.openID.uuidString, "new", "call", "wardrobe", "history", "memory", "stop", "settings", "help"]
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        return table.enumerated().sorted { a, b in
            let (ra, rb) = (rank[a.element.id] ?? 100 + a.offset, rank[b.element.id] ?? 100 + b.offset)
            return ra < rb
        }.map(\.element)
    }

    /// The commands that fit what has been typed so far.
    @MainActor
    static func matches(_ input: SlashInput, clock: Pomodoro, sites: [WebPanelEntry]) -> [SlashCommand] {
        let all = ordered(for: clock, sites: sites)
        if input.hasArgs { return all.filter { $0.matches(exactly: input.word) } }
        return all.filter { $0.matches(prefix: input.word) }
    }
}
