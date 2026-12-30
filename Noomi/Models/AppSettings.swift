import Carbon.HIToolbox
import Foundation
import Observation

enum WidgetStyle: String, Codable, CaseIterable, Identifiable {
    case capsule, circle
    var id: String { rawValue }
    var title: String { self == .capsule ? "深色胶囊" : "白底圆形" }
}

enum LLMKind: String, Codable, CaseIterable, Identifiable {
    case claudeCode, codex, hermes, openAI
    var id: String { rawValue }
    /// The command on this Mac that answers, for the kinds that need no server.
    var localAgent: LocalAgent? {
        switch self {
        case .claudeCode: .claude
        case .codex: .codex
        case .hermes, .openAI: nil
        }
    }
    var title: String {
        switch self {
        case .claudeCode: "Claude Code（本机账号，无需 Key）"
        case .codex: "Codex（本机账号，无需 Key）"
        case .hermes: "Hermes API"
        case .openAI: "OpenAI 兼容接口"
        }
    }
}

enum TTSKind: String, Codable, CaseIterable, Identifiable {
    case system, openAI, voiceAPI
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "系统语音"
        case .openAI: "OpenAI 兼容 /v1/audio/speech"
        case .voiceAPI: "本地语音 API"
        }
    }
}

/// Where the wardrobe's outfits come from.
enum WardrobeSource: String, Codable, CaseIterable, Identifiable {
    case local, preset, daily
    var id: Self { self }
    var title: String {
        switch self {
        case .local: "本地上传"
        case .preset: "其他形象"
        case .daily: "每日形象（接口）"
        }
    }
}

enum ClipMode: String, Codable, CaseIterable, Identifiable {
    case smart, random
    var id: Self { self }
    var title: String { self == .smart ? "按场景（AI 匹配）" : "随机播放" }
}

/// Where the shortcut's card comes up.
enum CardPlacement: String, Codable, CaseIterable, Identifiable {
    case pointer, last, center
    var id: Self { self }
    var title: String {
        switch self {
        case .pointer: "跟随鼠标"
        case .last: "上次打开的位置"
        case .center: "屏幕正中"
        }
    }
}

struct Preferences: Codable {
    var name = "Noomi"
    var style = WidgetStyle.circle
    var scale = 1.0
    var glassTint = 0.65
    var showMoodBadge = true
    /// Noomi comes to find you from the top of the screen when you have not talked for a while.
    var proactive = true
    /// Minutes without any conversation before she shows up.
    var proactiveMinutes = 45.0
    var quietFrom = 23
    var quietTo = 8
    var proactiveOff: [String] = []
    var proactiveUseLLM = true
    /// The top-of-screen island also follows the conversation.
    var islandLive = true
    /// Added to the island's natural width and height, in points, to line it up with the camera housing.
    var islandExtraWidth = 0.0
    var islandExtraHeight = 8.0
    var idleActions = true
    /// Average seconds between two idle acts.
    var actionInterval = 45.0
    var alwaysOnTop = true
    var globalHotKey = true
    /// Carbon key code and modifier mask; ⌃Space unless changed.
    var hotKeyCode = 49
    var hotKeyModifiers = 4096
    var hotKeyLabel = "⌃Space"
    /// Optional so that older backups still import.
    var cardPlacement: CardPlacement?
    /// Sizes of the shortcut's card, remembered after dragging its edges.
    var richWidth = 300.0
    /// Follows `richWidth` until the open conversation has been resized once.
    var richExpandedWidth: Double?
    var richExpandedHeight = 500.0
    var bubbleSeconds = 12.0
    /// The wardrobe lists only hearted looks.
    var wardrobeFavoritesOnly = false
    /// The wardrobe lists only this group of looks; unset lists all.
    var wardrobeGroup: String?
    /// The same for the preset looks, which have groups of their own.
    var presetGroup: String?
    /// How many videos a row of a look's details shows, 3 to 6.
    var clipColumns = 3
    /// The size of a look's details once it has been dragged.
    var clipWindowWidth: Double?
    var clipWindowHeight: Double?
    /// The quick wardrobe's size once it has been dragged; until then it fits what it lists.
    var wardrobeWidth: Double?
    var wardrobeHeight: Double?
    /// Which kind of outfit the wardrobe lists; uploaded ones to begin with.
    var wardrobeSource = WardrobeSource.local
    /// Daily looks from the user's own server, off until asked for. Unset in settings saved before
    /// there was a switch; optional so that older backups still import.
    var dailyLooksEnabled: Bool?
    /// Shown over apps that are full screen too; off, only on the desktop and ordinary windows.
    var fullScreenVisible = true
    /// Switches the above; ⌃H unless changed.
    var fullScreenHotKey = true
    var fullScreenKeyCode = 4
    var fullScreenKeyModifiers = 4096
    var fullScreenKeyLabel = "⌃H"
    /// Hides her from the desktop altogether, and brings her back; ⌃⇧H unless changed.
    var hideHotKey = true
    var hideKeyCode = 4
    var hideKeyModifiers = 4608
    var hideKeyLabel = "⌃⇧H"
    /// Pomodoro clock, in minutes.
    var pomodoroFocus = 25.0
    var pomodoroShort = 5.0
    var pomodoroLong = 15.0
    /// A long break after this many focus rounds.
    var pomodoroEvery = 4.0
    /// The next phase starts by itself when one ends.
    var pomodoroAuto = true
    var pomodoroNotify = true
    var pomodoroVoice = true
    var pomodoroSound = true
    /// A countdown on the island while the clock runs.
    var pomodoroIsland = true
    /// Opens the quick wardrobe card; ⌃B unless changed.
    var wardrobeHotKey = true
    /// Keys for pages in the background: show or put away, and the ones to the left and right.
    var panelHotKey = true
    /// A video whose page is put away goes on in a small window.
    var miniPlayer = true
    var foldKeyCode = 13
    var foldKeyModifiers = 4096
    var foldKeyLabel = "⌃W"
    var leftPanelKeyCode = 43
    var leftPanelKeyModifiers = 4096
    var leftPanelKeyLabel = "⌃,"
    var rightPanelKeyCode = 47
    var rightPanelKeyModifiers = 4096
    var rightPanelKeyLabel = "⌃."
    /// Opens the card with the whole conversation showing.
    var chatHotKey = true
    var chatKeyCode = 49
    var chatKeyModifiers = 4608
    var chatKeyLabel = "⌃⇧Space"
    var wardrobeKeyCode: Int = kVK_ANSI_B
    var wardrobeKeyModifiers: Int = controlKey
    var wardrobeKeyLabel = "⌃B"
    /// Opens the large preview of her actions. Optional so that older backups still import.
    var previewKey: KeyChoice?

    var llmKind = LLMKind.openAI
    var llmBaseURL = "http://127.0.0.1:8642"
    /// Where files that exist only on the server can be fetched; `{path}` stands for the file's path.
    var mediaBaseURL = ""
    /// How a look's videos are chosen: by situation (sorted by the model) or at random.
    var clipMode = ClipMode.smart
    var llmProvider = ""
    var llmModel = ""
    /// Kept apart from `llmModel`, which names a model on somebody else's server.
    var claudeModel = "haiku"
    /// Empty for whatever Codex picks by itself.
    var codexModel = ""
    var persona = "你是 Noomi，住在用户桌面右下角的小伙伴。性格活泼、俏皮，喜欢陪用户聊天打闹。回复要口语化、简短自然，像朋友说话，少用列表和 Markdown。"

    /// Addresses for /music, /youtube and /search in place of the built-in ones, by command word.
    var builtinURLs: [String: String] = [:]
    /// The model may use the app's commands, and is told what is playing.
    var aiActions = true
    /// She remembers things about the user across conversations. Optional so that older backups still import.
    var memoryEnabled: Bool?
    /// How much of a conversation is sent along. Optional so that older backups still import.
    var contextBudget: ContextBudget?

    var autoSpeak = true
    var ttsKind = TTSKind.system
    var systemVoice = ""
    var speechRate = 1.0
    /// How much louder than synthesised her voice is played; the system voice cannot be raised.
    var voiceBoost = 2.0
    /// Sounds the model picks to go with her voice, and how loud they are.
    /// Optional so that older backups still import.
    var callSounds: Bool?
    /// Before there were two of them; still the starting point for both.
    var soundVolume: Double?
    var bedVolume: Double?
    var accentVolume: Double?
    /// Adult sounds may be picked too. Off until the user has confirmed being 18 or older.
    var adultSounds: Bool?
    var openAITTSURL = "http://127.0.0.1:61610/v1"
    var openAITTSModel = "tts-1"
    var openAITTSVoice = "zh_female_wenroutaozi_uranus_bigtts"
    var voiceAPIURL = "http://127.0.0.1:8800"
    var voiceAPISpeaker = "zh_female_wenroutaozi_uranus_bigtts"

    var outfitID = Outfit.builtInID
    var looksURL = ""

    /// A shortcut that can be changed or switched off.
    struct KeyChoice: Codable, Equatable {
        var enabled = true
        var code: Int
        var modifiers: Int
        var label: String

        static let preview = KeyChoice(code: kVK_ANSI_V, modifiers: controlKey, label: "⌃V")
    }

    var previewShortcut: KeyChoice {
        get { previewKey ?? .preview }
        set { previewKey = newValue }
    }

    var cardPosition: CardPlacement {
        get { cardPlacement ?? .pointer }
        set { cardPlacement = newValue }
    }

    var usesMemory: Bool {
        get { memoryEnabled ?? true }
        set { memoryEnabled = newValue }
    }

    var contextSize: ContextBudget {
        get { contextBudget ?? .standard }
        set { contextBudget = newValue }
    }

    var usesCallSounds: Bool {
        get { callSounds ?? true }
        set { callSounds = newValue }
    }

    var usesAdultSounds: Bool {
        get { adultSounds ?? false }
        set { adultSounds = newValue }
    }

    /// Her surroundings, from 0 to 1, the recording's own level.
    var sceneVolume: Double {
        get { bedVolume ?? min(1, 0.45 * (soundVolume ?? 1)) }
        set { bedVolume = newValue }
    }

    /// Single sounds, on the same scale.
    var effectVolume: Double {
        get { accentVolume ?? min(1, 0.7 * (soundVolume ?? 1)) }
        set { accentVolume = newValue }
    }

    var usesDailyLooks: Bool { dailyLooksEnabled == true }

    /// Turning it off also takes her out of a daily look.
    mutating func setDailyLooks(_ enabled: Bool) {
        dailyLooksEnabled = enabled
        if enabled { wardrobeSource = .daily } else if wardrobeSource == .daily { wardrobeSource = .local }
        if !enabled, outfitID == Outfit.dailyID { outfitID = Outfit.builtInID }
    }

    /// Whoever had daily looks set up before the switch existed keeps them.
    mutating func adoptDailyLooks() {
        if dailyLooksEnabled == nil, outfitID == Outfit.dailyID || !looksURL.isEmpty { dailyLooksEnabled = true }
    }
}

@Observable
final class AppSettings {
    private static let key = "preferences"

    var prefs: Preferences {
        didSet {
            BuiltinSites.overrides = prefs.builtinURLs
            save()
        }
    }

    var llmAPIKey: String {
        didSet { KeychainStore.set(llmAPIKey, account: "llm") }
    }

    var ttsAPIKey: String {
        didSet { KeychainStore.set(ttsAPIKey, account: "tts") }
    }

    var looksAPIKey: String {
        didSet { KeychainStore.set(looksAPIKey, account: "daily-feed-token") }
    }

    /// The pages for the web panel. They live in the Keychain as a whole, because
    /// the addresses may carry access tokens.
    var webPanels: [WebPanelEntry] {
        didSet { scheduleWebPanelSave() }
    }

    private var webSaveTask: Task<Void, Never>?

    init() {
        let saved = Self.load()
        prefs = saved
        BuiltinSites.overrides = saved.builtinURLs
        webPanels = Self.loadWebPanels()
        llmAPIKey = KeychainStore.get(account: "llm")
        ttsAPIKey = KeychainStore.get(account: "tts")
        looksAPIKey = KeychainStore.get(account: "daily-feed-token")
        importLooksKey()
        importWebPanelSeed()
    }

    private static func loadWebPanels() -> [WebPanelEntry] {
        let json = KeychainStore.get(account: "webpanels")
        return (try? JSONDecoder().decode([WebPanelEntry].self, from: Data(json.utf8))) ?? []
    }

    /// Writes shortly after the last change, so dragging a slider does not hammer the Keychain.
    private func scheduleWebPanelSave() {
        webSaveTask?.cancel()
        webSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            saveWebPanels()
        }
    }

    func saveWebPanels() {
        webSaveTask?.cancel()
        let json = (try? JSONEncoder().encode(webPanels)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        KeychainStore.set(webPanels.isEmpty ? "" : json, account: "webpanels")
    }

    /// `defaults write <bundle id> webPanelsSeed '<json array>'` adds pages once, without typing them in;
    /// they move to the Keychain and are erased from the preferences.
    private func importWebPanelSeed() {
        guard let seed = UserDefaults.standard.string(forKey: "webPanelsSeed") else { return }
        UserDefaults.standard.removeObject(forKey: "webPanelsSeed")
        guard let added = try? JSONDecoder().decode([WebPanelEntry].self, from: Data(seed.utf8)) else { return }
        for entry in added where !webPanels.contains(where: { $0.url == entry.url }) { webPanels.append(entry) }
        saveWebPanels()
    }

    /// `defaults write <bundle id> looksAPIKeySeed <key>` hands the key over once;
    /// it moves to the Keychain and is erased from the preferences.
    private func importLooksKey() {
        guard let seed = UserDefaults.standard.string(forKey: "looksAPIKeySeed") else { return }
        UserDefaults.standard.removeObject(forKey: "looksAPIKeySeed")
        looksAPIKey = seed
        KeychainStore.set(seed, account: "daily-feed-token")
        prefs.dailyLooksEnabled = true
        prefs.outfitID = Outfit.dailyID
        save()
    }

    /// Saved values are layered over the defaults so that adding a field
    /// in a later version does not wipe the user's settings.
    private static func load() -> Preferences {
        let defaults = Preferences()
        guard let saved = UserDefaults.standard.data(forKey: key),
              let base = try? JSONEncoder().encode(defaults),
              var merged = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any],
              let stored = (try? JSONSerialization.jsonObject(with: saved)) as? [String: Any]
        else { return defaults }
        merged.merge(stored) { _, new in new }
        guard let data = try? JSONSerialization.data(withJSONObject: merged),
              var prefs = try? JSONDecoder().decode(Preferences.self, from: data)
        else { return defaults }
        prefs.adoptDailyLooks()
        return prefs
    }

    private func save() {
        if let data = try? JSONEncoder().encode(prefs) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    func setScale(_ value: Double) {
        prefs.scale = min(2.4, max(0.6, (value * 10).rounded() / 10))
    }
}
