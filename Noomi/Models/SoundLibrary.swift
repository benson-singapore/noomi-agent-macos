import Foundation

/// A short sound that can accompany her voice. Listed in `Resources/Sounds/sounds.json`,
/// which the `noomi-sounds` skill maintains.
struct SoundEffect: Decodable, Identifiable {
    enum Rating: String, Decodable { case daily, adult }
    enum Kind: String, Decodable { case action, ambience }

    let id: String
    let name: String
    let rating: Rating
    let category: String
    let scene: String
    let kind: Kind
    /// People can be heard in it, so an open microphone may take it for the user.
    let vocal: Bool
    let file: String
    let duration: TimeInterval
    /// Seconds of near silence to skip at the beginning.
    let start: TimeInterval?
    let license: String
    let author: String
    let source: String

    /// Folders under Resources are flattened in the app, so the file name alone finds it.
    var url: URL? { Bundle.main.url(forResource: file, withExtension: nil) }
    var needsCredit: Bool { license.hasPrefix("CC BY") }
}

/// The sounds that come with the app.
enum SoundLibrary {
    static let all: [SoundEffect] = {
        struct Catalog: Decodable { let sounds: [SoundEffect] }
        guard let url = Bundle.main.url(forResource: "sounds", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data)
        else { return [] }
        return catalog.sounds
    }()

    /// Adult sounds are only included when asked for.
    static func sounds(includingAdult: Bool = false) -> [SoundEffect] {
        includingAdult ? all : all.filter { $0.rating == .daily }
    }

    // MARK: Chosen by the model

    /// How many sounds one reply may have.
    static let limit = 2

    /// The library works like a skill: every message carries only the list of shelves, and what is on
    /// a shelf is shown to the model once it has asked for something from there.
    struct Shelf {
        let category: String
        let rating: SoundEffect.Rating
        let sounds: [SoundEffect]
        var hint: String? { SoundLibrary.hints[category] }
    }

    /// A place she can be in. Few enough to be listed in every message, so no second question is needed.
    struct Scene {
        let name: String
        /// The place itself, then a quieter detail.
        let layers: [SoundEffect]
    }

    enum SceneChange {
        case enter(Scene)
        case leave
    }

    private static let sceneLayers: KeyValuePairs = [
        "早晨起床": ["birds_morning", "clock_tick"],
        "早餐厨房": ["fridge_hum", "fried_egg"],
        "做饭": ["extractor_hood", "frying_pan"],
        "雨天在家": ["rain_drops_window", "cat_purr_long"],
        "夜晚阳台": ["balcony_night_city"],
        "冬夜炉边": ["fireplace", "clock_tick"],
        "夏夜": ["crickets", "electric_fan"],
        "办公室": ["air_conditioner", "keyboard_typing"],
        "公交": ["bus_interior"],
        "地铁": ["metro_interior"],
        "开车": ["car_interior"],
        "咖啡馆": ["cafe_ambience"],
        "菜市场": ["covered_market"],
        "公园散步": ["wind_trees", "birds_morning"],
        "海边": ["sea_waves"],
    ]

    /// - Parameter inCall: leaves out the places with people talking. Going on and on beside an open
    ///   microphone, they would be taken for the user.
    static func scenes(inCall: Bool) -> [Scene] {
        sceneLayers.compactMap { name, ids in
            let layers = ids.compactMap { sound($0) }
            return layers.isEmpty || inCall && layers.contains(where: \.vocal) ? nil : Scene(name: name, layers: layers)
        }
    }

    /// Reads “场景/雨天在家” or “none”. Nil, for a name that is not known, leaves things as they are.
    static func change(_ marker: String, in scenes: [Scene]) -> SceneChange? {
        if marker == "none" { return .leave }
        let name = marker.split(whereSeparator: { "/／".contains($0) }).last?.trimmingCharacters(in: .whitespaces)
        return scenes.first { $0.name == name }.map { .enter($0) }
    }

    /// What the model wrote in a marker: which shelf, and what should be heard.
    struct Wish {
        let shelf: Shelf
        let words: String
    }

    /// What each shelf holds, where its name does not say enough. A new one works without.
    private static let hints = [
        "起床洗漱": "闹钟、洗脸刷牙、化妆、香水、泡澡放水、抖被子、拉窗帘",
        "早餐厨房": "咖啡、烧水、煎蛋、吐司、冰箱、放杯子",
        "做饭": "切菜、炒菜、微波炉、油烟机、洗碗",
        "吃饭": "餐具碰盘子、摆盘",
        "零食饮料": "薯片、饼干、水果、嗦面、倒水、开汽水、喝酒碰杯",
        "在家日常": "翻书、打扫、洗衣机、开关灯、开门、门铃、拖鞋、衣柜、空调风扇、窗边雨滴、壁炉",
        "通勤路上": "电梯、地铁公交、开车、路口、自行车、行李箱",
        "公司": "打印机、翻文件、鼠标、写字、剪刀胶带",
        "逛街买菜": "超市结账、购物车、塑料袋、商场市集",
        "亲密氛围": "亲吻、心跳、衣料、拉链、淋浴洗澡",
        "日常场景": "键盘打字、手机、拍照、打游戏、吹风机、高跟鞋、跑步、开关门、拆礼物、伞下雨声",
        "胖橘": "家里的猫：喵叫、呼噜、吃猫粮、喝水",
        "自然天气": "打雷下雨、风、鸟叫虫鸣、海浪溪流、踩雪踩落叶",
        "嘴巴交缠": "舔舐、湿润声",
        "撞击": "拍打、节奏",
        "床与衣物": "床的吱呀声、皮带、丝袜",
        "其他": "玩具、手铐",
    ]

    static func shelves(adult: Bool) -> [Shelf] {
        let usable = sounds(includingAdult: adult)
        var order: [String] = []
        for sound in usable where !order.contains(sound.category) { order.append(sound.category) }
        return order.map { category in
            let sounds = usable.filter { $0.category == category }
            return Shelf(category: category, rating: sounds[0].rating, sounds: sounds)
        }
    }

    static func sound(_ id: String) -> SoundEffect? {
        all.first { $0.id == id }
    }

    /// Reads “胖橘/打呼噜”. Nil when there is no such shelf.
    static func wish(_ marker: String, in shelves: [Shelf]) -> Wish? {
        let parts = marker.split(maxSplits: 1, whereSeparator: { "/／".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[1].isEmpty,
              let shelf = shelves.first(where: { $0.category == parts[0] }) else { return nil }
        return Wish(shelf: shelf, words: parts[1])
    }

    /// The second step: what is on the shelf, for the model to pick from by number.
    static func question(_ wish: Wish, sentence: String, recent: Set<String>) -> String {
        let list = wish.shelf.sounds.enumerated().map { index, sound in
            "\(index + 1). \(sound.name)" + (sound.scene.isEmpty ? "" : "（\(sound.scene)）")
                + (recent.contains(sound.id) ? "【刚放过】" : "")
        }
        return """
        为一句台词挑一个背景音效。
        台词：\(sentence)
        想要的声音：\(wish.words)
        可选音效：
        \(list.joined(separator: "\n"))
        选真正对得上的那一个；几个都合适时，避开刚放过的。没有对得上的就选 0，不要勉强。
        只回复一个数字，不要解释。
        """
    }

    /// The sound a reply to `question` names; nil for 0 or anything unusable.
    static func answer(_ reply: String, to wish: Wish) -> SoundEffect? {
        // The last number, as some models think aloud first.
        guard let number = reply.split(whereSeparator: { !("0"..."9").contains($0) }).last.flatMap({ Int($0) }),
              wish.shelf.sounds.indices.contains(number - 1) else { return nil }
        return wish.shelf.sounds[number - 1]
    }

    /// Added to the character's setting when the reply is read aloud.
    /// - Parameters:
    ///   - current: the scene still to be heard from the replies before.
    ///   - recent: sounds heard in the last few minutes; the history does not show them.
    static func instructions(_ shelves: [Shelf], scenes: [Scene], current: String?, recent: [SoundEffect]) -> String {
        func index(_ rating: SoundEffect.Rating) -> String {
            shelves.filter { $0.rating == rating }
                .map { "- \($0.category)" + ($0.hint.map { "：\($0)" } ?? "") }.joined(separator: "\n")
        }
        var text = """
        【音效】你的回复会被朗读出来，可以让用户听到你身边的声音。声音分两层，都用标记写在回复里，应用会把标记从文字和朗读里去掉。
        一、场景底噪：你此刻所在的地方，会一直垫在说话声下面，跨越多条回复。每次回复开头都先判断，写且只写一个：
        [[sfx: 场景/场景名]]：能确定你此刻在哪儿。还在原来的地方就写同一个名字，声音不会中断。
        [[sfx: none]]：安静，原来的底噪也会淡出。
        可用场景：\(scenes.map(\.name).joined(separator: "、"))。
        现在的底噪：\(current ?? "无")。
        二、点缀音效：一个具体的动作或声音，可有可无，多数回复不需要：
        [[sfx: 分类/想要的声音]]
        分类必须是下面目录里的原名，想要的声音用几个字说清是什么在响，应用会从该分类里找。写在某句话前面，就和那句话一起响；写在整条回复的最后，就在话音落下后响，适合亲一下、放下杯子、关门这类收尾。
        例如：[[sfx: none]]这里我建议把存储和界面分开。
        例如：[[sfx: 场景/雨天在家]]外面还在下雨，我窝在沙发上呢。
        例如：[[sfx: none]][[sfx: 胖橘/打呼噜]]胖橘正趴我腿上睡着呢。
        例如：[[sfx: none]]那我先去睡啦，晚安。[[sfx: 在家日常/关灯]]
        点缀目录：
        \(index(.daily))
        怎么判断：
        1. 先看话题。在讨论工作、项目、架构设计、写代码、查资料，或话题严肃、用户难过时，一律 none，也不加点缀，即使话里出现了能对上声音的词。刚才在讨论这些、用户只是回一句“好的”“继续”，也算。
        2. 场景要和时间、你之前说过的行踪一致，没有明确变化就不要换。不知道自己在哪儿就 none，不要为了放声音硬编。
        3. 点缀只在这个声音此刻就在你身边响着时才加。“胖橘趴在我腿上”可以，“胖橘昨天打了疫苗”不行。场景里已经有的声音不用再点缀。
        4. 目录里没有贴切的、要硬凑才对得上，就不加。用户主动想听某个声音时照给。
        5. 点缀通常最多 1 个，用户明确想多听时最多 \(limit) 个。
        6. 不要对用户提起标记或判断过程，也不要用文字描写音效。
        """
        let adult = index(.adult)
        if !adult.isEmpty {
            text += "\n成人音效目录（用户已确认年满 18 周岁并主动开启，文字聊天和语音通话里都可以用，不限于特定情境；和你这句话对得上就自然带上，不用等用户开口要。用户或你扮演的角色可能未成年时，一律不用）：\n\(adult)"
        }
        if !recent.isEmpty {
            text += "\n刚刚已经放过的点缀：\(recent.map(\.name).joined(separator: "、"))。别频繁放，也别重复同一个，除非用户想再听。"
        }
        return text
    }
}
