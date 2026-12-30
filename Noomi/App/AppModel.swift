import OSLog
import AppKit
import Foundation
import UniformTypeIdentifiers
import Observation

/// Something the model did in the app on the user's behalf; touching it does it again.
struct BubbleAction: Equatable, Identifiable {
    let id = UUID()
    var label: String
    var commandID: String
    var args: String
}

struct Bubble: Equatable {
    var text = ""
    var actions: [BubbleAction] = []
    var toolLine: String?
    var isStreaming = false
    var isError = false
    var approval: ApprovalRequest?
    var media: [MediaItem] = []
}

/// One question and the reply to it, from being asked until the reply has been heard.
private struct Turn {
    let id = UUID()
    var sessionID: UUID?
    var questionID: UUID?
    var bubble: Bubble
    /// No more text is coming.
    var done = false
}

@Observable
final class AppModel {
    let settings = AppSettings()
    let chats = ChatStore()
    let memory = MemoryStore()
    let avatars = AvatarLibrary()
    let looks: LookStore
    let presets: LookStore
    let tts: TTSService
    let proactive = Proactive()
    let pomodoro = Pomodoro()
    let scheduler = Scheduler()
    let call = VoiceCall()
    /// The last time the user talked to her, poked her or opened the input.
    private(set) var lastInteraction = Date()

    /// Oldest first: the front one is on screen, the rest are waiting their turn.
    private var turns: [Turn] = []
    /// Turns not yet sent to the model. Requests go one at a time so each sees the previous answer.
    private var waiting: [UUID] = []
    private var generatingID: UUID?
    /// Reminders typed after /task that the model is still putting into shape, by turn.
    private var planning: [UUID: Task<Void, Never>] = [:]
    /// Conversations whose older part is being condensed, and how often in a row that has failed.
    @ObservationIgnored private var compressing: Set<UUID> = []
    @ObservationIgnored private var compressionFailures = 0
    @ObservationIgnored private var isTidyingMemory = false
    @ObservationIgnored private var tidyingFailures = 0
    var inputOpen = false {
        didSet {
            // Being called on after a long nap starts with a stretch.
            if inputOpen, idleSeconds >= 300 { show(.acting(.waking)) }
            // It always opens as a bare input; the conversation is one tap on her face away.
            if !inputOpen { chatExpanded = false }
            touch()
        }
    }
    var draft = ""
    /// Which row of the slash menu is lit.
    var slashSelection = 0
    /// Set by the app: open the chat history, the quick wardrobe, the settings.
    @ObservationIgnored var openHistory: (() -> Void)?
    @ObservationIgnored var openWardrobe: (() -> Void)?
    @ObservationIgnored var openSettings: (() -> Void)?
    @ObservationIgnored var openTasks: (() -> Void)?
    @ObservationIgnored var openMemory: (() -> Void)?
    /// Pictures waiting to go out with the next message.
    private(set) var attachments: [MediaItem] = []
    /// The conversation is showing above the input.
    var chatExpanded = false
    /// Which input is up: the slim bar from clicking her, or the card with her face from the shortcut.
    var inputStyle = InputStyle.simple
    /// The system refused the global shortcut, so something else owns it.
    var hotKeyConflict = false
    /// She is on a screen showing a full-screen app and has been asked to stay off those.
    var coveredByFullScreen = false
    /// The same for the screen with the camera housing, where the island is.
    var islandCovered = false
    /// Put away on purpose: nothing but her own shortcut or the menu brings her back, whatever else opens.
    var hiddenByUser = false
    /// The shortcut for hiding her was refused by the system.
    var hideKeyConflict = false
    /// The shortcut for showing over full-screen apps was refused by the system.
    var fullScreenKeyConflict = false
    /// The wardrobe shortcut was refused by the system.
    var wardrobeKeyConflict = false
    /// The same for the preview of her actions.
    var previewKeyConflict = false
    /// Web panel shortcuts the system refused.
    var webHotKeyConflicts: Set<UUID> = []
    /// Opens a web panel page; set by the widget so the settings can offer a preview.
    @ObservationIgnored var openWebPanel: ((UUID) -> Void)?
    /// Opens a page by its command, searching for the words given.
    @ObservationIgnored var openSite: ((UUID, String) -> Void)?
    /// What the open pages are playing; set by the widget.
    @ObservationIgnored var nowPlaying: (() async -> [NowPlaying])?
    /// Pages left running in the background, in the order they got there; her badge stands for them.
    var backgroundPages: [UUID] = []
    /// The system refused one of the two keys for background pages.
    var panelKeyConflict = false
    /// The shortcut for the conversation was refused by the system.
    var chatKeyConflict = false
    /// Shows the island for a few seconds while its size is being adjusted.
    private(set) var islandPreview = false
    private var previewTask: Task<Void, Never>?
    var isHoveringBubble = false
    /// The caption is still paging through a silent reply.
    var isCaptionRunning = false

    private var toolEmoji: String?
    private var lastSlot = LookSlot.idle
    private var slotSeconds = 0
    private var randomSeconds = 0
    private var tagging = false
    private var lastTagTry = Date.distantPast
    private var naming = false
    private var lastNamingFailure = Date.distantPast
    private var act: LookSlot?
    private var lastAct: LookSlot?
    private var actSecondsLeft = 0
    /// The first act comes soon after launch.
    private var nextAct = 12
    /// A finished reply earns a little celebration once it has been heard.
    private var cheerPending = false
    private var flash: Mood?
    private var idleSeconds = 0
    private var bubbleAge = 0.0
    private var worker: Task<Void, Never>?
    /// When each sound was last chosen, so the model can be told not to repeat it.
    private var soundsUsed: [String: Date] = [:]
    /// Where she last said she was. Outlives the sound of it, which fades when nobody talks.
    private var whereabouts: (scene: String, since: Date)?
    private var lingered = 0
    private let noReply = UUID()
    private var flashTask: Task<Void, Never>?
    private var ticker: Task<Void, Never>?

    init() {
        tts = TTSService(settings: settings)
        looks = LookStore(settings: settings)
        presets = LookStore(settings: settings, kind: .preset)
        proactive.attach(self)
        pomodoro.attach(self)
        scheduler.attach(self)
        call.attach(self)
        // The caption moves on the moment the next reply becomes audible.
        tts.onStart = { [weak self] tag in
            guard let self, let index = turns.firstIndex(where: { $0.id == tag }), index > 0 else { return }
            turns.removeFirst(index)
        }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    private var shown: Turn? {
        // An approval prompt jumps the line: the request is stuck until it is answered.
        turns.first { $0.bubble.approval != nil } ?? turns.first
    }

    var bubble: Bubble? { shown?.bubble }
    /// Changes whenever the bubble starts over, so the caption does too.
    var replyID: UUID { shown?.id ?? noReply }
    var isGenerating: Bool { generatingID != nil || !waiting.isEmpty || !planning.isEmpty }
    /// Replies lined up behind the one on screen.
    var queuedCount: Int { max(0, turns.count - 1) }

    /// The reply being written right now, for the history window.
    var streamingReply: (questionID: UUID?, text: String, media: [MediaItem])? {
        turns.first { $0.id == generatingID || planning[$0.id] != nil }.map { ($0.questionID, $0.bubble.text, $0.bubble.media) }
    }

    /// Pictures and clips she has sent and that have not been looked at yet; shown as an icon on her.
    private(set) var mediaBadge: [MediaItem] = []
    private var mediaBadgeAge = 0
    /// Opens the viewer window; set by the app.
    @ObservationIgnored var showMedia: (([MediaItem], Int) -> Void)?

    func openMedia(_ items: [MediaItem], at index: Int = 0) {
        guard !items.isEmpty else { return }
        mediaBadge = []
        showMedia?(items, index)
    }

    private var downloads: [String: URL] = [:]

    /// Finds the file behind an item: on this Mac, at its web address, or fetched from the server.
    func resolve(_ item: MediaItem) async -> MediaResolution {
        if item.isRemote { return URL(string: item.source).map { .ready($0) } ?? .unavailable("地址无效") }
        let path = NSString(string: item.source).expandingTildeInPath
        if FileManager.default.isReadableFile(atPath: path) { return .ready(URL(fileURLWithPath: path)) }
        if let done = downloads[item.source], FileManager.default.fileExists(atPath: done.path) { return .ready(done) }
        guard settings.prefs.llmKind == .hermes else { return .unavailable("找不到媒体文件：\(item.source)") }
        guard let url = MediaStore.remoteURL(forServerPath: item.source, template: settings.prefs.mediaBaseURL)
        else {
            return .unavailable("这个文件在服务器上（\(item.source)），Hermes 的聊天接口不会把文件传过来。请在服务器上运行 tools/noomi-media-server.py，再到 设置 → AI 模型 → “媒体文件地址”填入 http://服务器地址:8650/{path}。")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        // The same key as the chat, but only ever sent to the chat's host or the media address typed in.
        let trusted = [settings.prefs.llmBaseURL, settings.prefs.mediaBaseURL]
            .compactMap { URL(string: $0.replacingOccurrences(of: "{path}", with: ""))?.host }
        if !settings.llmAPIKey.isEmpty, let host = url.host, trusted.contains(host) {
            request.setValue("Bearer \(settings.llmAPIKey)", forHTTPHeaderField: "Authorization")
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .unavailable("服务器返回 HTTP \(http.statusCode)（\(url.absoluteString)）")
            }
            let file = MediaStore.directory.appendingPathComponent(
                "dl-\(abs(item.source.hashValue))-\(item.name)")
            try data.write(to: file)
            downloads[item.source] = file
            return .ready(file)
        } catch {
            return .unavailable("下载失败：\(error.localizedDescription)")
        }
    }

    private let fits = PictureFits()

    /// The store whose look she is wearing; nil while it is a local outfit.
    var wornLooks: LookStore? {
        switch settings.prefs.outfitID {
        case Outfit.dailyID: settings.prefs.usesDailyLooks ? looks : nil
        case Outfit.presetID: presets
        default: nil
        }
    }

    /// What the character looks like right now: a look's clip for the mood, or a local outfit.
    var avatarMedia: (url: URL?, framing: AvatarView.Framing, headers: [String: String], isVideo: Bool?) {
        let slot = LookSlot(mood: mood)
        if let store = wornLooks {
            let pick = settings.prefs.clipMode == .random ? store.randomClip() : store.clip(for: slot)
            if let pick { return (pick.url, fits[fitID(of: store)].applied(to: pick.framing), store.headers(for: pick.url), true) }
        }
        let outfit = avatars.outfit(settings.prefs.outfitID)
        return (avatars.media(for: outfit, slot: slot, speaking: mood == .speaking),
                fits[outfit.id].applied(to: outfit.framing), [:], nil)
    }

    /// Every action of what she wears, for the large preview.
    var previewClips: [PreviewClip] {
        var clips = wornLooks?.previewClips ?? []
        if clips.isEmpty { clips = avatars.previewClips(of: avatars.outfit(settings.prefs.outfitID)) }
        let fit = pictureFit
        for index in clips.indices { clips[index].framing = fit.applied(to: clips[index].framing) }
        return clips
    }

    /// How the picture of what she wears sits in its circle, on the desktop as in the preview.
    var pictureFit: PictureFit {
        get { fits[wornFitID] }
        set { fits[wornFitID] = newValue }
    }

    func adoptOldFit() { fits.adoptOldSetting(for: wornFitID) }

    private func fitID(of store: LookStore) -> String { "\(store.kind)-\(store.activeID ?? 0)" }

    /// A look without clips leaves the local outfit on.
    private var wornFitID: String {
        if let store = wornLooks, !store.readyURLs.isEmpty { return fitID(of: store) }
        return avatars.outfit(settings.prefs.outfitID).id
    }

    var mood: Mood {
        if let flash { return flash }
        if tts.isSpeaking { return .speaking }
        if isGenerating {
            if let toolEmoji { return .working(toolEmoji) }
            // With a voice on the way, keep "thinking" until it is actually heard.
            return streamingReply?.text.isEmpty == false && !tts.isBusy ? .speaking : .thinking
        }
        if inputOpen || call.phase == .listening { return .listening }
        if let phase = pomodoro.phase, !pomodoro.paused { return phase == .focus ? .focusing : .resting }
        if let act { return .acting(act) }
        return switch idleSeconds {
        case ..<25: .calm
        case ..<100: .daydream
        case ..<300: .bored
        default: .sleepy
        }
    }

    /// A call is spoken whether or not replies are normally read out.
    private var speaksReplies: Bool { settings.prefs.autoSpeak || call.isActive }

    private var client: LLMClient {
        LLMClient(prefs: settings.prefs, apiKey: settings.llmAPIKey)
    }

    // MARK: Conversation

    /// Never interrupts: the new reply lines up behind whatever is still being said.
    func send(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let pictures = attachments
        guard !text.isEmpty || !pictures.isEmpty else { return }
        attachments = []
        touch()
        // Clock commands are understood on the spot, with no model involved.
        if pictures.isEmpty, let answer = pomodoro.respond(to: text) {
            localExchange(question: text, answer: answer)
            return
        }
        // Nothing left to hear or read, so the old bubble can go at once.
        if turns.allSatisfy(\.done), !tts.isBusy, !isCaptionRunning {
            turns = []
            tts.clearError()
        }

        let sessionID = chats.currentID
        let question = ChatMessage(role: .user, text: text, media: pictures.isEmpty ? nil : pictures)
        chats.append(question, to: sessionID)
        let turn = Turn(sessionID: sessionID, questionID: question.id, bubble: Bubble(isStreaming: true))
        turns.append(turn)
        waiting.append(turn.id)
        if worker == nil {
            worker = Task { await requestReplies() }
        }
    }

    private func requestReplies() async {
        while !Task.isCancelled, !waiting.isEmpty {
            generatingID = waiting.removeFirst()
            await generate()
            if Task.isCancelled { return }
            generatingID = nil
            toolEmoji = nil
        }
        worker = nil
    }

    /// Whether the question is about studying, focus or how the days have gone.
    private static func asksAboutFocus(_ text: String) -> Bool {
        ["番茄", "专注", "学习", "效率", "计时", "最近", "这几天", "这周", "今天", "进度", "努力", "工作了", "复习"].contains { text.contains($0) }
    }

    /// Sounds heard in the last five minutes.
    private var recentSounds: Set<String> {
        Set(soundsUsed.filter { Date().timeIntervalSince($0.value) < 300 }.keys)
    }

    /// Still likely to be true: she has not been heard from anywhere else within the hour.
    private var lastScene: String? {
        whereabouts.flatMap { Date().timeIntervalSince($0.since) < 3600 ? $0.scene : nil }
    }

    private static let soundLog = Logger(subsystem: "com.benson.noomi.macos", category: "sound")

    /// Shows the model the one shelf it asked for. Nil when nothing there fits, or it takes too long.
    private func pickSound(_ wish: SoundLibrary.Wish, for sentence: String) async -> SoundEffect? {
        let began = Date()
        var found = wish.shelf.sounds.first { $0.name == wish.words }
        if found == nil {
            let question = SoundLibrary.question(wish, sentence: sentence, place: lastScene, recent: recentSounds)
            guard let reply = try? await ask(question, persona: "", sessionID: "noomi-tools", timeout: 8) else {
                Self.soundLog.notice("pick failed: \(wish.words, privacy: .public) after \(Date().timeIntervalSince(began))s")
                return nil
            }
            found = SoundLibrary.answer(reply, to: wish)
        }
        Self.soundLog.notice("picked \(found?.id ?? "nothing", privacy: .public) for \(wish.words, privacy: .public) in \(Date().timeIntervalSince(began))s")
        if let found { soundsUsed[found.id] = Date() }
        return found
    }

    private func generate() async {
        guard let id = generatingID, let turn = turns.first(where: { $0.id == id }),
              let sessionID = turn.sessionID,
              let session = chats.sessions.first(where: { $0.id == sessionID }),
              let asked = session.messages.firstIndex(where: { $0.id == turn.questionID })
        else { return }
        // Later questions already in the log are not part of this request.
        let messages = ContextCompressor.window(Array(session.messages[...asked]), of: session,
                                                budget: settings.prefs.contextSize)
        let autoSpeak = speaksReplies
        let shelves = autoSpeak && settings.prefs.usesCallSounds
            ? SoundLibrary.shelves(adult: settings.prefs.usesAdultSounds) : []
        let surroundings = shelves.isEmpty ? [] : SoundLibrary.surroundings(inCall: call.isActive)
        var lastSpoken = ""
        /// Picked while the voice is being made, so nothing waits for it.
        func pick(_ marker: String?) -> Task<SoundEffect?, Never>? {
            guard let wish = marker.flatMap({ SoundLibrary.wish($0, in: shelves) }) else { return nil }
            let sentence = lastSpoken
            return Task { await pickSound(wish, for: sentence) }
        }
        func speak(_ sentence: SpokenSentence) {
            if !sentence.text.isEmpty { lastSpoken = sentence.text }
            let scene = sentence.scene.flatMap { SoundLibrary.change($0, in: surroundings) }
            switch scene {
            case .enter(let place): whereabouts = (place.name, Date())
            case .leave: whereabouts = nil
            case nil: break
            }
            let sound = pick(sentence.sound), after = pick(sentence.after)
            if !sentence.text.isEmpty { tts.enqueue(sentence.text, tag: id, sound: sound, scene: scene) }
            if after != nil || sentence.text.isEmpty && scene != nil {
                tts.enqueue("", tag: id, sound: after, scene: sentence.text.isEmpty ? scene : nil)
            }
        }

        var answer = ""
        var splitter = SentenceSplitter()
        do {
            var persona = settings.prefs.persona
            let usesMemory = settings.prefs.usesMemory
            if usesMemory {
                let question = session.messages[asked].text
                persona += "\n\n" + MemorySkill.instructions(memory.recall(for: question))
                if let found = MemoryRecall.excerpts(for: question, in: chats.sessions, current: sessionID,
                                                     skipping: memory.forgotten) {
                    persona += "\n\n" + MemoryRecall.context(found)
                }
            }
            if let summary = session.summary { persona += "\n\n" + ContextCompressor.context(summary) }
            if let facts = pomodoro.contextForModel(), Self.asksAboutFocus(messages.last?.text ?? "") || pomodoro.isShowing {
                persona += "\n\n" + facts
            }
            if settings.prefs.aiActions {
                persona += "\n\n" + AIActions.instructions(clock: pomodoro, sites: settings.webPanels)
                persona += "\n\n" + ScheduleSkill.instructions()
                if let playing = await nowPlaying?(), let context = AIActions.context(playing) {
                    persona += "\n\n" + context
                }
            }
            if !shelves.isEmpty {
                let recent = SoundLibrary.all.filter { recentSounds.contains($0.id) }
                persona += "\n\n" + SoundLibrary.instructions(shelves, surroundings: surroundings, current: tts.scene,
                                                              last: lastScene, recent: recent)
            }
            for try await event in client.stream(messages: messages, persona: persona,
                                                 sessionID: session.remoteID) {
                if Task.isCancelled { return }
                switch event {
                case .text(let chunk):
                    answer += chunk
                    toolEmoji = nil
                    let parsed = MediaParser.parse(answer, final: false)
                    update(id) {
                        $0.bubble.toolLine = nil
                        $0.bubble.text = parsed.text
                        $0.bubble.media = parsed.items
                    }
                    if autoSpeak { splitter.feed(chunk).forEach(speak) }
                case .reasoning:
                    break
                case .tool(let label, let emoji):
                    toolEmoji = label == nil ? nil : emoji
                    update(id) { $0.bubble.toolLine = label.map { "\(emoji) \($0)" } }
                case .approval(let approval):
                    update(id) { $0.bubble.approval = approval }
                }
            }
            if Task.isCancelled { return }
            if answer.isEmpty { throw ServiceError(message: "模型没有返回内容") }
            if autoSpeak, let rest = splitter.flush() { speak(rest) }
            if !shelves.isEmpty {
                let markers = AIActions.sound.matches(in: answer, range: NSRange(answer.startIndex..., in: answer))
                    .compactMap { Range($0.range, in: answer).map { String(answer[$0]) } }
                Self.soundLog.notice("markers: \(markers.joined(separator: " "), privacy: .public)")
            }
            let parsed = MediaParser.parse(answer, final: true)
            let requests = AIActions.extract(answer)
            var (actions, notes) = settings.prefs.aiActions ? perform(requests) : ([], [])
            if usesMemory {
                let learned = remember(requests, from: session.messages[asked])
                actions += learned.buttons
                notes += learned.notes
            }
            // A reply that was only a marker still gets a word, so the bubble is not empty.
            let text = parsed.text.isEmpty && (!actions.isEmpty || parsed.items.isEmpty) ? "好～" : parsed.text
            chats.append(ChatMessage(role: .assistant, text: text, media: parsed.items.isEmpty ? nil : parsed.items,
                                     note: notes.isEmpty ? nil : "你已在应用里执行：" + notes.joined(separator: "、")),
                         to: sessionID, after: turn.questionID)
            complete(id, with: Bubble(text: text, actions: actions, media: parsed.items))
            if !parsed.items.isEmpty {
                mediaBadge = parsed.items
                mediaBadgeAge = 0
            }
            cheerPending = true
            compressIfNeeded(sessionID)
            tidyMemoryIfNeeded()
        } catch {
            if Task.isCancelled { return }
            if !answer.isEmpty {
                let parsed = MediaParser.parse(answer, final: true)
                chats.append(ChatMessage(role: .assistant, text: parsed.text,
                                         media: parsed.items.isEmpty ? nil : parsed.items),
                             to: sessionID, after: turn.questionID)
            }
            complete(id, with: Bubble(text: describe(error), isError: true))
            show(.confused)
        }
    }

    /// Updates what is remembered with the markers in a reply, and says so under it.
    private func remember(_ requests: [AIAction], from question: ChatMessage) -> (buttons: [BubbleAction], notes: [String]) {
        let changes = memory.apply(requests.filter { $0.command.lowercased() == AIActions.memoryCommand }.map(\.args),
                                   from: question)
        guard !changes.isEmpty else { return ([], []) }
        var labels: [String] = [], notes: [String] = []
        for change in changes {
            switch change {
            case .added(let entry), .updated(let entry):
                labels.append("🧠 已记住：\(entry.text.prefix(12))")
                notes.append("记住了「\(entry.text)」")
            case .deleted(let entry):
                labels.append("🧠 已忘掉：\(entry.text.prefix(12))")
                notes.append("忘掉了一条记忆")
            case .full:
                labels.append("⚠️ 没记住：记忆已满")
                notes.append("有一件事没有记住，因为记忆已满")
            }
        }
        let label = labels.count == 1 ? labels[0] : "🧠 更新了 \(labels.count) 条记忆"
        return ([BubbleAction(label: label, commandID: AIActions.memoryCommand, args: "")], notes)
    }

    private func compressionJob(for sessionID: UUID) -> ContextCompressor.Job? {
        guard let session = chats.sessions.first(where: { $0.id == sessionID }) else { return nil }
        return ContextCompressor.job(for: session, budget: settings.prefs.contextSize,
                                     open: Set(turns.filter { !$0.done }.compactMap(\.questionID)))
    }

    /// Condenses the older part of a long conversation in the background. Until that is done, or if it
    /// fails, questions go out with the summary there was before.
    private func compressIfNeeded(_ sessionID: UUID) {
        guard compressionFailures < 3, !compressing.contains(sessionID),
              compressionJob(for: sessionID) != nil else { return }
        compressing.insert(sessionID)
        Task {
            defer { compressing.remove(sessionID) }
            while let job = compressionJob(for: sessionID) {
                let extra = settings.prefs.usesMemory ? MemorySkill.catchUp(memory.entries) : nil
                do {
                    // A session of its own each time: Hermes keeps what it is sent, and would mix them up.
                    let reply = try await ask(ContextCompressor.request(job, extra: extra), persona: "",
                                              sessionID: "noomi-compress-" + UUID().uuidString.lowercased(), timeout: 120)
                    let summary = try ContextCompressor.parse(reply)
                    compressionFailures = 0
                    guard chats.setSummary(summary, through: job.through, of: sessionID) else { return }
                    if extra != nil, settings.prefs.usesMemory {
                        memory.catchUp(AIActions.extract(reply).filter { $0.command.lowercased() == AIActions.memoryCommand }
                            .map(\.args), from: job.messages)
                        tidyMemoryIfNeeded()
                    }
                } catch {
                    compressionFailures += 1
                    return
                }
            }
        }
    }

    /// Has the model merge what is remembered once it is nearly full. Should that fail, the store makes
    /// room by itself when it has to.
    private func tidyMemoryIfNeeded() {
        guard settings.prefs.usesMemory, !isTidyingMemory, tidyingFailures < 3 else { return }
        memory.dropExpired()
        guard memory.needsTidying else { return }
        isTidyingMemory = true
        let seen = memory.entries
        Task {
            defer { isTidyingMemory = false }
            do {
                let reply = try await ask(MemorySkill.tidying(seen), persona: "",
                                          sessionID: "noomi-memory-" + UUID().uuidString.lowercased(), timeout: 120)
                try memory.tidy(reply, seen: seen)
                tidyingFailures = 0
            } catch {
                tidyingFailures += 1
            }
        }
    }

    private func update(_ id: UUID, _ change: (inout Turn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[index])
    }

    private func complete(_ id: UUID, with bubble: Bubble) {
        update(id) {
            $0.bubble = bubble
            $0.done = true
        }
        bubbleAge = 0
    }

    private func describe(_ error: Error) -> String {
        switch (error as? URLError)?.code {
        case .cannotConnectToHost, .timedOut, .networkConnectionLost:
            return "连不上 \(settings.prefs.llmBaseURL)。请确认网关在运行、Tailscale/网络已连接。"
        case .appTransportSecurityRequiresSecureConnection:
            let target = (error as? URLError)?.failingURL?.absoluteString ?? settings.prefs.llmBaseURL
            return "系统拦截了这个明文 http 地址（\(target)），请改用 https，或确认地址没有被改动。"
        default:
            break
        }
        if error.localizedDescription.hasPrefix("HTTP 401") {
            return "API Key 不对或没填，请到设置 → AI 模型里检查。"
        }
        return "出错了：\(error.localizedDescription)"
    }

    /// Stops speech, the reply being written and everything queued behind it.
    func stop() {
        var keep = shown
        tts.stop()
        worker?.cancel()
        worker = nil
        planning.values.forEach { $0.cancel() }
        planning = [:]
        if let id = generatingID, let turn = turns.first(where: { $0.id == id }),
           let sessionID = turn.sessionID, !turn.bubble.text.isEmpty {
            chats.append(ChatMessage(role: .assistant, text: turn.bubble.text,
                                     media: turn.bubble.media.isEmpty ? nil : turn.bubble.media),
                         to: sessionID, after: turn.questionID)
        }
        generatingID = nil
        waiting = []
        toolEmoji = nil
        // What is on screen stays readable, if it got as far as saying anything.
        keep?.done = true
        keep?.bubble.isStreaming = false
        keep?.bubble.toolLine = nil
        keep?.bubble.approval = nil
        turns = keep.map { $0.bubble.text.isEmpty ? [] : [$0] } ?? []
        bubbleAge = 0
    }

    func answerApproval(allow: Bool) {
        guard let turn = shown, let approval = turn.bubble.approval else { return }
        update(turn.id) { $0.bubble.approval = nil }
        let client = client
        Task {
            do {
                try await client.respond(to: approval, allow: allow)
            } catch {
                update(turn.id) { $0.bubble.toolLine = "⚠️ 授权回复失败：\(error.localizedDescription)" }
            }
        }
    }

    func newSession() {
        stop()
        chats.newSession()
        say("开新话题啦，想聊什么？")
    }

    func selectSession(_ id: UUID) {
        guard id != chats.currentID else { return }
        stop()
        turns = []
        chats.currentID = id
    }

    // MARK: Little performances

    /// A local line that costs no API call.
    func say(_ text: String, speak: Bool = false) {
        // Small talk never talks over a reply.
        guard !isGenerating, !tts.isBusy else { return }
        turns = [Turn(bubble: Bubble(text: text), done: true)]
        bubbleAge = 0
        if speak, settings.prefs.autoSpeak { tts.speak(text) }
    }

    /// Puts a line of hers into the conversation, together with a fact the model should know afterwards.
    func noteForModel(_ line: String, note: String) {
        chats.append(ChatMessage(role: .assistant, text: line, note: note), to: chats.currentID)
    }

    /// Flips between showing over full-screen apps and staying on the desktop, and says which it is.
    func toggleFullScreenVisible() {
        settings.prefs.fullScreenVisible.toggle()
        let on = settings.prefs.fullScreenVisible
        say(on ? "好～全屏的应用上我也会陪着你。" : "知道啦，全屏的时候我先躲起来，回到桌面再找你。")
    }

    // MARK: Slash commands

    /// The commands offered for what is being typed; empty when the draft is not a command.
    var slashMatches: [SlashCommand] {
        guard let input = SlashCommands.parse(draft) else { return [] }
        return SlashCommands.matches(input, clock: pomodoro, sites: settings.webPanels)
    }

    var slashVisible: Bool { !slashMatches.isEmpty }

    /// How many rows the menu shows, which the windows make room for.
    var slashRows: Int { min(5, slashMatches.count) }

    var selectedSlash: SlashCommand? {
        let list = slashMatches
        return list.isEmpty ? nil : list[min(max(0, slashSelection), list.count - 1)]
    }

    func moveSlash(_ step: Int) -> Bool {
        let count = slashMatches.count
        guard count > 0 else { return false }
        slashSelection = (min(max(0, slashSelection), count - 1) + step + count) % count
        return true
    }

    /// Tab: completes the word, ready for arguments.
    func completeSlash() -> Bool {
        guard let command = selectedSlash else { return false }
        draft = "/" + command.name + " "
        return true
    }

    /// Runs the lit command, or the one given, with whatever was typed after its name.
    @discardableResult
    func runSlash(_ chosen: SlashCommand? = nil) -> Bool {
        guard let input = SlashCommands.parse(draft), let command = chosen ?? selectedSlash else { return false }
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        slashSelection = 0
        touch()
        let args = input.args
        let shown = typed.hasPrefix("/" + command.name) || input.hasArgs ? typed : "/" + command.name
        if command.id == "help" {
            let lines = SlashCommands.ordered(for: pomodoro, sites: settings.webPanels).map { "/\($0.name) · \($0.title)" }
            localExchange(question: shown, answer: "可以用这些命令：\n" + lines.joined(separator: "\n"), speak: false)
            return true
        }
        if command.id == "task", !args.isEmpty {
            plan(args, question: shown)
            return true
        }
        if command.id.hasPrefix(SlashCommands.sitePrefix),
           UUID(uuidString: String(command.id.dropFirst(SlashCommands.sitePrefix.count))) == nil { return false }
        if let answer = run(command, args: args) { localExchange(question: shown, answer: answer) }
        return true
    }

    /// Does what a command says. Returns what the app has to say about it, for the ones that answer.
    private func run(_ command: SlashCommand, args: String) -> String? {
        switch command.id {
        case "focus":
            return pomodoro.execute(.start(minutes: Self.slashMinutes(args).map { min(max($0, 1), 180) },
                                           task: Self.slashTask(args)))
        case "break":
            return pomodoro.execute(.startBreak(minutes: Self.slashMinutes(args).map { min(max($0, 1), 60) },
                                                long: args.contains("长") ? true : args.contains("短") ? false : nil))
        case "pause": return pomodoro.execute(.pause)
        case "resume": return pomodoro.execute(.resume)
        case "next": return pomodoro.isAwaiting ? pomodoro.execute(.next) : pomodoro.execute(.skip)
        case "skip": return pomodoro.execute(.skip)
        case "end": return pomodoro.execute(.stop)
        case "progress": return pomodoro.execute(.status)
        case "new": newSession()
        case "stop": stop()
        case "call": call.toggle()
        case "wardrobe": openWardrobe?()
        case "history": openHistory?()
        case "settings": openSettings?()
        case "task": openTasks?()
        case "memory": openMemory?()
        default:
            if command.id.hasPrefix(SlashCommands.sitePrefix),
               let id = UUID(uuidString: String(command.id.dropFirst(SlashCommands.sitePrefix.count))) {
                openSite?(id, args)
            }
        }
        return nil
    }

    // MARK: What the model asks for

    /// Carries out the commands the model wrote into its reply, as far as it is allowed to.
    /// Returns the buttons for the bubble, and what the model should remember having done.
    private func perform(_ actions: [AIAction]) -> (buttons: [BubbleAction], notes: [String]) {
        let allowed = AIActions.allowed(clock: pomodoro, sites: settings.webPanels)
        let reminders = actions.filter { $0.command.lowercased() == AIActions.taskCommand }
        var (done, notes) = setReminders(reminders)
        let others = actions.filter { ![AIActions.taskCommand, AIActions.memoryCommand].contains($0.command.lowercased()) }
        for action in others.prefix(2) {
            guard let command = allowed.first(where: { $0.matches(exactly: action.command) }) else { continue }
            _ = run(command, args: action.args)
            done.append(BubbleAction(label: "\(command.icon) /\(command.name)" + (action.args.isEmpty ? "" : " \(action.args)"),
                                     commandID: command.id, args: action.args))
            notes.append(done[done.count - 1].label)
        }
        return (done, notes)
    }

    private func setReminders(_ actions: [AIAction]) -> (buttons: [BubbleAction], notes: [String]) {
        var set: [ScheduledTask] = []
        var failures: [BubbleAction] = []
        var notes: [String] = []
        for action in actions.prefix(ScheduleSkill.limit) {
            do {
                let task = try ScheduledTask.parse(action.args)
                try scheduler.put(task)
                set.append(task)
                notes.append(note(for: task))
            } catch {
                // She has already said yes, so the bubble has to say that it did not work.
                failures.append(BubbleAction(label: "⚠️ 没设上：\(error.localizedDescription)",
                                             commandID: AIActions.taskCommand, args: ""))
                notes.append("有一个提醒没有设成，原因：\(error.localizedDescription)")
            }
        }
        // More than two do not fit side by side.
        let buttons = set.count > 2
            ? [BubbleAction(label: "⏰ 已设好 \(set.count) 个提醒", commandID: AIActions.taskCommand, args: "")]
            : set.map(button)
        return (buttons + failures.prefix(1), notes)
    }

    private func button(for task: ScheduledTask) -> BubbleAction {
        BubbleAction(label: "⏰ \(task.schedule) \(task.title.prefix(10))", commandID: AIActions.taskCommand, args: "")
    }

    private func note(for task: ScheduledTask) -> String {
        "已设好提醒「\(task.title)」，\(task.schedule)，下次 \(ScheduledTask.full(task.next))"
    }

    /// `/task`: the model turns the words into a reminder, and the app says what it has stored.
    private func plan(_ request: String, question: String) {
        if turns.allSatisfy(\.done), !tts.isBusy, !isCaptionRunning {
            turns = []
            tts.clearError()
        }
        let sessionID = chats.currentID
        let asked = ChatMessage(role: .user, text: question)
        chats.append(asked, to: sessionID)
        let turn = Turn(sessionID: sessionID, questionID: asked.id, bubble: Bubble(isStreaming: true))
        turns.append(turn)
        planning[turn.id] = Task {
            var answer: String, note: String?
            var buttons: [BubbleAction] = []
            do {
                let reply = try await ask(ScheduleSkill.request(request), persona: "", sessionID: "noomi-tools", timeout: 45)
                if Task.isCancelled { return }
                let task = try ScheduledTask.parse(reply)
                try scheduler.put(task)
                answer = "好，\(task.promise)"
                note = "你已在应用里执行：" + self.note(for: task)
                buttons = [button(for: task)]
            } catch {
                if Task.isCancelled { return }
                planning[turn.id] = nil
                let missing = (error as? TaskError).map { $0 == .needsTime || $0 == .needsTitle } ?? false
                // The words come back, so that they need not be typed again; a question is simply answered.
                if !missing, draft.isEmpty { draft = question }
                guard error is TaskError else {
                    let text = error is CancellationError ? "模型没有及时回应，提醒还没设上，再试一次吧。" : describe(error)
                    complete(turn.id, with: Bubble(text: text, isError: true))
                    show(.confused)
                    return
                }
                answer = error.localizedDescription
            }
            planning[turn.id] = nil
            chats.append(ChatMessage(role: .assistant, text: answer, note: note), to: sessionID, after: asked.id)
            complete(turn.id, with: Bubble(text: answer, actions: buttons))
            if speaksReplies { tts.enqueue(answer, tag: turn.id) }
        }
    }

    /// The button under a reply: do the same thing once more.
    func repeatAction(_ action: BubbleAction) {
        touch()
        // Setting the same reminder twice helps nobody; the button shows the list instead.
        if action.commandID == AIActions.taskCommand {
            openTasks?()
            return
        }
        if action.commandID == AIActions.memoryCommand {
            openMemory?()
            return
        }
        guard let command = AIActions.allowed(clock: pomodoro, sites: settings.webPanels).first(where: { $0.id == action.commandID })
        else { return }
        if let answer = run(command, args: action.args) { say(answer) }
    }

    /// A bare number means minutes: "/focus 45"; "半小时" and "1h" work too.
    private static func slashMinutes(_ args: String) -> Int? {
        if let regex = try? NSRegularExpression(pattern: #"^\s*([0-9]+)(?![0-9.]*\s*(?:小时|钟头|h))"#),
           let match = regex.firstMatch(in: args, range: NSRange(args.startIndex..., in: args)),
           let range = Range(match.range(at: 1), in: args), let value = Int(args[range]), value > 0 {
            return value
        }
        return PomodoroIntent.minutes(in: args)
    }

    /// "45 写周报" → "写周报"; the minutes are read separately.
    private static func slashTask(_ args: String) -> String? {
        var rest = args
        if let regex = try? NSRegularExpression(pattern: #"[0-9一二两三四五六七八九十百半]+\s*(?:个)?\s*(?:小时|钟头|分钟|分|min|h)?"#),
           let match = regex.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)), match.range.location == 0,
           let range = Range(match.range, in: rest) {
            rest.removeSubrange(range)
        }
        let job = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return job.isEmpty ? nil : String(job.prefix(20))
    }

    // MARK: Pictures in a message

    var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }
    var remainingImageSlots: Int { Attachments.limit - attachments.count }

    /// Adds what is on the pasteboard if it holds pictures; false means it was ordinary text.
    @discardableResult
    func attachFromPasteboard(_ pasteboard: NSPasteboard = .general) -> Bool {
        guard Attachments.hasImage(pasteboard) else { return false }
        let items = Attachments.items(from: pasteboard, remaining: remainingImageSlots)
        attachments.append(contentsOf: items)
        return true
    }

    func attach(fileURLs: [URL]) {
        let items = Attachments.store(fileURLs: fileURLs, remaining: remainingImageSlots)
        attachments.append(contentsOf: items)
    }

    func attach(data: Data) {
        guard remainingImageSlots > 0, let item = Attachments.store(data: data) else { return }
        attachments.append(item)
    }

    func removeAttachment(_ id: UUID) {
        guard let index = attachments.firstIndex(where: { $0.id == id }) else { return }
        // Only the draft's private JPEG copy is discarded, never the original image.
        let item = attachments.remove(at: index)
        let copy = Attachments.directory.appendingPathComponent(item.name)
        if copy.path == item.source { try? FileManager.default.removeItem(at: copy) }
    }

    func pickImages() {
        let panel = NSOpenPanel()
        panel.title = "选择图片"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        attach(fileURLs: panel.urls)
    }

    /// A question the app answers itself: it joins the history like any other exchange.
    private func localExchange(question: String, answer: String, speak: Bool = true) {
        let sessionID = chats.currentID
        chats.append(ChatMessage(role: .user, text: question), to: sessionID)
        chats.append(ChatMessage(role: .assistant, text: answer), to: sessionID)
        let queued = isGenerating || tts.isBusy
        if queued {
            turns.append(Turn(bubble: Bubble(text: answer), done: true))
            if speak, speaksReplies { tts.enqueue(answer) }
        } else {
            turns = [Turn(bubble: Bubble(text: answer), done: true)]
            bubbleAge = 0
            if speak, speaksReplies { tts.speak(answer) }
        }
    }

    func replayLatestReply() {
        guard let reply = chats.current.messages.last(where: {
            $0.role == .assistant && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { return }
        speakNow(reply.text)
    }

    /// Reads a reminder out loud now, or as soon as what is being said is finished.
    func speakNow(_ text: String) {
        if isGenerating || tts.isBusy {
            tts.enqueue(text)
        } else {
            turns = [Turn(bubble: Bubble(text: text), done: true)]
            bubbleAge = 0
            tts.speak(text)
        }
    }

    func poke() {
        touch()
        let reactions = [
            ("😝", "哎呀，别戳啦！"), ("😳", "干嘛突然碰我～"), ("😤", "再戳我就咬你了哦！"),
            ("🤭", "嘿嘿，想我了吧？"), ("😼", "戳一下收一块钱。"), ("🥺", "轻一点嘛…"),
        ]
        let (emoji, line) = reactions.randomElement()!
        show(.poked(emoji))
        say(line, speak: true)
    }

    func dismissBubble() {
        stop()
        turns = []
    }

    func touch() {
        idleSeconds = 0
        lastInteraction = Date()
    }

    /// Something is going on that a proactive card must not talk over.
    var isOccupied: Bool {
        isGenerating || tts.isBusy || inputOpen || isCaptionRunning || call.isActive
            // No idle chatter while she is keeping you company in a focus round.
            || (pomodoro.phase == .focus && !pomodoro.paused)
    }

    /// Reads a line aloud, the caption above the avatar following the voice. Does nothing mid-conversation.
    func readAloud(_ text: String) {
        guard !isGenerating, !tts.isBusy else { return }
        turns = [Turn(bubble: Bubble(text: text), done: true)]
        bubbleAge = 0
        tts.speak(text)
    }

    /// A one-off question to the model that stays out of the conversation. Nil on failure or timeout.
    func oneShot(_ prompt: String, timeout: Double = 20, plain: Bool = false) async -> String? {
        // Lines she makes up on her own would quietly use up the subscription.
        if settings.prefs.llmKind.localAgent != nil { return nil }
        return try? await ask(prompt, persona: plain ? "" : settings.prefs.persona,
                              sessionID: plain ? "noomi-tools" : "noomi-nudge", timeout: timeout)
    }

    /// The question itself, with any kind of model. Taking too long throws a `CancellationError`.
    private func ask(_ prompt: String, persona: String, sessionID: String, timeout: Double) async throws -> String {
        let client = client
        let work = Task { () throws -> String in
            var out = ""
            for try await event in client.stream(messages: [ChatMessage(role: .user, text: prompt)],
                                                 persona: persona, sessionID: sessionID) {
                if case .text(let chunk) = event { out += chunk }
            }
            try Task.checkCancellation()
            return out
        }
        let timer = Task {
            try? await Task.sleep(for: .seconds(timeout))
            work.cancel()
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    // MARK: Clips

    /// Keeps the character from repeating one clip: a situation that ends hands over to the next
    /// clip made for it, and in random mode a new clip comes up every so often.
    private func rotateClips() {
        prepareClips()
        let slot = LookSlot(mood: mood)
        if slot != lastSlot {
            wornLooks?.advance(lastSlot)
            avatars.advance(lastSlot)
            lastSlot = slot
            slotSeconds = 0
        } else {
            slotSeconds += 1
            let outfitID = settings.prefs.outfitID
            let isBuiltIn = wornLooks == nil && avatars.outfit(outfitID).isBuiltIn
            // The bundled clips are five seconds long. Leave time for the current clip to finish.
            if slotSeconds >= (isBuiltIn ? 6 : 40) {
                wornLooks?.advance(slot)
                avatars.advance(slot)
                slotSeconds = 0
            }
        }
        randomSeconds += 1
        if randomSeconds >= 12 {
            randomSeconds = 0
            if settings.prefs.clipMode == .random { wornLooks?.rotateRandom() }
        }
        if settings.prefs.clipMode == .smart { tagClipsIfNeeded() }
    }

    /// Has all clips of what she wears on disk and opened, before any of them is needed.
    private func prepareClips() {
        wornLooks?.fillMissing()
        let worn = wornLooks?.readyURLs ?? []
        ClipCache.keep(worn.isEmpty ? avatars.mediaURLs(of: avatars.outfit(settings.prefs.outfitID)) : worn)
    }

    /// Asks the model once per look which of its clips suit which situation, going by their names.
    func tagClipsIfNeeded(force: Bool = false) {
        guard !tagging, let store = wornLooks, let look = store.active, let clips = look.clips, clips.count > 1,
              force || (look.tagged != true && Date().timeIntervalSince(lastTagTry) > 600)
        else { return }
        lastTagTry = Date()
        Task { _ = await retag(look, in: store) }
    }

    /// Has the model give a short name to every look that has none yet, going by its caption.
    func nameLooks() async {
        guard settings.prefs.usesDailyLooks, !naming, Date().timeIntervalSince(lastNamingFailure) > 600 else { return }
        naming = true
        defer { naming = false }
        while true {
            let batch = Array(looks.looks.filter { $0.feedTitle == nil && looks.names[$0.id] == nil }.prefix(30))
            guard !batch.isEmpty else { return }
            let list = batch.enumerated().map {
                "\($0.offset): \($0.element.summary.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(80))"
            }.joined(separator: "\n")
            let prompt = """
            下面是一些穿搭的描述（编号: 描述）：
            \(list)

            给每一套起一个简短的中文服装名称，4 到 8 个字，只说衣服本身（颜色或花纹加款式），例如“热带印花泳衣”“黑色高领针织衫”。不要带日期，不要形容身材。
            只输出一个 JSON 对象，键是编号，值是名称，例如 {"0":"红色碎花吊带裙"}。不要解释，不要代码块。
            """
            var result: [Int: String] = [:]
            if let reply = await oneShot(prompt, timeout: 90, plain: true),
               let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
               let json = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: String] {
                for (key, value) in json {
                    let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let number = Int(key), batch.indices.contains(number), !name.isEmpty else { continue }
                    result[batch[number].id] = String(name.prefix(12))
                }
            }
            guard !result.isEmpty else {
                lastNamingFailure = Date()
                return
            }
            looks.setNames(result)
        }
    }

    /// Has the model sort a look's clips again. False when it did not answer in a usable way.
    func retag(_ look: Look, in store: LookStore) async -> Bool {
        guard let clips = store.looks.first(where: { $0.id == look.id })?.clips ?? look.clips, clips.count > 1,
              let result = await sceneAssignments(names: clips.map(\.name))
        else { return false }
        let covered = LookSlot.covering(clips.indices.map { result[$0] ?? [.idle] })
        var scenes: [Int: [LookSlot]] = [:]
        for (index, clip) in clips.enumerated() { scenes[clip.id] = covered[index] }
        store.setScenes(look.id, scenes)
        return true
    }

    /// The same for the clips of a local outfit.
    func retag(outfit id: String) async -> Bool {
        let clips = avatars.outfit(id).actions
        guard clips.count > 1, let result = await sceneAssignments(names: clips.map(\.name)) else { return false }
        let covered = LookSlot.covering(clips.indices.map { result[$0] ?? [.idle] })
        for (index, clip) in clips.enumerated() { avatars.setScenes(covered[index], of: clip.id, in: id) }
        return true
    }

    /// Asks the model which situations each of the named clips suits, by position in the list.
    /// Nil when it is busy with the same, or did not answer in a usable way.
    private func sceneAssignments(names: [String]) async -> [Int: [LookSlot]]? {
        guard !tagging else { return nil }
        tagging = true
        defer { tagging = false }
        let list = names.enumerated().map { "\($0.offset): \($0.element)" }.joined(separator: "\n")
        let scenes = LookSlot.allCases.map { "\($0.rawValue): \($0.hint)" }.joined(separator: "\n")
        let prompt = """
        你在帮一个桌面小伙伴给动作视频分配使用场景。下面是视频文件名（编号: 文件名）：
        \(list)

        可用场景：
        \(scenes)

        规则：
        1. 每个视频只给最合适的 1 个场景，最多 2 个；不要给一个视频分配很多场景，否则它会一直出现。
        2. idle 是最常用的场景，请分给多个视频（至少 2 个，视频多就多分几个），让待机时有变化。
        3. 前 7 个场景（idle、working、waking、thinking、celebrate、flirt、show）每个都至少要分给 1 个视频，不能没人用；没有特别贴切的，就选最接近的那个视频。
        4. 其余的场景（listening、speaking、poked、confused、sleepy、bored、daydream、resting）只分给文件名明确对应的视频，没有就不分。
        只输出一个 JSON 对象，键是场景名，值是视频编号数组，例如 {"idle":[0,2,3],"flirt":[1]}。不要解释，不要代码块。
        """
        guard let reply = await oneShot(prompt, timeout: 90, plain: true),
              let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let json = try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8)) as? [String: Any]
        else { return nil }
        var result: [Int: [LookSlot]] = [:]
        for (name, value) in json {
            guard let slot = LookSlot(rawValue: name), let numbers = value as? [Int] else { continue }
            for number in numbers where names.indices.contains(number) {
                result[number, default: []].append(slot)
            }
        }
        return result.isEmpty ? nil : result
    }

    func previewIsland() {
        islandPreview = true
        previewTask?.cancel()
        previewTask = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { islandPreview = false }
        }
    }

    /// What the island should show for the conversation going on, if anything.
    var islandLive: IslandLive? {
        if islandPreview { return .speaking }
        // A call needs the island whatever the chat animation setting says.
        if let phase = call.phase {
            return switch phase {
            case .preparing, .listening: .listening
            case .thinking: .thinking
            case .speaking: .speaking
            }
        }
        guard settings.prefs.islandLive else { return nil }
        switch flash {
        case .happy: return .cheer
        case .poked(let emoji): return .poked(emoji)
        case .confused: return .confused
        default: break
        }
        if tts.isSpeaking { return .speaking }
        if isGenerating {
            if let toolEmoji { return .working(toolEmoji) }
            return streamingReply?.text.isEmpty == false && !tts.isBusy ? .speaking : .thinking
        }
        return nil
    }

    private func show(_ mood: Mood) {
        flash = mood
        flashTask?.cancel()
        // Celebrations and stretches get one full clip.
        let length: Double = switch mood {
        case .happy, .poked, .acting: 5
        default: 2.5
        }
        flashTask = Task {
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled { flash = nil }
        }
    }

    private func tick() {
        let busy = isGenerating || tts.isSpeaking || inputOpen || call.isActive
        idleSeconds = busy ? 0 : idleSeconds + 1
        rotateClips()
        if !mediaBadge.isEmpty {
            mediaBadgeAge += 1
            if mediaBadgeAge > 1800 { mediaBadge = [] }
        }

        if cheerPending, !isGenerating, !tts.isBusy {
            cheerPending = false
            show(.happy)
        }
        perform(resting: !busy && !tts.isBusy && flash == nil)

        let idle = !tts.isBusy && !isCaptionRunning && !isHoveringBubble
        // A reply that was silent, or has been heard, makes way for the one queued behind it.
        if turns.count > 1, turns[0].done, idle {
            lingered += 1
            if lingered >= 2 {
                turns.removeFirst()
                lingered = 0
                bubbleAge = 0
            }
        } else {
            lingered = 0
        }

        if turns.count == 1, turns[0].done, idle, !inputOpen {
            bubbleAge += 1
            // Having remembered something is only worth a glance; other buttons are there to be used.
            let actions = turns[0].bubble.actions
            let isGlance = !actions.isEmpty && actions.allSatisfy { $0.commandID == AIActions.memoryCommand }
            if bubbleAge >= (isGlance ? min(4, settings.prefs.bubbleSeconds) : settings.prefs.bubbleSeconds) { turns = [] }
        }

        pomodoro.tick()
        scheduler.tick()
        proactive.tick()
    }

    /// Called every second: starts and ends idle acts.
    private func perform(resting: Bool) {
        let interval = Int(settings.prefs.actionInterval)
        guard resting, settings.prefs.idleActions else {
            // Anything real takes over at once.
            act = nil
            nextAct = max(nextAct, interval / 2)
            return
        }
        if act != nil {
            actSecondsLeft -= 1
            if actSecondsLeft <= 0 {
                act = nil
                nextAct = Int.random(in: interval * 7 / 10...interval * 13 / 10)
            }
            return
        }
        nextAct -= 1
        if nextAct <= 0 {
            let slot = IdleShow.next(hour: Calendar.current.component(.hour, from: Date()), after: lastAct)
            act = slot
            lastAct = slot
            actSecondsLeft = IdleShow.seconds(slot)
        }
    }
}


/// What the conversation looks like from the island.
enum IslandLive: Equatable {
    case listening, thinking, working(String), speaking, cheer, poked(String), confused
}


enum InputStyle { case simple, rich }
