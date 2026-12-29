import AppKit
import Foundation
import Observation

/// The situations a clip can be played in. The five originals come with older looks; newer looks
/// bring clips with all sorts of names, which are sorted into these.
enum LookSlot: String, CaseIterable, Codable {
    case idle, working, waking, thinking, celebrate, flirt, show
    /// Situations that used to share the standby clip; they play it until clips are made for them.
    case listening, speaking, poked, confused, sleepy, bored, daydream, resting

    /// The ones every look should have a clip for.
    static let core: [LookSlot] = [.idle, .working, .waking, .thinking, .celebrate, .flirt, .show]
    /// Optional: without a clip of their own they borrow the nearest one.
    static let extra: [LookSlot] = allCases.filter { !core.contains($0) }

    /// Which situations a clip is for, judging by its file name alone.
    static func guess(_ fileName: String) -> [LookSlot] {
        let name = fileName.lowercased()
        let table: [(LookSlot, [String])] = [
            (.celebrate, ["milestone", "level", "happy", "cheer", "jump", "laugh", "celebrat", "victory", "clap"]),
            (.thinking, ["making", "think", "ponder", "chin", "wonder"]),
            (.working, ["working", "typing", "laptop", "coding", "busy"]),
            (.waking, ["waking", "wake", "stretch", "yawn", "sleep"]),
            (.flirt, ["kiss", "heart", "wink", "pout", "blush", "cute", "shy", "love", "tease"]),
            (.show, ["spin", "twirl", "turn", "pose", "hips", "beckon", "wave", "hair", "flip", "dance", "walk", "show"]),
            (.listening, ["listen", "nod", "attentive"]),
            (.speaking, ["talk", "speak", "chat"]),
            (.poked, ["poke", "startle", "surprise"]),
            (.confused, ["confus", "dizzy", "oops", "sorry", "puzzle"]),
            (.sleepy, ["doze", "nap", "drows", "sleepy"]),
            (.bored, ["bored", "sigh", "yawn"]),
            (.daydream, ["daydream", "stare", "blank", "zoning"]),
            (.resting, ["coffee", "relax", "rest", "tea"]),
        ]
        let found = table.filter { $0.1.contains { name.contains($0) } }.map(\.0)
        return found.isEmpty ? [.idle] : limited(found)
    }

    /// A clip that fits every situation is on screen all the time, so it gets two at most.
    /// Of more, the specific ones win over plain waiting about.
    static func limited(_ slots: [LookSlot]) -> [LookSlot] {
        var unique: [LookSlot] = []
        for slot in slots where !unique.contains(slot) { unique.append(slot) }
        guard unique.count > 2 else { return unique }
        return Array((unique.filter { $0 != .idle } + unique.filter { $0 == .idle }).prefix(2))
    }

    /// Makes sure every situation is played by at least one clip, so no interaction goes without
    /// its expression. Missing ones go to the clip with the most room, or take over a situation
    /// that another clip covers as well. A clip keeps two at most, so with fewer than four clips
    /// some situations stay uncovered.
    static func covering(_ assignment: [[LookSlot]]) -> [[LookSlot]] {
        var result = assignment.map(limited)
        guard !result.isEmpty else { return result }
        func count(_ slot: LookSlot) -> Int { result.filter { $0.contains(slot) }.count }
        for slot in core where count(slot) == 0 {
            if let index = result.indices.filter({ result[$0].count < 2 }).min(by: { result[$0].count < result[$1].count }) {
                result[index].append(slot)
                continue
            }
            // Every clip is full: take the place of a situation that is covered twice over.
            let spare = result.indices.compactMap { index -> (Int, LookSlot, Int)? in
                guard let doubled = result[index].filter({ count($0) > 1 }).max(by: { count($0) < count($1) })
                else { return nil }
                return (index, doubled, count(doubled))
            }
            if let (index, doubled, _) = spare.max(by: { $0.2 < $1.2 }),
               let position = result[index].firstIndex(of: doubled) {
                result[index][position] = slot
            }
        }
        return result
    }

    init(mood: Mood) {
        self = switch mood {
        case .thinking: .thinking
        case .working, .focusing: .working
        case .resting: .resting
        case .happy: .celebrate
        case .poked: .poked
        case .acting(let slot): slot
        case .calm: .idle
        case .daydream: .daydream
        case .bored: .bored
        case .sleepy: .sleepy
        case .listening: .listening
        case .speaking: .speaking
        case .confused: .confused
        }
    }

    /// What to play when no clip was made for this situation, most fitting first.
    var fallbacks: [LookSlot] {
        switch self {
        case .flirt: [.celebrate, .show, .idle]
        case .show: [.waking, .celebrate, .idle]
        case .idle: []
        case .poked: [.flirt, .celebrate, .show, .idle]
        default: [.idle]
        }
    }

    /// For the question put to the model.
    var hint: String {
        switch self {
        case .idle: "待机、发呆、普通地说话（最常用）"
        case .thinking: "思考、琢磨、回答问题前"
        case .working: "工作、敲键盘、忙活、调用工具"
        case .celebrate: "开心、庆祝、被夸奖、任务完成"
        case .waking: "早安、伸懒腰、打哈欠、刚睡醒"
        case .flirt: "撒娇、飞吻、比心、眨眼、被戳了、害羞卖萌"
        case .show: "展示穿搭、转圈、摆姿势、招手叫人、打招呼"
        case .listening: "认真听用户说话、前倾、点头"
        case .speaking: "正在说话、嘴型开合、配合手势"
        case .poked: "被用户戳了一下、吓一跳、害羞躲开"
        case .confused: "出错了、疑惑、晕乎乎、抱歉"
        case .sleepy: "打瞌睡、犯困、趴下、闭眼"
        case .bored: "无聊、托腮发呆、东张西望、叹气"
        case .daydream: "放空、出神、慢慢眨眼"
        case .resting: "休息、喝咖啡、放松"
        }
    }
}

extension LookSlot {
    /// The clips are framed differently; keep the face large inside a small circle.
    var framing: AvatarView.Framing {
        switch self {
        case .idle, .flirt, .show, .listening, .speaking, .poked, .confused, .sleepy, .bored, .daydream, .resting:
            .init(zoom: 1.25, focus: CGPoint(x: 0.5, y: 0.1))
        case .working: .init(zoom: 1.2, focus: CGPoint(x: 0.3, y: 0.1))
        case .waking: .init(zoom: 1.12, focus: CGPoint(x: 0.5, y: 0.2))
        case .thinking: .init(zoom: 1.65, focus: CGPoint(x: 0.5, y: 0.06))
        case .celebrate: .init(zoom: 1.15, focus: CGPoint(x: 0.5, y: 0.2))
        }
    }

    var title: String {
        switch self {
        case .idle: "待机"
        case .thinking: "思考中"
        case .working: "工作"
        case .celebrate: "开心"
        case .waking: "伸懒腰"
        case .flirt: "撒娇"
        case .show: "展示"
        case .listening: "听你说"
        case .speaking: "说话"
        case .poked: "被戳"
        case .confused: "出错"
        case .sleepy: "瞌睡"
        case .bored: "无聊"
        case .daydream: "发呆"
        case .resting: "休息"
        }
    }
}

/// How much of a clip the avatar shows.
enum ClipCrop: String, Codable, CaseIterable {
    case upper, whole

    var title: String { self == .upper ? "上半部" : "全部" }
}

/// One video of a look.
struct LookVideo: Codable, Identifiable, Equatable {
    /// Message id of the video in the album.
    var id: Int
    /// File name without extension.
    var name: String
    var path: String
    /// `LookSlot` raw values it is played for.
    var scenes: [String]

    var slots: [LookSlot] { scenes.compactMap(LookSlot.init(rawValue:)) }

    /// Set by an earlier version: shows the whole picture. Replaced by `zoom` and `focusY`.
    var crop: ClipCrop?
    /// Chosen by the user for the whole look. Unset, each situation has its own framing.
    var zoom: Double?
    /// Which part of the picture stays in view, from top (0) to bottom (1).
    /// Negative values move the picture below the top edge by a fraction of the frame height.
    var focusY: Double?

    static let defaultZoom = 1.25
    static let defaultFocusY = 0.1

    var isAdjusted: Bool { zoom != nil || focusY != nil }

    func framing(for slot: LookSlot) -> AvatarView.Framing {
        if isAdjusted {
            return .init(zoom: CGFloat(zoom ?? Self.defaultZoom),
                         focus: CGPoint(x: 0.5, y: focusY ?? Self.defaultFocusY))
        }
        return crop == .whole ? .init(whole: true) : slot.framing
    }

    var label: String {
        if name.hasPrefix("avatar") { return slots.first?.title ?? name }
        return name.replacingOccurrences(of: "noomi-", with: "").replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
    }
}

/// A video and where to play it from: nothing is kept on disk, the clips are streamed.
struct LookClip: Identifiable {
    var video: LookVideo
    var url: URL
    var id: Int { video.id }
}

/// One `#Noomi穿着` post: a captioned photo and the videos in the same album.
struct Look: Codable, Identifiable, Equatable {
    /// Message id of the captioned post.
    var id: Int
    var date: Date
    var text: String
    var thumbPath: String?
    var photoPath: String?
    /// Every video in the album. Looks saved before these were kept carry none and are fetched again.
    var clips: [LookVideo]?
    /// The situations of the clips were worked out by the model, not just from their names.
    var tagged: Bool?

    var title: String {
        if let day = text.firstMatch(of: /#(\d{1,2}月\d{1,2}日)/) { return String(day.1) }
        return date.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN")))
    }

    /// The clothes as the caption puts them, until the model has given the look a name.
    var outfitName: String? {
        let line = summary.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        for part in line.split(whereSeparator: { "，,。；;·+（()）".contains($0) }) {
            var text = String(part)
            if let lead = text.firstMatch(of: /^.*(：|:|穿的是|我穿|Noomi )/) { text.removeSubrange(lead.range) }
            text = text.trimmingCharacters(in: .whitespaces)
            if text.count <= 16, !text.contains("视频"),
               text.firstMatch(of: /衣|裙|衫|装|裤|比基尼|背心|毛衣|外套/) != nil { return text }
        }
        return nil
    }

    /// Preset captions say who it is on a "角色：" line, e.g. "半写实绘画风的橙色小狐狸，白色胸口":
    /// the name is what follows the art style, up to the first detail.
    var roleName: String? {
        guard let line = text.firstMatch(of: /角色[：:]([^\n]+)/),
              let first = line.1.replacing(/^.*?画风[的、，,]?/, with: "")
                  .split(whereSeparator: { "，,。".contains($0) }).first else { return nil }
        return String(first).trimmingCharacters(in: .whitespaces)
    }

    var summary: String {
        text.replacing(/#\S+/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The built-in server of looks that everyone gets. The key ships with the app, so anyone can read
/// it: it must stay limited to reading this one topic.
private enum PresetGateway {
    static let address = "https://tg-api.benson.in.net/api/v1/accounts/2/channels/5854111202/messages?topic_id=643&limit=20"
    static let apiKey = "tgk_E5PBigelAVJrnmHpe5K-0E7RBMBhiAETzNVuccAZmyw"
}

/// Loads looks from a Telegram gateway and keeps the chosen one on disk. One store is for the user's
/// own daily looks, one for the presets; they share the protocol and nothing else.
/// Nothing is fetched on a schedule: `refresh()` pulls the lot. A new daily look takes over from a
/// hand-picked one; a preset is only changed by the user.
@Observable
final class LookStore {
    enum Kind { case daily, preset }

    let kind: Kind
    /// Marks the captions that start a look.
    var tag: String { kind == .daily ? "#Noomi穿着" : "#形象穿着" }
    /// What the outfit preference holds while one of these looks is worn.
    var outfitID: String { kind == .daily ? Outfit.dailyID : Outfit.presetID }
    private var isEnabled: Bool { kind == .preset || settings.prefs.usesDailyLooks }
    private static let pageSize = 60
    /// Albums hold at most ten messages with neighbouring ids.
    private static let albumSpan = 11

    private(set) var looks: [Look] = []
    private(set) var activeID: Int?
    private(set) var isLoading = false
    private(set) var error: String?
    private(set) var lastRefresh: Date?
    /// `offset_id` of the next, older page; 0 when there is none.
    private(set) var nextOffset = 0

    private let settings: AppSettings
    private let folder: URL
    private var indexURL: URL { folder.appendingPathComponent("index.json") }
    private var activation = 0
    /// Which of a situation's clips plays next time; moves on every time that situation ends.
    private var rotation: [LookSlot: Int] = Dictionary(uniqueKeysWithValues: LookSlot.allCases.map { ($0, Int.random(in: 0..<100)) })
    private var randomID: Int?
    private(set) var downloadingID: Int?
    /// What the last refresh found, e.g. "共 5 套，新增 1 套".
    private(set) var note: String?
    /// How the loading is coming along, while it is.
    private(set) var status: String?
    /// Goes on by itself, whether or not the window that asked for it is still open.
    private var sync: Task<Void, Never>?
    /// Telegram turns away too many requests at once, so all of them take turns.
    private var nextTurn = Date.distantPast
    private var pausedUntil = Date.distantPast
    private var used: [Int: Date] = [:]
    /// Looks the user has hearted; they are kept across refreshes and restarts.
    private(set) var favorites: Set<Int> = []
    /// How many looks keep their videos on disk.
    static let keptLooks = 7
    /// The user's own categories for looks, apart from the favourites.
    private(set) var groups: [String]
    /// The group each look was put in; a look has at most one.
    private(set) var grouping: [Int: String] = [:]
    /// Short names the model made up from the captions.
    private(set) var names: [Int: String] = [:]

    private struct Saved: Codable {
        var looks: [Look]
        var activeID: Int?
        var lastRefresh: Date?
        var nextOffset: Int
        /// When each look's videos were last put on, so the longest-unused can be dropped.
        var used: [Int: Date]?
        var favorites: [Int]?
        var groups: [String]?
        var grouping: [Int: String]?
        var names: [Int: String]?
    }

    init(settings: AppSettings, kind: Kind = .daily) {
        self.settings = settings
        self.kind = kind
        folder = AppPaths.support.appendingPathComponent(kind == .daily ? "looks" : "presets", isDirectory: true)
        groups = kind == .daily ? ["居家服", "泳装", "办公室", "外套"] : []
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            looks = saved.looks.filter { $0.clips != nil }
            activeID = saved.activeID
            lastRefresh = saved.lastRefresh
            nextOffset = saved.nextOffset
            used = saved.used ?? [:]
            favorites = Set(saved.favorites ?? [])
            groups = saved.groups ?? groups
            grouping = saved.grouping ?? [:]
            names = saved.names ?? [:]
            if looks.count != saved.looks.count {
                // An older format: start over from the newest page.
                nextOffset = 0
                lastRefresh = nil
            }
        }
    }

    func isFavorite(_ look: Look) -> Bool { favorites.contains(look.id) }

    func toggleFavorite(_ look: Look) {
        if favorites.contains(look.id) { favorites.remove(look.id) } else { favorites.insert(look.id) }
        save()
    }

    /// The looks to list: all of them, or only the hearted ones, or only one group.
    func listed(favoritesOnly: Bool, group: String?) -> [Look] {
        looks.filter {
            (!favoritesOnly || favorites.contains($0.id)) && (group == nil || grouping[$0.id] == group)
        }
    }

    func name(_ look: Look) -> String {
        names[look.id] ?? (kind == .preset ? look.roleName : nil) ?? look.outfitName ?? look.title
    }

    /// The group the list is narrowed to.
    var selectedGroup: String? {
        get { kind == .daily ? settings.prefs.wardrobeGroup : settings.prefs.presetGroup }
        set {
            if kind == .daily { settings.prefs.wardrobeGroup = newValue } else { settings.prefs.presetGroup = newValue }
        }
    }

    func setNames(_ new: [Int: String]) {
        names.merge(new) { _, name in name }
        save()
    }

    func setGroup(_ group: String?, of look: Look) {
        grouping[look.id] = group
        save()
    }

    /// False when the name is empty or taken.
    @discardableResult
    func addGroup(_ name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !groups.contains(name) else { return false }
        groups.append(name)
        save()
        return true
    }

    @discardableResult
    func renameGroup(_ old: String, to new: String) -> Bool {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, !groups.contains(new), let index = groups.firstIndex(of: old) else { return false }
        groups[index] = new
        grouping = grouping.mapValues { $0 == old ? new : $0 }
        if selectedGroup == old { selectedGroup = new }
        save()
        return true
    }

    /// The looks in it stay, without a group.
    func removeGroup(_ name: String) {
        groups.removeAll { $0 == name }
        grouping = grouping.filter { $0.value != name }
        if selectedGroup == name { selectedGroup = nil }
        save()
    }

    var favoriteCount: Int { looks.filter { favorites.contains($0.id) }.count }

    private var apiKey: String {
        kind == .preset ? PresetGateway.apiKey : settings.looksAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var isConfigured: Bool { !apiKey.isEmpty && endpoint != nil }
    var active: Look? { looks.first { $0.id == activeID } }
    /// Daily looks are set up and there is something to show.
    var isReady: Bool { isConfigured && !looks.isEmpty }

    /// The active look's clips: the copy on disk, or the web address while that is still missing.
    private var ready: [LookClip] {
        guard let look = active else { return [] }
        return clips(look)
    }

    var hasClips: Bool { !ready.isEmpty }

    /// What a request for `url` has to carry; the key only ever goes to the configured server.
    func headers(for url: URL) -> [String: String] {
        let defaultPort = url.scheme?.lowercased() == "https" ? 443 : 80
        guard let endpoint, !apiKey.isEmpty,
              url.scheme?.lowercased() == endpoint.scheme?.lowercased(),
              url.host()?.lowercased() == endpoint.host()?.lowercased(),
              (url.port ?? defaultPort) == (endpoint.port ?? defaultPort) else { return [:] }
        return ["X-API-Key": apiKey]
    }

    private func remoteURL(_ path: String) -> URL? {
        URL(string: path, relativeTo: endpoint)?.absoluteURL
    }

    /// A clip for a situation: one made for it, else for the nearest one, else any.
    func clip(for slot: LookSlot) -> (url: URL, framing: AvatarView.Framing)? {
        let all = ready
        guard !all.isEmpty else { return nil }
        for candidate in [slot] + slot.fallbacks {
            let fits = all.filter { $0.video.slots.contains(candidate) }
            if !fits.isEmpty {
                let pick = fits[(rotation[candidate] ?? 0) % fits.count]
                return (pick.url, pick.video.framing(for: candidate))
            }
        }
        let pick = all[(rotation[.idle] ?? 0) % all.count]
        return (pick.url, pick.video.framing(for: pick.video.slots.first ?? .idle))
    }

    /// A situation is over: next time it comes up, show another clip.
    func advance(_ slot: LookSlot) {
        rotation[slot, default: 0] += 1
    }

    /// Any clip at all, whatever is going on.
    func randomClip() -> (url: URL, framing: AvatarView.Framing)? {
        let all = ready
        guard let pick = all.first(where: { $0.video.id == randomID }) ?? all.first else { return nil }
        return (pick.url, pick.video.framing(for: pick.video.slots.first ?? .idle))
    }

    func rotateRandom() {
        let all = ready
        randomID = all.filter { $0.video.id != randomID }.randomElement()?.video.id ?? all.first?.video.id
    }

    /// Records which situations each clip is for, as worked out by the model.
    func setScenes(_ lookID: Int, _ scenes: [Int: [LookSlot]]) {
        guard let index = looks.firstIndex(where: { $0.id == lookID }) else { return }
        looks[index].clips = looks[index].clips?.map { clip in
            var clip = clip
            if let slots = scenes[clip.id], !slots.isEmpty { clip.scenes = LookSlot.limited(slots).map(\.rawValue) }
            return clip
        }
        looks[index].tagged = true
        save()
    }

    /// The situations the user picked for one clip. None at all means it is never played.
    func setSlots(_ lookID: Int, clip clipID: Int, _ slots: [LookSlot]) {
        guard let index = looks.firstIndex(where: { $0.id == lookID }) else { return }
        looks[index].clips = looks[index].clips?.map { clip in
            var clip = clip
            if clip.id == clipID { clip.scenes = slots.map(\.rawValue) }
            return clip
        }
        // What was set by hand is not to be overwritten by the model on its own.
        looks[index].tagged = true
        save()
    }

    /// Sets how large the clips of a look are and which part of them is in view, all alike.
    /// `nil` for both goes back to the framing each situation has by itself.
    func setFraming(_ lookID: Int, zoom: Double?, focusY: Double?) {
        guard let index = looks.firstIndex(where: { $0.id == lookID }) else { return }
        looks[index].clips = looks[index].clips?.map { clip in
            var clip = clip
            clip.crop = nil
            clip.zoom = zoom
            clip.focusY = focusY
            return clip
        }
        save()
    }

    // MARK: Loading

    /// Reads the whole topic in the background, page by page. The look being worn stays on.
    func refresh() async { await load(from: nil) }

    /// Goes on where loading broke off.
    func loadMore() async {
        guard nextOffset > 0 else { return }
        await load(from: nextOffset)
    }

    private func load(from cursor: Int?) async {
        guard isEnabled, sync == nil else { return }
        isLoading = true
        let task = Task {
            await readTopic(from: cursor)
            status = nil
            isLoading = false
            sync = nil
        }
        sync = task
        await task.value
        if cursor == nil, error == nil {
            if kind == .preset, activeID == nil, let newest = looks.first {
                await activate(newest)
            } else if let active, missingCount(active) > 0, downloadingID == nil {
                // Clips can be missing after a failed download.
                await activate(active)
            }
        }
    }

    /// Every message is read once, newest first, rather than each album by itself: a few requests for
    /// the lot. An album's videos come after its caption, so they are in by the time that turns up.
    private func readTopic(from cursor: Int?) async {
        let known = Set(looks.map(\.id))
        var messages: [Int: Message] = [:]
        var found: Set<Int> = []
        var withoutVideo = 0
        // The videos of the next caption may be on the page before.
        var offset = cursor.map { $0 + Self.albumSpan }
        error = nil
        status = "后台同步中…"
        do {
            while true {
                var query = ["limit": String(Self.pageSize)]
                if let offset { query["offset_id"] = String(offset) }
                let page = try await list(query).messages
                // Only an empty page is the end: the server also says so when one merely comes up short.
                guard let last = page.map(\.id).min(), last < offset ?? .max else { break }
                for message in page { messages[message.id] = message }
                for caption in page where caption.id < cursor ?? .max && caption.text?.contains(tag) == true {
                    found.insert(caption.id)
                    if let look = look(caption, in: messages) {
                        put(look)
                    } else if !known.contains(caption.id) {
                        withoutVideo += 1
                    }
                }
                offset = last
                // Already read again above a resumed position; never move that back up.
                nextOffset = min(last, cursor ?? .max)
                save()
                status = "后台同步中，已加载 \(looks.count) 套…"
            }
            nextOffset = 0
            if cursor == nil {
                // Whatever was not met on the way only goes once its post is seen to be gone.
                for id in known.subtracting(found) where try await isGone(id) { remove(id) }
            }
            let added = looks.count { !known.contains($0.id) }
            note = "已全部加载，共 \(looks.count) 套，新增 \(added) 套"
                + (withoutVideo > 0 ? "；\(withoutVideo) 条带标签的消息没有视频，已跳过" : "")
            lastRefresh = Date()
            if looks.isEmpty { error = "这个话题里还没有带 \(tag) 的内容" }
        } catch {
            // What has been read stays, and the rest is loaded from `nextOffset`.
            self.error = describe(error)
        }
        save()
    }

    /// Adds a look, or takes over what has changed about it.
    private func put(_ look: Look) {
        if let index = looks.firstIndex(where: { $0.id == look.id }) {
            let old = looks[index]
            if (old.photoPath ?? old.thumbPath) != (look.photoPath ?? look.thumbPath) { forgetPicture(look.id) }
            if old != look { looks[index] = look }
        } else {
            looks.insert(look, at: looks.firstIndex { $0.date < look.date } ?? looks.endIndex)
        }
    }

    private func remove(_ id: Int) {
        looks.removeAll { $0.id == id }
        forgetPicture(id)
        favorites.remove(id)
        used[id] = nil
        grouping[id] = nil
        names[id] = nil
        if activeID == id { activeID = nil }
    }

    private func forgetPicture(_ id: Int) {
        pictures[id] = nil
        try? FileManager.default.removeItem(at: pictureFile(id))
    }

    func pick(_ look: Look) async {
        await activate(look)
    }

    /// Switches to a look once its videos are on disk, so the character never goes blank; until
    /// then the current look keeps playing. The oldest looks' videos are deleted beyond seven.
    private func activate(_ look: Look) async {
        activation += 1
        let mine = activation
        downloadingID = look.id
        defer { if mine == activation { downloadingID = nil } }
        let target = folder.appendingPathComponent(String(look.id), isDirectory: true)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        // One bad download must not keep the others from being used.
        var lastError: Error?
        for clip in look.clips ?? [] {
            do {
                try await download(clip.path, to: videoFile(look.id, clip))
            } catch {
                lastError = error
            }
        }
        guard mine == activation, looks.contains(where: { $0.id == look.id }) else { return }
        if let lastError, missingCount(look) == look.clips?.count {
            self.error = describe(lastError)
            return
        }
        activeID = look.id
        used[look.id] = Date()
        error = nil
        prune()
        save()
    }

    /// A look's videos on disk are kept for the seven most recently worn looks.
    private func prune() {
        let manager = FileManager.default
        guard let names = try? manager.contentsOfDirectory(atPath: folder.path) else { return }
        let ids = names.compactMap { Int($0) }
        let keep = Set(ids.sorted {
            let a = used[$0] ?? .distantPast, b = used[$1] ?? .distantPast
            return a == b ? $0 > $1 : a > b
        }.prefix(Self.keptLooks))
        for id in ids where !keep.contains(id) {
            try? manager.removeItem(at: folder.appendingPathComponent(String(id), isDirectory: true))
            used[id] = nil
        }
    }

    /// Clips that should be on disk but are not.
    private func missingCount(_ look: Look) -> Int {
        (look.clips ?? []).filter { !FileManager.default.fileExists(atPath: videoFile(look.id, $0).path) }.count
    }

    private func videoFile(_ id: Int, _ clip: LookVideo) -> URL {
        folder.appendingPathComponent("\(id)/v\(clip.id).mp4")
    }

    private func download(_ path: String, to file: URL) async throws {
        if FileManager.default.fileExists(atPath: file.path) { return }
        guard let url = remoteURL(path) else { throw ServiceError(message: "素材地址无效") }
        let (temporary, response) = try await paced(every: 0.3) { try await URLSession.shared.download(for: request(url)) }
        try ServiceError.check(response)
        if !FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.moveItem(at: temporary, to: file)
        }
    }

    /// All of a look's videos: from disk where they are, else straight from the server.
    func clips(_ look: Look) -> [LookClip] {
        // Read afresh: the model may have sorted them since.
        let current = looks.first { $0.id == look.id } ?? look
        return (current.clips ?? []).compactMap { clip in
            let file = videoFile(look.id, clip)
            if FileManager.default.fileExists(atPath: file.path) { return LookClip(video: clip, url: file) }
            return remoteURL(clip.path).map { LookClip(video: clip, url: $0) }
        }
    }

    private var pictures: [Int: Data] = [:]

    /// Where a look's photo is kept between launches.
    private func pictureFile(_ id: Int) -> URL {
        folder.appendingPathComponent("covers/\(id)")
    }

    @concurrent private nonisolated static func read(_ file: URL) async -> Data? {
        try? Data(contentsOf: file)
    }

    /// The look's photo: from memory, else from disk, else downloaded and kept in both.
    func picture(_ look: Look) async -> Data? {
        if let data = pictures[look.id] { return data }
        let file = pictureFile(look.id)
        if let data = await Self.read(file) {
            pictures[look.id] = data
            return data
        }
        guard let path = look.photoPath ?? look.thumbPath, let url = remoteURL(path) else { return nil }
        guard let (data, response) = try? await paced(every: 0.3, { try await URLSession.shared.data(for: request(url)) }),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        pictures[look.id] = data
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }

    /// Cut-out portraits, so a card scrolled back into view does not decode its photo again.
    private let portraits = NSCache<NSString, NSImage>()

    func cachedPortrait(_ look: Look) -> NSImage? {
        portraits.object(forKey: portraitKey(look))
    }

    func portrait(_ look: Look) async -> NSImage? {
        if let image = cachedPortrait(look) { return image }
        // Preset photos are drawn to be seen whole; daily ones are cut to head and shoulders.
        guard let data = await picture(look),
              let image = kind == .preset ? NSImage(data: data) : await Portrait.load(data) else { return nil }
        portraits.setObject(image, forKey: portraitKey(look))
        return image
    }

    private func portraitKey(_ look: Look) -> NSString {
        "\(look.id) \(look.photoPath ?? look.thumbPath ?? "")" as NSString
    }

    // MARK: Gateway

    private struct Message: Decodable {
        struct Media: Decodable {
            var type: String
            var file_name: String?
            var url: String
            var thumb_url: String?
        }
        var id: Int
        var date: TimeInterval
        var text: String?
        var grouped_id: String?
        var media: Media?
    }

    private struct Listing: Decodable {
        var messages: [Message]
    }

    private struct Envelope: Decodable {
        var data: Listing
    }

    private var endpoint: URL? {
        let address = kind == .preset ? PresetGateway.address : settings.prefs.looksURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host()?.isEmpty == false else { return nil }
        return url
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.allHTTPHeaderFields = headers(for: url)
        return request
    }

    private func list(_ extra: [String: String]) async throws -> Listing {
        guard let endpoint, var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false),
              parts.host != nil
        else { throw ServiceError(message: "形象接口地址无效") }
        var items = (parts.queryItems ?? []).filter { extra[$0.name] == nil }
        items += extra.map { URLQueryItem(name: $0.key, value: $0.value) }
        parts.queryItems = items
        // A bare "#" or "+" would be read as something else by the server.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw ServiceError(message: "形象接口地址无效") }
        let (data, response) = try await paced(every: 1) { try await URLSession.shared.data(for: request(url)) }
        try ServiceError.check(response, body: data)
        // Replies are wrapped as {code, message, data}; accept the bare form too.
        if let wrapped = try? JSONDecoder().decode(Envelope.self, from: data) { return wrapped.data }
        return try JSONDecoder().decode(Listing.self, from: data)
    }

    /// Whether the post itself is no longer there. Not when that cannot be told.
    private func isGone(_ id: Int) async throws -> Bool {
        let nearby = try await list(["limit": "20", "offset_id": String(id + Self.albumSpan)]).messages
        return !nearby.isEmpty && nearby.first { $0.id == id }?.text?.contains(tag) != true
    }

    /// Puts a caption together with the videos of its album; nil when there are none.
    private func look(_ caption: Message, in messages: [Int: Message]) -> Look? {
        let existing = looks.first { $0.id == caption.id }
        var videos: [LookVideo] = []
        for id in caption.id + 1..<caption.id + Self.albumSpan {
            guard let message = messages[id] else { continue }
            // The next caption ends this one's album.
            if message.text?.contains(tag) == true { break }
            guard let media = message.media, media.type == "video",
                  caption.grouped_id == nil || message.grouped_id == caption.grouped_id else { continue }
            let name = ((media.file_name ?? "clip-\(id)") as NSString).deletingPathExtension
            videos.append(LookVideo(id: id, name: name, path: media.url,
                                    scenes: LookSlot.guess(name).map(\.rawValue)))
        }
        guard !videos.isEmpty else { return nil }
        let old = Dictionary(uniqueKeysWithValues: (existing?.clips ?? []).map { ($0.id, $0) })
        let hasNewClips = videos.contains { old[$0.id] == nil }
        for index in videos.indices {
            if let previous = old[videos[index].id] {
                videos[index].scenes = previous.scenes
                videos[index].crop = previous.crop
                videos[index].zoom = previous.zoom
                videos[index].focusY = previous.focusY
            } else if let sibling = old.values.first {
                // A clip that came later is framed like the rest.
                videos[index].zoom = sibling.zoom
                videos[index].focusY = sibling.focusY
            }
        }
        return Look(id: caption.id, date: Date(timeIntervalSince1970: caption.date), text: caption.text ?? "",
                    thumbPath: caption.media?.thumb_url, photoPath: caption.media?.url,
                    clips: videos, tagged: hasNewClips ? nil : existing?.tagged)
    }

    /// Waits for its turn before asking, and asks again later when there were too many requests.
    private func paced<Body>(every gap: TimeInterval,
                             _ ask: () async throws -> (Body, URLResponse)) async throws -> (Body, URLResponse) {
        var refusals = 0
        while true {
            let turn = max(Date(), nextTurn, pausedUntil)
            nextTurn = turn.addingTimeInterval(gap)
            try await Task.sleep(for: .seconds(max(0, turn.timeIntervalSinceNow)))
            // Somebody else was turned away in the meantime.
            if pausedUntil > Date() { continue }
            let answer = try await ask()
            guard let http = answer.1 as? HTTPURLResponse, http.statusCode == 429, refusals < 8 else { return answer }
            let asked = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            let wait = min(300, max(1, asked ?? min(60, 5 * pow(2, Double(refusals)))))
            refusals += 1
            pausedUntil = max(pausedUntil, Date().addingTimeInterval(wait))
            nextTurn = pausedUntil
            if isLoading { status = "Telegram 限流，\(Int(wait.rounded(.up))) 秒后自动继续，已加载 \(looks.count) 套" }
        }
    }

    private func describe(_ error: Error) -> String {
        if error.localizedDescription.hasPrefix("HTTP 429") { return "Telegram 一直在限流，已加载的都保留着，过几分钟再点刷新。" }
        if error.localizedDescription.hasPrefix("HTTP 401") {
            return kind == .preset ? "其他形象暂时无法访问，请更新 Noomi 后再试。" : "形象接口的 API Key 不对，请检查。"
        }
        return "形象加载失败：\(error.localizedDescription)"
    }

    private func save() {
        let saved = Saved(looks: looks, activeID: activeID,
                          lastRefresh: lastRefresh, nextOffset: nextOffset, used: used,
                          favorites: favorites.sorted(), groups: groups, grouping: grouping, names: names)
        if let data = try? JSONEncoder().encode(saved) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}
