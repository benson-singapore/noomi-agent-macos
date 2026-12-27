import Foundation

/// Why Noomi comes to find you.
enum NudgeKind: String, Codable, CaseIterable, Identifiable {
    case water, move, study, fun, checkin, miss, morning, lunch, night
    /// Set off by the pomodoro clock, not by the schedule of idle visits.
    case pomodoroFocus, pomodoroBreak
    /// Set for a time by the user.
    case reminder
    var id: String { rawValue }

    /// The visits she makes when you have been quiet.
    static var visits: [NudgeKind] { allCases.filter { ![.pomodoroFocus, .pomodoroBreak, .reminder].contains($0) } }

    var emoji: String {
        switch self {
        case .water: "💧"
        case .move: "🚶"
        case .study: "📚"
        case .fun: "✨"
        case .checkin: "👀"
        case .miss: "💗"
        case .morning: "☀️"
        case .lunch: "🍚"
        case .night: "🌙"
        case .pomodoroFocus: "🍅"
        case .pomodoroBreak: "☕️"
        case .reminder: "⏰"
        }
    }

    var title: String {
        switch self {
        case .water: "提醒喝水"
        case .move: "久坐提醒"
        case .study: "催学习"
        case .fun: "今日趣事"
        case .checkin: "问问在干嘛"
        case .miss: "撒娇说想你"
        case .morning: "早安"
        case .lunch: "吃饭提醒"
        case .night: "晚安"
        case .pomodoroFocus: "该专注了"
        case .pomodoroBreak: "该休息了"
        case .reminder: "定时提醒"
        }
    }

    /// What the model is asked to do, in one sentence.
    var intent: String {
        switch self {
        case .water: "提醒用户该喝水了，语气像关心又有点唠叨的朋友"
        case .move: "用户已经坐在电脑前很久了，催他站起来走动、伸展一下"
        case .study: "督促用户别摸鱼了，该学习或干正事了，可以俏皮地威胁一下"
        case .fun: "跟用户分享一件今天想到的有趣小事或冷知识，让他想回你一句"
        case .checkin: "好久没聊天了，凑过来问用户现在在干嘛"
        case .miss: "好久没说话了，撒娇调戏一下用户，说你有点想他了"
        case .morning: "向用户道早安，说一句让人有精神的话"
        case .lunch: "提醒用户该吃饭了，别又拖着不吃"
        case .night: "催用户早点休息，向他道晚安"
        case .pomodoroFocus, .pomodoroBreak: "番茄钟到点了"
        case .reminder: "用户设的提醒到点了"
        }
    }

    /// Used when the model cannot be reached, so Noomi still shows up.
    var lines: [String] {
        switch self {
        case .water: ["咕嘟咕嘟～该喝水啦，杯子都空了吧？", "你已经好久没喝水了，快去倒一杯！", "补水时间到，喝完回来告诉我哦 💧"]
        case .move: ["坐太久啦，站起来走两步，我数三二一！", "腰在抗议了，起来伸个懒腰吧～", "去窗边看看远处，让眼睛歇一会儿。"]
        case .study: ["喂，别摸鱼啦，该干正事了！", "再不开始，我就要在你屏幕上画小乌龟了。", "先学二十分钟，学完我陪你玩，好不好？"]
        case .fun: ["你知道吗？章鱼有三颗心脏，是不是很酷！", "听说猫咪一天要睡十几个小时，我也想这样…", "刚想到：蜜蜂跳的舞是在给同伴指路哦。"]
        case .checkin: ["在干嘛呢？我在这儿发呆好久啦。", "咦，你是不是把我忘了？来聊两句嘛。", "嗨～忙完了吗？我有点无聊。"]
        case .miss: ["好久没理我了，我都有点想你了呢…", "你不在的时候我一直在看门口，哼。", "再不来找我，我就要生气啦～才怪，我想你。"]
        case .morning: ["早安！今天也要元气满满哦 ☀️", "起床啦起床啦，今天想先做什么？"]
        case .lunch: ["中午啦，吃饭了没？别又拖着！", "该吃饭了，吃点好的犒劳自己吧 🍚"]
        case .night: ["不早啦，早点休息，明天再陪你。", "晚安～放下手机，闭上眼睛，我在这儿守着你 🌙"]
        case .pomodoroFocus: ["休息结束，该专注啦！"]
        case .pomodoroBreak: ["专注完成，休息一下吧！"]
        case .reminder: ["时间到啦！"]
        }
    }
}

struct Nudge: Identifiable, Equatable {
    let id = UUID()
    var kind: NudgeKind
    var text: String
    var date = Date()
}

enum NudgePrompt {
    /// The request sent to the model; it answers as the character, in a line or two.
    static func make(_ kind: NudgeKind, name: String, now: Date, quietMinutes: Int) -> String {
        let clock = now.formatted(.dateTime.weekday(.wide).hour().minute().locale(Locale(identifier: "zh_CN")))
        return """
        （这是一条系统提示，不是用户说的话。）现在是\(clock)，用户已经约 \(quietMinutes) 分钟没有和你说话了。\
        请你以\(name)的身份主动找他：\(kind.intent)。\
        只说一两句话，不超过 40 个字，口语化，可以带一个表情，直接说话，不要加引号、前缀或解释。
        """
    }
}
