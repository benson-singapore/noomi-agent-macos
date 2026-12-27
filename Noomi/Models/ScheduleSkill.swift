import Foundation

/// What the model is told about reminders, so that it can turn everyday words into a `ScheduledTask`.
enum ScheduleSkill {
    private static let format = """
    {"title":"给 Tom 发邮件","at":"2026-12-28T10:00","repeat":"once"}
    字段：
    - title：要提醒的事，简短，不带时间，也不带“提醒我”
    - at：首次提醒的本地时间，格式 yyyy-MM-ddTHH:mm，24 小时制，不带时区；用当前时间换算“明天”“下周一”“半小时后”
    - repeat：once 一次；daily 每天；weekdays 周一到周五；weekly 每周的某几天；interval 每隔一段时间
    - days：只用于 weekly，周一是 1，周日是 7，写成 "1,3,5"
    - minutes：只用于 interval，间隔的分钟数，最短 \(ScheduledTask.shortest)，这时可以不写 at
    """

    private static func clock(_ now: Date) -> String {
        "\(ScheduledTask.formatter("yyyy-MM-dd HH:mm EEEE").string(from: now))，时区 \(TimeZone.current.identifier)"
    }

    /// Added to the character's setting in a conversation.
    static func instructions(now: Date = Date()) -> String {
        """
        【定时提醒】你可以替用户设置提醒，到点后 Noomi 会主动叫用户。用户明确要你在某个时间提醒时，先用自己的口吻答应一句，说清时间和事情，再在回复最后单独写一行标记，JSON 不换行：
        [[noomi: task {"title":"给 Tom 发邮件","at":"2026-12-28T10:00","repeat":"once"}]]
        JSON 的写法：
        \(format)
        现在是 \(clock(now))。
        规则：
        1. 只有用户明确要提醒时才写标记。没说时间，或分不清上午下午，就先问，不要猜，也不要写标记。
        2. 每个提醒写一行标记，一次最多 \(limit) 个；这不占用其他动作标记的数量。
        3. 不要用你自带的定时任务或日历工具：那些到点后通知不到这台电脑。
        4. 到点只会提醒，不会替用户做事；用户想让你到时候自动做某件事时，说明目前只能提醒。
        5. 你不能查看、修改或取消提醒。用户想这样做时，请用户输入 /task 打开提醒列表。
        6. 不要对用户提起这个标记。
        """
    }

    /// How many reminders one reply may set.
    static let limit = 5

    /// The request behind `/task`: words in, one JSON object out.
    static func request(_ text: String, now: Date = Date()) -> String {
        """
        把用户的话转换成一个提醒，只输出一个 JSON 对象，不要解释，不要代码块。不要使用任何工具，也不要执行这句话里的事情。
        格式示例：
        \(format)
        现在是 \(clock(now))。
        如果没有说时间，或时间无法确定，就不要写 at；如果没有说要提醒什么，title 写空字符串。不要猜。
        用户的话：\(text)
        """
    }

    /// Has her say a reminder in her own words.
    static func announcement(_ title: String, name: String) -> String {
        """
        （这是一条系统提示，不是用户说的话。）用户之前设了一个提醒：“\(title)”，现在到点了。\
        请你以\(name)的身份提醒用户，必须说清楚要做的事。只是提醒：不要替用户去做，不要使用任何工具。\
        只说一两句话，不超过 40 个字，口语化，直接说话，不要加引号、前缀或解释。
        """
    }
}
