import Foundation

enum Mood: Equatable {
    case calm, daydream, bored, sleepy
    case listening, thinking, working(String), speaking, happy, poked(String), confused
    /// Keeping company during a pomodoro: studying, or on a break.
    case focusing, resting
    /// A little turn put on while idle.
    case acting(LookSlot)

    var emoji: String? {
        switch self {
        case .calm: nil
        case .daydream: "😶"
        case .bored: "🥱"
        case .sleepy: "😴"
        case .listening: "👀"
        case .thinking: "🤔"
        case .working(let emoji): emoji
        case .speaking: "💬"
        case .happy: "😆"
        case .poked(let emoji): emoji
        case .confused: "😵‍💫"
        case .focusing: "🍅"
        case .resting: "☕️"
        case .acting(.working): "💻"
        case .acting(.thinking): "🔮"
        case .acting(.waking): "🙆"
        case .acting(.celebrate): "⭐️"
        case .acting(.flirt): "😘"
        case .acting(.show): "💃"
        case .acting(.idle): nil
        }
    }

    var caption: String {
        switch self {
        case .calm, .happy, .poked: "在呢"
        case .daydream: "发呆中"
        case .bored: "好无聊…"
        case .sleepy: "打瞌睡"
        case .listening: "听你说"
        case .thinking: "思考中…"
        case .working: "忙活中…"
        case .speaking: "说话中"
        case .confused: "出错了"
        case .focusing: "陪你专注"
        case .resting: "休息中"
        case .acting(.working): "忙活一下"
        case .acting(.thinking): "琢磨中"
        case .acting(.waking): "伸个懒腰"
        case .acting(.celebrate): "开心～"
        case .acting(.flirt): "撒娇中"
        case .acting(.show): "臭美一下"
        case .acting(.idle): "在呢"
        }
    }
}
