import AppKit
import Observation
import UserNotifications

enum PomodoroPhase: String, Codable {
    case focus, shortBreak, longBreak

    var isBreak: Bool { self != .focus }
    var emoji: String { self == .focus ? "🍅" : "☕️" }
    var title: String {
        switch self {
        case .focus: "专注"
        case .shortBreak: "短休息"
        case .longBreak: "长休息"
        }
    }
}

/// The pomodoro clock. Timing is exact and local: the end is a point in time, so sleeping or a busy
/// moment cannot make it drift. The model is only asked to understand speech when the rules cannot.
@Observable
final class Pomodoro {
    private(set) var phase: PomodoroPhase?
    /// Whole seconds left in the running phase.
    private(set) var remaining = 0
    private(set) var total = 1
    private(set) var paused = false
    private(set) var task: String?
    /// Focus rounds finished since the clock was started.
    private(set) var cycle = 0
    /// What would come next after a phase that was not started on its own.
    private(set) var upNext: PomodoroPhase?
    private(set) var todayCount = 0

    private var endsAt = Date()
    private var upNextSince = Date()
    private weak var model: AppModel?
    @ObservationIgnored private let notifier = PomodoroNotifier()
    private static let storeKey = "pomodoroState"
    private static let logKey = "pomodoroLog"
    private static let sessionsKey = "pomodoroSessions"

    var isActive: Bool { phase != nil }
    var progress: Double { total > 0 ? min(1, max(0, 1 - Double(remaining) / Double(total))) : 0 }
    /// Waiting for a word from the user to begin the next phase.
    var isAwaiting: Bool { phase == nil && upNext != nil && Date().timeIntervalSince(upNextSince) < 1800 }
    /// The clock is on the island and on her face: running, paused, or waiting for the next go-ahead.
    var isShowing: Bool { isActive || isAwaiting }

    func attach(_ model: AppModel) {
        self.model = model
        Self.migrateLog()
        todayCount = Self.today().filter(\.done).count
        restore()
    }

    // MARK: Controls

    func start(minutes: Int? = nil, task: String? = nil) {
        guard let model else { return }
        let length = minutes ?? Int(model.settings.prefs.pomodoroFocus)
        cycle = phase == nil ? 0 : cycle
        self.task = task
        begin(.focus, seconds: length * 60)
        notifier.prepare()
    }

    func startBreak(minutes: Int? = nil, long: Bool? = nil) {
        guard let model else { return }
        let prefs = model.settings.prefs
        let phase: PomodoroPhase = (long ?? (cycle > 0 && cycle % Int(prefs.pomodoroEvery) == 0)) ? .longBreak : .shortBreak
        let length = minutes ?? Int(phase == .longBreak ? prefs.pomodoroLong : prefs.pomodoroShort)
        begin(phase, seconds: length * 60)
        notifier.prepare()
    }

    func startNext() {
        guard let next = upNext else { return }
        next == .focus ? start(task: task) : startBreak(long: next == .longBreak)
    }

    func pause() {
        guard phase != nil, !paused else { return }
        remaining = secondsLeft()
        paused = true
        save()
    }

    func resume() {
        guard phase != nil, paused else { return }
        endsAt = Date().addingTimeInterval(Double(remaining))
        paused = false
        save()
    }

    func stop() {
        logPartialFocus()
        phase = nil
        upNext = nil
        paused = false
        task = nil
        cycle = 0
        save()
    }

    /// Moves on to the next phase without counting this one as finished.
    func skip() {
        guard let current = phase else { return startNext() }
        logPartialFocus()
        let next = following(current, counted: false)
        phase = nil
        next == .focus ? start(task: task) : startBreak(long: next == .longBreak)
    }

    private func begin(_ next: PomodoroPhase, seconds: Int) {
        phase = next
        total = seconds
        remaining = seconds
        endsAt = Date().addingTimeInterval(Double(seconds))
        paused = false
        upNext = nil
        save()
    }

    private func secondsLeft() -> Int {
        max(0, Int(endsAt.timeIntervalSinceNow.rounded(.up)))
    }

    private func following(_ finished: PomodoroPhase, counted: Bool) -> PomodoroPhase {
        guard finished == .focus, let model else { return .focus }
        let rounds = counted ? cycle : cycle + 1
        return rounds % max(1, Int(model.settings.prefs.pomodoroEvery)) == 0 ? .longBreak : .shortBreak
    }

    // MARK: Time passing

    func tick() {
        if upNext != nil, !isAwaiting, phase == nil { upNext = nil }
        guard phase != nil, !paused else { return }
        let left = secondsLeft()
        if left != remaining { remaining = left }
        if left <= 0 { finish() }
    }

    private func finish() {
        guard let model, let finished = phase else { return }
        let prefs = model.settings.prefs
        if finished == .focus {
            cycle += 1
            Self.record(Session(end: Date(), minutes: max(1, total / 60), task: task, done: true))
            todayCount = Self.today().filter(\.done).count
        }
        let next = following(finished, counted: true)
        let line = Self.alert(finished: finished, next: next, task: task, name: prefs.name)
        if prefs.pomodoroSound { NSSound(named: "Glass")?.play() }
        if prefs.pomodoroNotify {
            notifier.post(title: finished == .focus ? "专注完成 🍅" : "休息结束 ☕️", body: line)
        }
        model.proactive.announce(finished == .focus ? .pomodoroBreak : .pomodoroFocus, line, speak: prefs.pomodoroVoice)
        // The model hears about it too, so it can talk about how the day is going.
        if finished == .focus {
            let minutes = max(1, total / 60)
            let job = task.map { "，任务：\($0)" } ?? ""
            model.noteForModel(line, note: "番茄钟记录：用户刚刚完成了一个 \(minutes) 分钟的专注\(job)，今天已完成 \(todayCount) 个。")
        } else {
            model.noteForModel(line, note: "番茄钟记录：休息结束，等用户确认后开始下一个专注。")
        }
        // Every round waits for a go-ahead: the island's button, or a word in the chat.
        phase = nil
        upNext = next
        upNextSince = Date()
        paused = false
        save()
    }

    /// A focus round that was cut short still counts for the time spent, once it was worth noting.
    private func logPartialFocus() {
        guard phase == .focus else { return }
        let spent = (total - (paused ? remaining : secondsLeft())) / 60
        guard spent >= 5 else { return }
        Self.record(Session(end: Date(), minutes: spent, task: task, done: false))
    }

    // MARK: Persistence

    private struct Saved: Codable {
        var phase: PomodoroPhase
        var endsAt: Date
        var total: Int
        var paused: Bool
        var remaining: Int
        var task: String?
        var cycle: Int
    }

    private func save() {
        guard let phase else {
            UserDefaults.standard.removeObject(forKey: Self.storeKey)
            return
        }
        let saved = Saved(phase: phase, endsAt: endsAt, total: total, paused: paused, remaining: remaining, task: task, cycle: cycle)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
    }

    /// A clock left running when Noomi quit carries on, unless it ran out meanwhile.
    private func restore() {
        guard let data = UserDefaults.standard.data(forKey: Self.storeKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data)
        else { return }
        if !saved.paused, saved.endsAt.timeIntervalSinceNow <= 0 {
            UserDefaults.standard.removeObject(forKey: Self.storeKey)
            return
        }
        phase = saved.phase
        total = saved.total
        paused = saved.paused
        task = saved.task
        cycle = saved.cycle
        endsAt = saved.endsAt
        remaining = saved.paused ? saved.remaining : max(0, Int(saved.endsAt.timeIntervalSinceNow.rounded(.up)))
    }

    // MARK: Statistics

    struct Session: Codable, Equatable {
        var end: Date
        var minutes: Int
        var task: String?
        /// Ran to the end; otherwise it was stopped or skipped part-way.
        var done: Bool
    }

    struct Day: Identifiable {
        var date: Date
        var minutes: Int
        var rounds: Int
        var id: Date { date }
    }

    private static func sessions() -> [Session] {
        guard let data = UserDefaults.standard.data(forKey: sessionsKey) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return (try? decoder.decode([Session].self, from: data)) ?? []
    }

    private static func record(_ session: Session) {
        let cutoff = Date().addingTimeInterval(-180 * 86_400)
        let all = (sessions() + [session]).filter { $0.end > cutoff }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        if let data = try? encoder.encode(all) { UserDefaults.standard.set(data, forKey: sessionsKey) }
    }

    /// The first version only kept when a round ended; those become 25-minute rounds.
    private static func migrateLog() {
        guard UserDefaults.standard.data(forKey: sessionsKey) == nil,
              let old = UserDefaults.standard.array(forKey: logKey) as? [Double], !old.isEmpty else { return }
        old.forEach { record(Session(end: Date(timeIntervalSince1970: $0), minutes: 25, task: nil, done: true)) }
        UserDefaults.standard.removeObject(forKey: logKey)
    }

    private static func today() -> [Session] {
        let start = Calendar.current.startOfDay(for: Date())
        return sessions().filter { $0.end >= start }
    }

    /// Focus time per day, oldest first, ending today.
    func lastDays(_ count: Int = 7) -> [Day] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let all = Self.sessions()
        return (0..<count).reversed().map { back in
            let day = calendar.date(byAdding: .day, value: -back, to: today)!
            let next = calendar.date(byAdding: .day, value: 1, to: day)!
            let mine = all.filter { $0.end >= day && $0.end < next }
            return Day(date: day, minutes: mine.reduce(0) { $0 + $1.minutes }, rounds: mine.filter(\.done).count)
        }
    }

    /// Most common tasks over the last week, for the chart's footnote and the model.
    func topTasks(limit: Int = 3) -> [(task: String, minutes: Int)] {
        let since = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date()))!
        var totals: [String: Int] = [:]
        for session in Self.sessions() where session.end >= since {
            if let task = session.task, !task.isEmpty { totals[task, default: 0] += session.minutes }
        }
        return totals.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }

    static func duration(_ minutes: Int) -> String {
        minutes >= 60 ? "\(minutes / 60) 小时" + (minutes % 60 > 0 ? " \(minutes % 60) 分钟" : "") : "\(minutes) 分钟"
    }

    /// What the model is told about the pomodoro clock: the last seven days and the present moment.
    /// Empty when there is nothing to say.
    func contextForModel() -> String? {
        let days = lastDays()
        let minutes = days.reduce(0) { $0 + $1.minutes }
        let rounds = days.reduce(0) { $0 + $1.rounds }
        var lines: [String] = []
        if minutes > 0 {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "M月d日 EEE"
            lines.append("最近 7 天共完成 \(rounds) 个番茄，专注 \(Self.duration(minutes))，平均每天 \(Self.duration(minutes / 7))。")
            lines.append("每天专注：" + days.map { "\(formatter.string(from: $0.date)) \($0.minutes > 0 ? "\($0.minutes) 分钟（\($0.rounds) 个）" : "无")" }.joined(separator: "；"))
            let tasks = topTasks()
            if !tasks.isEmpty { lines.append("专注最多的事：" + tasks.map { "\($0.task) \(Self.duration($0.minutes))" }.joined(separator: "、")) }
        }
        if let phase {
            lines.append("现在正在\(phase.title)，\(paused ? "已暂停，" : "")还剩 \(Self.spoken(remaining))。")
        } else if let upNext {
            lines.append("上一个阶段刚结束，等用户确认开始\(upNext == .focus ? "专注" : "休息")。")
        }
        guard !lines.isEmpty else { return nil }
        return "（番茄钟数据，仅在用户问起专注、学习、效率时使用，如实回答，不要编造；没有数据的日子就是没专注）\n" + lines.joined(separator: "\n")
    }

    // MARK: Talking

    static func clock(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    static func spoken(_ seconds: Int) -> String {
        let minutes = seconds / 60, rest = seconds % 60
        if minutes == 0 { return "\(rest) 秒" }
        return rest == 0 || minutes >= 10 ? "\(minutes + (rest >= 30 && minutes >= 10 ? 1 : 0)) 分钟" : "\(minutes) 分 \(rest) 秒"
    }

    /// What she says when a phase ends.
    static func alert(finished: PomodoroPhase, next: PomodoroPhase, task: String?, name: String) -> String {
        let what = task.map { "「\($0)」" } ?? ""
        if finished == .focus {
            let lines = next == .longBreak
                ? ["\(what)专注结束啦，连着做完这么多，辛苦了！来个长休息，好好放松一下吧～",
                   "叮～时间到！这一大轮你做得太棒了，起来走走、喝口水，歇个长的。"]
                : ["\(what)专注完成！休息一下吧，站起来动一动，喝口水～",
                   "叮～时间到啦！这一个番茄你很乖，歇会儿眼睛，别一直盯着屏幕。",
                   "辛苦啦！\(what)这一轮结束了，先休息几分钟，我陪着你。"]
            return lines.randomElement()! + "准备好了点一下灵动岛上的“开始休息”。"
        }
        let lines = ["休息结束啦，该专注工作了！\(what)我们开始下一个番茄吧～",
                     "时间到～别赖着啦，回到状态，\(what)继续冲！",
                     "歇够了吧？该专注干活啦，我在旁边盯着你哦！"]
        return lines.randomElement()! + "准备好了点一下灵动岛上的“开始专注”。"
    }

    /// Handles a chat message that is a clock command; nil leaves it to the model.
    func respond(to text: String) -> String? {
        guard let command = PomodoroIntent.parse(text, active: isActive, paused: paused, awaiting: isAwaiting) else { return nil }
        return execute(command)
    }

    /// Carries out a command, whether it came from a sentence or a slash command, and says what happened.
    func execute(_ command: PomodoroCommand) -> String? {
        guard let model else { return nil }
        let prefs = model.settings.prefs
        let name = prefs.name
        switch command {
        case .start(let minutes, let job):
            let length = minutes ?? Int(prefs.pomodoroFocus)
            start(minutes: minutes, task: job)
            let what = job.map { "「\($0)」" } ?? ""
            return ["好，\(what)专注 \(length) 分钟，现在开始计时！别分心哦，我在旁边看着你～",
                    "收到！\(what)\(length) 分钟专注开始，加油，\(name)给你守着时间。",
                    "开工！\(length) 分钟的番茄钟已经转起来了，\(what)去吧～"].randomElement()!
        case .startBreak(let minutes, let long):
            startBreak(minutes: minutes, long: long)
            let length = minutes ?? Int(phase == .longBreak ? prefs.pomodoroLong : prefs.pomodoroShort)
            return "好，休息 \(length) 分钟。站起来动一动，喝口水，时间到了我叫你～"
        case .pause:
            guard isActive else { return "现在没有在计时呀，想开始就说“开始番茄钟”。" }
            pause()
            return "好，先暂停了，还剩 \(Self.spoken(remaining))。准备好了说“继续”。"
        case .resume:
            guard isActive else { return "现在没有在计时呀，想开始就说“开始番茄钟”。" }
            resume()
            return "继续！还剩 \(Self.spoken(remaining))，冲～"
        case .stop:
            guard isActive || upNext != nil else { return "现在没有在计时呀。" }
            stop()
            return "好，这个番茄钟取消了。想再来就跟我说一声。"
        case .skip:
            guard isActive || upNext != nil else { return "现在没有在计时呀，说“开始番茄钟”就开始。" }
            let wasBreak = phase?.isBreak ?? (upNext == .focus)
            skip()
            return wasBreak ? "好，不休息了，直接开始专注，\(Self.spoken(remaining))。" : "好，提前休息，\(Self.spoken(remaining))后叫你。"
        case .next:
            startNext()
            guard let phase else { return nil }
            return phase == .focus ? "好，开始专注 \(Self.spoken(remaining))，加油～" : "好，休息 \(Self.spoken(remaining))，放松一下～"
        case .status:
            let done = todayCount > 0 ? "今天已经完成 \(todayCount) 个番茄啦。" : "今天还没有完成的番茄，开始一个吧！"
            guard let phase else { return (upNext.map { "上一个阶段结束了，等你说“开始\($0 == .focus ? "专注" : "休息")”。" } ?? "现在没有在计时。") + done }
            let state = paused ? "（已暂停）" : ""
            return "\(phase.title)中\(state)，还剩 \(Self.spoken(remaining))。" + done
        case .configure(let which, let minutes):
            var message = ""
            switch which {
            case .focus: model.settings.prefs.pomodoroFocus = Double(minutes); message = "专注"
            case .short: model.settings.prefs.pomodoroShort = Double(minutes); message = "短休息"
            case .long: model.settings.prefs.pomodoroLong = Double(minutes); message = "长休息"
            }
            return "好，\(message)时间改成 \(minutes) 分钟了，下一轮开始生效。"
        }
    }
}

// MARK: Understanding what was said

enum PomodoroSetting { case focus, short, long }

enum PomodoroCommand {
    case start(minutes: Int?, task: String?)
    case startBreak(minutes: Int?, long: Bool?)
    case pause, resume, stop, skip, status, next
    case configure(PomodoroSetting, Int)
}

enum PomodoroIntent {
    private static let clockWords = ["番茄钟", "番茄", "pomodoro", "专注", "倒计时", "计时", "定时"]
    private static let startVerbs = ["开始", "开启", "开个", "开一", "来个", "来一", "启动", "设置", "设个", "设一", "定个", "定一", "帮我", "陪我", "我要", "我想", "想要", "开一下"]

    /// Whether the message is about the clock, and not about tomatoes or writing a timer program.
    private static func refersToClock(_ text: String) -> Bool {
        if has(text, ["计时器", "定时器", "代码", "函数", "程序", "脚本", "接口", "炒", "鸡蛋", "汤"]) { return false }
        if has(text, ["番茄钟", "pomodoro", "专注", "倒计时", "计时", "定时", "番茄工作", "几个番茄", "多少个番茄"]) { return true }
        return capture(#"(开始|开个|开一个|来个|来一个|启动|定个|设个|下一个|第.个)番茄"#, text) != nil
    }

    private static func has(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }

    static func parse(_ raw: String, active: Bool, paused: Bool, awaiting: Bool) -> PomodoroCommand? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty, text.count <= 60 else { return nil }
        // "明天十点提醒我…" is a reminder, not a clock; "休息 10 分钟，到点叫我" still is one.
        if has(text, ["定时任务", "定时提醒"]) { return nil }
        if let cue = ["提醒", "叫我"].compactMap({ text.range(of: $0)?.lowerBound }).min(),
           !has(text, ["番茄", "专注", "pomodoro", "计时"]), !text[..<cue].contains("休息") { return nil }
        let about = refersToClock(text)
        let short = text.count <= 8
        let minutes = Self.minutes(in: text)

        // "把专注时间改成 30 分钟"
        if let minutes, has(text, ["改成", "改为", "设成", "设为", "设置成", "设置为", "调成", "调到", "调为", "改到"]),
           has(text, ["时间", "时长", "分钟"]), !has(text, ["现在", "这次"]) {
            if text.contains("长休息") { return .configure(.long, minutes) }
            if text.contains("短休息") || text.contains("休息") { return .configure(.short, minutes) }
            if has(text, ["专注", "番茄", "工作"]) { return .configure(.focus, minutes) }
        }
        if has(text, ["停止", "结束", "取消", "关掉", "关闭", "不用了", "不要了", "放弃", "终止", "别计时"]),
           about || (active && short) {
            return .stop
        }
        if has(text, ["暂停", "先停一下", "停一下", "等一下", "等等"]), about || (active && short) { return .pause }
        if has(text, ["继续", "恢复", "接着"]), about || (paused && short) { return .resume }
        if has(text, ["还剩", "还有多久", "剩多久", "剩多少", "剩几分", "还有几分", "多久了", "进度", "到哪了", "第几个", "几个番茄", "多少个番茄", "完成了几个"]),
           about || active {
            return .status
        }
        if has(text, ["跳过", "不休息了", "不用休息", "休息够了", "歇够了", "下一轮", "下一个番茄", "下一阶段"]), about || active || awaiting {
            return .skip
        }
        if active, !paused, has(text, ["提前休息", "现在休息", "直接休息", "我想休息", "要休息", "休息一下"]), short || text.contains("提前") || text.contains("直接") {
            return .skip
        }
        // After a phase ended on its own: "好", "开始" are answers.
        if awaiting, short, has(text, ["好", "开始", "来吧", "可以", "行", "嗯", "继续"]) { return .next }

        let wantsBreak = has(text, ["开始休息", "开始长休息", "开始短休息", "来个休息", "进入休息", "休息吧"])
            || (text.contains("休息") && minutes != nil && !has(text, ["不休息", "不用休息", "专注"]))
        if wantsBreak { return .startBreak(minutes: minutes.map { min($0, 60) }, long: text.contains("长休息") ? true : text.contains("短休息") ? false : nil) }
        if awaiting, text.contains("休息"), short { return .next }

        let explicit = about && (has(text, startVerbs) || minutes != nil)
        if explicit || (about && short && !has(text, ["什么", "吗", "？", "?"])) {
            guard !has(text, ["什么是", "是什么", "怎么用", "原理"]) else { return nil }
            return .start(minutes: minutes.map { min(max($0, 1), 180) }, task: task(in: text))
        }
        return nil
    }

    /// "专注 25 分钟写周报" → "写周报"; "我要写周报，开个番茄钟" → "写周报".
    private static func task(in text: String) -> String? {
        var found: String?
        if let value = capture(#"(?:分钟|分|小时|钟头)\s*(?:的)?\s*(.{2,20})$"#, text) { found = value }
        if found == nil, let value = capture(#"^(?:我要|我想|我得|我需要|帮我|陪我)?\s*(.{2,20}?)\s*[，,。；;]\s*(?:开|来|帮我|陪我|启动|开始|定|设)"#, text) { found = value }
        if found == nil, let value = capture(#"(?:专注|番茄钟|番茄)\s*[:：]\s*(.{2,20})$"#, text) { found = value }
        guard var job = found?.trimmingCharacters(in: CharacterSet(charactersIn: " ，,。.！!吧呀啊哦哈来去做把")) else { return nil }
        for prefix in ["用来", "用于", "来", "去", "做", "来做"] where job.hasPrefix(prefix) { job.removeFirst(prefix.count) }
        guard job.count >= 2, !has(job, clockWords), !has(job, ["开始", "吧"]) else { return nil }
        return job
    }

    private static func capture(_ pattern: String, _ text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    /// "25分钟", "二十五分钟", "半小时", "1.5小时", "一小时".
    static func minutes(in text: String) -> Int? {
        if text.contains("半小时") || text.contains("半个小时") { return 30 }
        guard let regex = try? NSRegularExpression(pattern: #"([0-9]+(?:\.[0-9]+)?|[零一二两三四五六七八九十百]+)\s*(?:个)?\s*(小时|钟头|分钟|分|min|mins|minutes|h)"#),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let numberRange = Range(match.range(at: 1), in: text), let unitRange = Range(match.range(at: 2), in: text)
        else { return nil }
        let number = String(text[numberRange])
        guard let value = Double(number) ?? chinese(number).map(Double.init) else { return nil }
        let unit = String(text[unitRange])
        let minutes = ["小时", "钟头", "h"].contains(unit) ? value * 60 : value
        let rounded = Int(minutes.rounded())
        return rounded > 0 ? rounded : nil
    }

    private static func chinese(_ text: String) -> Int? {
        let digits: [Character: Int] = ["零": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        var total = 0, current = 0
        for character in text {
            if let digit = digits[character] {
                current = digit
            } else if character == "十" {
                total += (current == 0 ? 1 : current) * 10
                current = 0
            } else if character == "百" {
                total += (current == 0 ? 1 : current) * 100
                current = 0
            } else {
                return nil
            }
        }
        return total + current
    }
}

// MARK: System notifications

final class PomodoroNotifier: NSObject, UNUserNotificationCenterDelegate {
    private var asked = false

    /// Notifications need a real app bundle.
    private var available: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func prepare() {
        guard available, !asked else { return }
        asked = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(title: String, body: String) {
        guard available else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    // Shown even though Noomi counts as being in front.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list])
    }
}
