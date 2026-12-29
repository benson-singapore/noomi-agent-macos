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

    /// The library works like a skill: every message carries only the list of shelves, and what is on
    /// a shelf is shown to the model once it has asked for something from there.
    struct Shelf {
        let category: String
        let rating: SoundEffect.Rating
        let sounds: [SoundEffect]
    }

    /// What can be heard around her, put together by the model from the recordings of surroundings.
    struct Scene {
        /// The place itself, then quieter details.
        let layers: [SoundEffect]
        var name: String { layers.map(\.name).joined(separator: "+") }
    }

    /// More at once is only noise.
    private static let layerLimit = 3

    enum SceneChange {
        case enter(Scene)
        case leave
    }

    /// Places the model may name instead of the recordings; earlier replies in its session did.
    private static let places: KeyValuePairs = [
        "早晨起床": ["birds_morning", "clock_tick"],
        "早餐厨房": ["fridge_hum", "fried_egg"],
        "做饭": ["extractor_hood", "frying_pan"],
        "雨天在家": ["rain_drops_window", "cat_purr_long"],
        "雷雨在家": ["thunderstorm"],
        "夜晚阳台": ["balcony_night_city"],
        "冬夜炉边": ["fireplace", "clock_tick"],
        "夏夜": ["crickets", "electric_fan"],
        "办公室": ["air_conditioner", "keyboard_typing"],
        "路边": ["street_crossroads"],
        "雨天路上": ["rain_umbrella", "street_crossroads"],
        "公交站": ["bus_stop"],
        "雨天公交站": ["rain_umbrella", "bus_stop"],
        "公交": ["bus_interior"],
        "地铁": ["metro_interior"],
        "开车": ["car_interior"],
        "雨天坐车": ["rain_windshield", "car_interior"],
        "餐厅": ["restaurant_ambience"],
        "商场": ["mall_arcade"],
        "咖啡馆": ["cafe_ambience"],
        "菜市场": ["covered_market"],
        "公园散步": ["wind_trees", "birds_morning"],
        "海边": ["sea_waves"],
    ]

    /// An even hum with nothing happening in it. Going on for minutes it is only a nuisance.
    private static let drones: Set = ["air_conditioner", "fridge_hum", "electric_fan", "extractor_hood"]

    /// Everything that can go on in the background.
    /// - Parameter inCall: leaves out recordings with people talking. Going on and on beside an open
    ///   microphone, they would be taken for the user.
    static func surroundings(inCall: Bool) -> [SoundEffect] {
        sounds().filter { $0.kind == .ambience && !drones.contains($0.id) && !(inCall && $0.vocal) }
    }

    /// Reads “场景/公交站+伞下雨声” or “none”. Nil, when nothing in it is known, leaves things as they are.
    static func change(_ marker: String, in usable: [SoundEffect]) -> SceneChange? {
        if marker == "none" { return .leave }
        var names = marker[...]
        for prefix in ["场景/", "场景／"] where names.hasPrefix(prefix) { names = names.dropFirst(prefix.count) }
        var layers: [SoundEffect] = []
        /// She is somewhere else now, only with nothing to be heard there.
        var isQuiet = false
        for part in names.split(whereSeparator: { "+＋、,，".contains($0) }) {
            let name = part.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            let found: [SoundEffect] = if let exact = usable.first(where: { $0.name == name }) {
                [exact]
            } else if let place = places.first(where: { $0.key == name }) {
                place.value.compactMap { id in usable.first { $0.id == id } }
            } else {
                usable.first { $0.name.contains(name) || name.contains($0.name) }.map { [$0] } ?? []
            }
            if found.isEmpty, places.contains(where: { $0.key == name }) || all.contains(where: { $0.name == name }) { isQuiet = true }
            for sound in found where !layers.contains(where: { $0.id == sound.id }) { layers.append(sound) }
        }
        if layers.isEmpty { return isQuiet ? .leave : nil }
        return .enter(Scene(layers: Array(layers.prefix(layerLimit))))
    }

    /// What the model wrote in a marker: which shelf, and what should be heard.
    struct Wish {
        let shelf: Shelf
        let words: String
    }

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
    static func question(_ wish: Wish, sentence: String, place: String?, recent: Set<String>) -> String {
        let list = wish.shelf.sounds.enumerated().map { index, sound in
            "\(index + 1). \(sound.name)" + (sound.scene.isEmpty ? "" : "（\(sound.scene)）")
                + (recent.contains(sound.id) ? "【刚放过】" : "")
        }
        return """
        为一句台词挑一个背景音效。
        台词：\(sentence)
        说话人此刻在：\(place ?? "不确定")
        想要的声音：\(wish.words)
        可选音效：
        \(list.joined(separator: "\n"))
        选真正对得上、也会出现在这个地方的那一个；几个都合适时，避开刚放过的。没有对得上的就选 0，不要勉强。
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
    ///   - last: where she was a while ago, though it has since gone quiet.
    ///   - recent: sounds heard in the last few minutes; the history does not show them.
    static func instructions(_ shelves: [Shelf], surroundings: [SoundEffect], current: String?, last: String?, recent: [SoundEffect]) -> String {
        func index(_ rating: SoundEffect.Rating) -> String {
            shelves.filter { $0.rating == rating }
                .map { "- \($0.category)：" + $0.sounds.map(\.name).joined(separator: "、") }.joined(separator: "\n")
        }
        var text = """
        【音效】你的回复会被朗读出来，用户能听到你身边的声音，靠的就是下面的标记：写了标记才会响。所以不要说“隔着屏幕听不到”这类话。声音分两层，都用标记写在回复里，应用会把标记从文字和朗读里去掉。
        一、环境底噪：你此刻身边一直有的声音，会垫在说话声下面，跨越多条回复。由你根据自己现在的处境决定：在哪儿、几点、什么天气、旁边有什么在响。每次回复开头写且只写一个：
        [[sfx: 场景/声音名]] 或 [[sfx: 场景/声音名+声音名]]：从下面的环境声里自由组合 1 到 \(layerLimit) 个，最主要的写在最前。处境没变就照写同样的组合，声音不会中断；只变了一部分（如雨停了、上了车）就只换那一部分。
        [[sfx: none]]：身边确实安静，原来的底噪也会淡出。
        可用的环境声：\(surroundings.map(\.name).joined(separator: "、"))。
        用户那边现在是 \(Date().formatted(date: .abbreviated, time: .shortened))。
        现在的底噪：\(current ?? last.map { "已淡出，但你刚才在“\($0)”，没离开就接着写它" } ?? "无")。
        二、点缀音效：一个具体的动作或声音，偶尔用来点睛。默认不加，多数回复没有点缀才自然：
        [[sfx: 分类/想要的声音]]
        分类必须是下面目录里的原名，想要的声音照抄该分类里的声音名，照抄才能立刻响起来。写在某句话前面，就和那句话一起响；写在整条回复的最后，就在话音落下后响，适合亲一下、放下杯子、关门这类收尾。
        例如：你在安静的办公室，用户问代码 → [[sfx: none]]这里我建议把存储和界面分开。
        例如：你在雨里等公交，不管聊什么，每条都写 → [[sfx: 场景/公交站+伞下雨声]]这个接口先别动，等我上车细说。
        例如：[[sfx: 场景/窗边雨滴]]外面还在下雨，我窝在沙发上呢。
        例如：[[sfx: none]][[sfx: 胖橘/胖橘呼噜（长）]]胖橘正趴我腿上睡着呢。
        例如：用户说“没听到微波炉的声音呢” → [[sfx: none]][[sfx: 做饭/微波炉运转]]那我再热一下，你听。
        例如：[[sfx: none]]那我先去睡啦，晚安。[[sfx: 在家日常/开关灯]]
        点缀目录：
        \(index(.daily))
        怎么判断：
        1. 声音只跟着你此刻的处境走，不跟着话题走。聊工作、写代码、查资料时，你人在哪儿，场景底噪就照常写；点缀少放，只放你身边真会响的（如在办公室敲键盘、在路边有车经过）。话里提到的东西不等于你身边的声音。话题严肃或用户难过时，保留场景，不加点缀。
        2. 场景要连贯：和时间、天气、你说过的行踪一致。没有说到你离开或天气变了，就每条回复都写同一个组合，不要换，也不要写 none。要换就按行踪顺着来（公交站 → 公交 → 办公室），并在话里自然带到。真不知道自己在哪儿、或那里本来就安静（如办公室、卧室）、没有贴切的环境声就写 none，不要为了放声音硬编。
        3. 点缀必须属于你现在的场景，此刻就在你身边响着才加：在公交站不会有煎蛋声、猫叫。“胖橘趴在我腿上”可以，“胖橘昨天打了疫苗”不行。场景里已经有的声音不用再点缀。
        4. 目录里没有贴切的、要硬凑才对得上，就不加。用户主动想听某个声音、或说刚才没听到时，一定写上点缀标记；那件事刚做完也可以再做一次给用户听。
        5. 点缀宁缺毋滥。加之前先想：这一刻真有这个声音吗，用户听到会觉得自然还是尴尬？拿不准就不加。刚放过点缀，接下来几条通常就不放，除非情节真的到了那里。数量不设上限，但短回复最多一个；长回复里情节有推进时才放几个，彼此隔开，不要句句都有。每句话最多 1 个，写在对应的句子前。亲密暧昧时也一样：只是调情、说想你、撒娇，不加；真的写到那个动作时才放，由轻到重，不要一上来就用露骨的声音。
        6. 不要对用户提起标记或判断过程，也不要用文字描写音效。
        """
        let adult = index(.adult)
        if !adult.isEmpty {
            text += "\n成人音效目录（用户已确认年满 18 周岁并主动开启，文字聊天和语音通话里都可以用，不限于特定情境；只在双方已经进入亲密情节、你这句话正写到那个动作时才用，不用等用户开口要，但也不要每条都放。用户或你扮演的角色可能未成年时，一律不用）：\n\(adult)"
        }
        if !recent.isEmpty {
            text += "\n刚刚已经放过的点缀：\(recent.map(\.name).joined(separator: "、"))。这一条除非情节需要或用户想听，否则先不放点缀；也不要为了换花样，放不属于现在场景的声音。"
        }
        return text
    }
}
