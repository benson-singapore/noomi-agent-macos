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

    /// What may go with a reply. The microphone is open in a call, so nothing with people in it.
    static let forCalls = sounds().filter { !$0.vocal }

    static func forCall(_ id: String) -> SoundEffect? {
        forCalls.first { $0.id == id }
    }

    /// Added to the character's setting when the reply is read aloud.
    /// - Parameter recent: sounds heard in the last few minutes; the history does not show them.
    static func instructions(recent: [SoundEffect]) -> String {
        let categories = forCalls.reduce(into: [String]()) { if !$0.contains($1.category) { $0.append($1.category) } }
        let lines = categories.map { category in
            "- \(category)：" + forCalls.filter { $0.category == category }
                .map { "\($0.id)（\($0.name)）" }.joined(separator: "、")
        }
        var text = """
        【音效】你的回复会被朗读出来，可以让用户听到你身边的声音。把标记写在对应那句话的前面，应用会先放出声音，再垫在你这句话下面，并把标记从文字和朗读里去掉：
        [[sfx: 音效id]]
        例如：[[sfx: faucet_sink]]唔……刚起来，在洗脸呢。
        可用的音效：
        \(lines.joined(separator: "\n"))
        规则：
        1. 尽量让回复带上音效。闲聊、问候、撒娇、关心用户时，自然地带一句你此刻正在做的事或身边的环境，并配上对应的音效；聊到某个事物或场景时，也可以当作身边正好有这个声音。
        2. 只有严肃或难过的话题、查资料、写代码这类场合，或实在没有合适的声音时，才不用。
        3. 一次回复通常 1 个，最多 \(limit) 个，只能用上面列出的 id，声音要和你说的话对得上。
        4. 回应用户仍是主要内容，带到身边的事一句就够；不要对用户提起这个标记，或用文字描写音效。
        """
        if !recent.isEmpty {
            text += "\n5. 刚刚已经放过：\(recent.map(\.name).joined(separator: "、"))。除非用户想再听，否则换一个别的。"
        }
        return text
    }
}
