import Foundation

/// Something the user wants to be reminded of at a set time.
struct ScheduledTask: Codable, Identifiable, Equatable {
    enum Repeat: String, Codable, CaseIterable, Identifiable {
        case once, daily, weekdays, weekly, interval
        var id: Self { self }
        var title: String {
            switch self {
            case .once: "一次"
            case .daily: "每天"
            case .weekdays: "工作日"
            case .weekly: "每周"
            case .interval: "每隔一段时间"
            }
        }
    }

    enum State: String, Codable { case waiting, done, missed, off }

    /// The shortest interval, in minutes.
    static let shortest = 15

    var id = UUID()
    var title = ""
    /// When it goes off next; for one that is over, when it was due.
    var next = Date()
    var rule = Repeat.once
    /// The time of day of the rules that go by the clock.
    var hour = 9
    var minute = 0
    /// Weekdays for `weekly`, Monday being 1.
    var days: [Int] = []
    /// Minutes between two reminders for `interval`.
    var minutes = 60
    var state = State.waiting
    /// When a one-off was done with.
    var closedAt: Date?

    // MARK: When

    /// The first time after `date` that the rule asks for; nil when there is none.
    func following(_ date: Date) -> Date? {
        let wanted: Set<Int>
        switch rule {
        case .once: return nil
        case .interval: return date.addingTimeInterval(Double(max(Self.shortest, minutes)) * 60)
        case .daily: wanted = Set(1...7)
        case .weekdays: wanted = Set(1...5)
        case .weekly: wanted = Set(days)
        }
        let calendar = Calendar.current
        var day = date
        for _ in 0..<8 {
            guard let found = calendar.nextDate(after: day, matching: DateComponents(hour: hour, minute: minute, second: 0),
                                                matchingPolicy: .nextTime) else { return nil }
            if wanted.contains(Self.weekday(found)) { return found }
            day = found
        }
        return nil
    }

    /// Starts it, the first time at `date` or as soon after as the rule allows.
    mutating func begin(at date: Date?, now: Date = Date()) throws {
        if let date {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            hour = parts.hour ?? hour
            minute = parts.minute ?? minute
        }
        switch rule {
        case .once:
            guard let date else { throw TaskError.needsTime }
            // Working it out took a moment, which "in one minute" may not have to spare.
            guard date > now.addingTimeInterval(-60) else { throw TaskError.past }
            next = date
        case .interval:
            guard minutes >= Self.shortest else { throw TaskError.tooOften }
            next = date.flatMap { $0 > now ? $0 : nil } ?? now.addingTimeInterval(Double(minutes) * 60)
        case .daily, .weekdays, .weekly:
            guard let date else { throw TaskError.needsTime }
            if rule == .weekly, days.isEmpty { days = [Self.weekday(date)] }
            guard let first = following(max(now, date.addingTimeInterval(-1))) else { throw TaskError.unreadable }
            next = first
        }
        state = .waiting
        closedAt = nil
    }

    private static func weekday(_ date: Date) -> Int {
        (Calendar.current.component(.weekday, from: date) + 5) % 7 + 1
    }

    // MARK: From the model

    /// Reads the JSON object the model was asked for; see `ScheduleSkill`.
    static func parse(_ reply: String, now: Date = Date()) throws -> ScheduledTask {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let json = (try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8))) as? [String: Any]
        else { throw TaskError.unreadable }

        var task = ScheduledTask()
        let title = (json["title"] as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !title.isEmpty else { throw TaskError.needsTitle }
        task.title = String(title.prefix(60))
        if let rule = json["repeat"] as? String, !rule.isEmpty {
            guard let known = Repeat(rawValue: rule.lowercased()) else { throw TaskError.unreadable }
            task.rule = known
        }
        // "1,3,5" as asked for, or a list, which reads the same once only its digits are kept.
        let digits = json["days"].map { "\($0)" }?.compactMap(\.wholeNumberValue) ?? []
        task.days = Set(digits.filter { (1...7).contains($0) }).sorted()
        if let minutes = json["minutes"] {
            task.minutes = (minutes as? NSNumber)?.intValue ?? Int("\(minutes)") ?? task.minutes
        }
        var date: Date?
        if let at = json["at"] as? String, !at.trimmingCharacters(in: .whitespaces).isEmpty {
            let text = at.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T").prefix(16)
            guard let read = formatter("yyyy-MM-dd'T'HH:mm", locale: "en_US_POSIX").date(from: String(text))
            else { throw TaskError.unreadable }
            date = read
        }
        try task.begin(at: date, now: now)
        return task
    }

    // MARK: In words

    static func formatter(_ format: String, locale: String = "zh_CN") -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale)
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter
    }

    private static func dayName(_ date: Date) -> String? {
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: calendar.startOfDay(for: date)).day
        return switch days {
        case -1: "昨天"
        case 0: "今天"
        case 1: "明天"
        case 2: "后天"
        default: nil
        }
    }

    private static func plainDay(_ date: Date) -> String {
        let sameYear = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
        return formatter(sameYear ? "M月d日" : "yyyy年M月d日").string(from: date)
    }

    /// "明天 10:00", "12月30日 10:00".
    static func short(_ date: Date) -> String {
        "\(dayName(date) ?? plainDay(date)) \(formatter("HH:mm").string(from: date))"
    }

    /// "明天（12月28日周一）10:00", so that a date the model got wrong stands out.
    static func full(_ date: Date) -> String {
        let day = plainDay(date) + formatter("EEE").string(from: date)
        let time = formatter("HH:mm").string(from: date)
        return dayName(date).map { "\($0)（\(day)）\(time)" } ?? "\(day) \(time)"
    }

    /// "明天 10:00", "每周一、三 09:00", "每 30 分钟".
    var schedule: String {
        let time = String(format: "%02d:%02d", hour, minute)
        switch rule {
        case .once: return Self.short(next)
        case .daily: return "每天 \(time)"
        case .weekdays: return "工作日 \(time)"
        case .weekly:
            let names = Array("一二三四五六日")
            return "每周" + days.map { String(names[$0 - 1]) }.joined(separator: "、") + " \(time)"
        case .interval: return "每 " + Pomodoro.duration(minutes)
        }
    }

    /// What she says once it is set, going by what was really stored.
    var promise: String {
        rule == .once ? "\(Self.full(next)) 提醒你：\(title)。"
            : "\(schedule) 提醒你：\(title)。下次是\(Self.full(next))。"
    }
}

enum TaskError: LocalizedError {
    case needsTime, needsTitle, past, tooOften, unreadable, full

    var errorDescription: String? {
        switch self {
        case .needsTime: "什么时候提醒你？"
        case .needsTitle: "要提醒你什么？"
        case .past: "这个时间已经过去了，换一个吧。"
        case .tooOften: "间隔最短 \(ScheduledTask.shortest) 分钟。"
        case .unreadable: "没听懂这个提醒，换个说法再试试？"
        case .full: "提醒已经有 \(Scheduler.limit) 个了，先到设置里清理一下吧。"
        }
    }
}
