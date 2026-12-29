import AVFoundation
import Observation

struct SpeechVoice: Decodable, Identifiable {
    let id: String
    let name: String
}

/// Speaks queued sentences in order, synthesising the next ones while one plays.
@Observable
final class TTSService: NSObject {
    private(set) var isSpeaking = false
    private(set) var lastError: String?
    /// The sentence being heard right now, for the caption to follow.
    private(set) var speakingText: String?
    /// Called as a tagged sentence starts to be heard.
    var onStart: (UUID) -> Void = { _ in }
    /// Character offset the system voice has reached.
    private var spokenOffset = 0

    private let settings: AppSettings
    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private enum Audio {
        /// The system voice speaks the words itself.
        case system
        /// A whole recording, played once it has all arrived.
        case file(Task<Data?, Never>)
        /// Nothing is said; only the sound is heard.
        case silent
        /// Played while it is still arriving.
        case live(SpeechStream)
    }
    private struct Sentence {
        let text: String
        let tag: UUID?
        /// Still being picked, perhaps.
        let sound: Task<SoundEffect?, Never>?
        let scene: SoundLibrary.SceneChange?
        var audio: Audio
    }

    /// How much streamed sound is collected before it starts, so a late piece does not cause a gap.
    private static let cushion: TimeInterval = 0.6
    /// The last sentence asked for over the socket; the next one waits for it.
    private var lastStream: Task<Void, Never>?

    /// Plays streamed speech; `rate` changes its speed without changing its pitch.
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let rate = AVAudioUnitTimePitch()
    private var liveID: UUID?
    private var liveRate: Double = 0
    private var liveFrames: AVAudioFramePosition = 0
    private var liveComplete = false
    /// After a failed stream the plain request is used for a while.
    private var streamRetryAt = Date.distantPast

    /// Sounds that go with what she says.
    private let sounds = SoundPlayer()
    /// Waits for the voice to be ready, so that it is not heard long before it.
    private var nextSound: Task<SoundEffect?, Never>?
    /// Starts the sentence's sound once it has been picked.
    private var soundStart: Task<Void, Never>?
    private var soundKind: SoundEffect.Kind?
    /// The reply the playing sound belongs to.
    private var soundTag: UUID?
    private var nextScene: SoundLibrary.SceneChange?
    /// Ends the scene when nothing has been said for a while.
    private var sceneEnd: Task<Void, Never>?
    /// The scene to be heard now.
    var scene: String? { sounds.scene }

    private var queue: [Sentence] = []
    private var activeTag: UUID?
    private var worker: Task<Void, Never>?
    private var finished: CheckedContinuation<Void, Never>?
    private var currentUtterance: ObjectIdentifier?

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        synthesizer.delegate = self
        updateVolumes()
        engine.attach(node)
        engine.attach(rate)
    }

    /// Something is queued, being synthesised or playing.
    var isBusy: Bool { worker != nil }

    /// How far through `speakingText` the voice is, from 0 to 1. Read it on a timer.
    func progress() -> Double {
        if let player, player.duration > 0 { return player.currentTime / player.duration }
        if liveID != nil, liveRate > 0, let time = node.lastRenderTime, let played = node.playerTime(forNodeTime: time) {
            // The length is unknown until the last piece is in, so it is guessed from the words.
            let arrived = Double(liveFrames) / liveRate
            let length = liveComplete ? arrived : max(arrived, Double(speakingText?.count ?? 0) * 0.22)
            return length > 0 ? min(1, max(0, Double(played.sampleTime) / played.sampleRate / length)) : 0
        }
        let length = speakingText?.utf16.count ?? 0
        return length > 0 ? Double(spokenOffset) / Double(length) : 0
    }

    /// Whether anything tagged `tag` is still to be heard.
    func hasPending(_ tag: UUID) -> Bool {
        activeTag == tag || queue.contains { $0.tag == tag }
    }

    /// Adds to the end of the line; audio is fetched right away, even while something else plays.
    func enqueue(_ text: String, tag: UUID? = nil, sound: Task<SoundEffect?, Never>? = nil,
                 scene: SoundLibrary.SceneChange? = nil) {
        if worker == nil { lastError = nil }
        let audio: Audio = if text.isEmpty {
            .silent
        } else if settings.prefs.ttsKind == .system {
            .system
        } else if let stream = liveStream(text) {
            .live(stream)
        } else {
            .file(Task { await synthesize(text) })
        }
        queue.append(Sentence(text: text, tag: tag, sound: sound, scene: scene, audio: audio))
        if worker == nil {
            worker = Task { await drain() }
        }
    }

    func speak(_ text: String) {
        stop()
        var splitter = SentenceSplitter()
        for sentence in splitter.feed(text) { enqueue(sentence.text) }
        if let rest = splitter.flush() { enqueue(rest.text) }
    }

    func clearError() {
        lastError = nil
    }

    func stop() {
        worker?.cancel()
        worker = nil
        queue.forEach { sentence in
            sentence.sound?.cancel()
            switch sentence.audio {
            case .system, .silent: break
            case .file(let task): task.cancel()
            case .live(let stream): stream.cancel()
            }
        }
        queue = []
        lastStream = nil
        activeTag = nil
        nextSound?.cancel()
        nextSound = nil
        soundStart?.cancel()
        nextScene = nil
        sceneEnd?.cancel()
        sounds.stop()
        player?.stop()
        player = nil
        endLive()
        engine.stop()
        synthesizer.stopSpeaking(at: .immediate)
        resume()
        speakingText = nil
        isSpeaking = false
    }

    private func drain() async {
        sceneEnd?.cancel()
        updateVolumes()
        while !Task.isCancelled, !queue.isEmpty {
            let sentence = queue.removeFirst()
            activeTag = sentence.tag
            nextSound = sentence.sound
            nextScene = sentence.scene
            // Surroundings last for the whole reply, but not into the next one.
            if sentence.tag != soundTag { sounds.finish() }
            switch sentence.audio {
            case .silent:
                await playAlone()
            case .system:
                await speakWithSystem(sentence.text)
            case .file(let task):
                let data = await task.value
                if Task.isCancelled { return }
                if let data { await play(data, saying: sentence.text) }
            case .live(let stream):
                let heard = await play(stream, saying: sentence.text)
                stream.cancel()
                // Nothing was heard, so it can be asked for again the plain way.
                if !heard, !Task.isCancelled {
                    giveUpStreaming()
                    let data = await synthesize(sentence.text)
                    if Task.isCancelled { return }
                    if let data { await play(data, saying: sentence.text) }
                }
            }
            if Task.isCancelled { return }
            nextSound = nil
            // Picked too late to go with its sentence.
            soundStart?.cancel()
            // What she was doing ends with the sentence about it.
            if soundKind == .action { sounds.finish() }
            soundKind = nil
            // Nothing is being said while the next one is fetched.
            speakingText = nil
            activeTag = nil
        }
        if Task.isCancelled { return }
        worker = nil
        isSpeaking = false
        sounds.finish()
        sounds.duck(false)
        lingerScene()
        // Lets go of the output device until there is something to say again.
        engine.stop()
    }

    /// Takes over the levels from the settings, also for what is playing.
    func updateVolumes() {
        sounds.sceneVolume = settings.prefs.sceneVolume
        sounds.effectVolume = settings.prefs.effectVolume
    }

    private func changeScene() {
        switch nextScene {
        case .enter(let scene): sounds.enter(scene)
        case .leave: sounds.leave()
        case nil: break
        }
        nextScene = nil
    }

    /// She stays where she is between replies, until the conversation has gone quiet.
    private func lingerScene() {
        sceneEnd = Task {
            try? await Task.sleep(for: .seconds(120))
            if !Task.isCancelled { sounds.leave() }
        }
    }

    /// Puts an end to the surroundings, but not to what she is saying.
    func leaveScene() {
        sounds.leave()
    }

    /// A sound with no words to it, behind the last sentence. Given up when it is not picked in time.
    private func playAlone() async {
        changeScene()
        guard let choice = nextSound else { return }
        nextSound = nil
        let limit = Task {
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { choice.cancel() }
        }
        let sound = await choice.value
        limit.cancel()
        guard let sound, !Task.isCancelled else { return }
        soundTag = activeTag
        soundKind = sound.kind
        sounds.start(sound)
        // Surroundings take longer to be recognised than a single action.
        let longest: TimeInterval = sound.kind == .ambience ? 6 : 2.5
        try? await Task.sleep(for: .seconds(min(sound.duration - (sound.start ?? 0), longest)))
    }

    /// Starts the sentence's sound. Called once the voice is ready, so that it is not heard long before it.
    /// One that is still being picked joins in as soon as it is known; the voice does not wait.
    private func startSound() {
        changeScene()
        sounds.duck(true)
        guard let choice = nextSound else { return }
        nextSound = nil
        let tag = activeTag
        soundStart = Task {
            guard let sound = await choice.value, !Task.isCancelled else { return }
            // An action near the end of its sentence would only be a blip.
            guard sound.kind == .ambience || progress() < 0.6 else { return }
            soundTag = tag
            soundKind = sound.kind
            sounds.start(sound)
        }
    }

    /// The server's own streaming address beside the OpenAI-compatible one; nil when it is not worth trying.
    private func liveStream(_ text: String) -> SpeechStream? {
        let prefs = settings.prefs
        guard prefs.ttsKind == .openAI, Date() >= streamRetryAt,
              var request = try? request(prefs.openAITTSURL, "/v1/audio/speech", json: nil),
              let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.path.hasSuffix("/v1/audio/speech")
        else { return nil }
        parts.path = String(parts.path.dropLast("/v1/audio/speech".count)) + "/api/voice/create/ws"
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        guard let socket = parts.url else { return nil }
        request.url = socket
        let stream = SpeechStream(request: request, speaker: prefs.openAITTSVoice, text: String(text.prefix(4096)),
                                  after: lastStream)
        lastStream = stream.task
        return stream
    }

    /// After a failed stream the sentences still waiting are asked for the plain way, which the
    /// server queues by itself instead of turning away.
    private func giveUpStreaming() {
        streamRetryAt = Date().addingTimeInterval(60)
        for index in queue.indices {
            guard case .live(let stream) = queue[index].audio else { continue }
            stream.cancel()
            let text = queue[index].text
            queue[index].audio = .file(Task { await synthesize(text) })
        }
    }

    /// Plays the pieces as they come. False when none of it could be played.
    private func play(_ stream: SpeechStream, saying text: String) async -> Bool {
        let id = UUID()
        var decoder = ADTSDecoder()
        var heard = false
        endLive()
        do {
            for try await chunk in stream.chunks {
                guard let buffer = try decoder.decode(chunk) else { continue }
                if Task.isCancelled { return true }
                let gain = Float(settings.prefs.voiceBoost)
                if gain > 1 { Self.amplify(buffer, by: gain) }
                if !heard {
                    engine.connect(node, to: rate, format: buffer.format)
                    engine.connect(rate, to: engine.mainMixerNode, format: buffer.format)
                    rate.rate = Float(settings.prefs.speechRate)
                    try engine.start()
                    liveID = id
                    heard = true
                    liveRate = buffer.format.sampleRate
                }
                liveFrames += AVAudioFramePosition(buffer.frameLength)
                node.scheduleBuffer(buffer, completionHandler: nil)
                if !node.isPlaying, Double(liveFrames) / liveRate >= Self.cushion {
                    startSound()
                    begin(text)
                }
            }
        } catch {
            // What has started is finished below; saying it all again would be worse.
            if !Task.isCancelled, heard { lastError = describe(error) }
        }
        guard heard, !Task.isCancelled else { return heard }
        liveComplete = true
        // Shorter than the cushion, so it has not started yet.
        if !node.isPlaying {
            startSound()
            begin(text)
        }
        // A moment of silence behind the last piece tells when everything before it has been heard.
        guard let format = AVAudioFormat(standardFormatWithSampleRate: liveRate, channels: node.outputFormat(forBus: 0).channelCount),
              let tail = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)
        else { return true }
        tail.frameLength = 1024
        for channel in 0..<Int(format.channelCount) {
            tail.floatChannelData?[channel].update(repeating: 0, count: 1024)
        }
        await withCheckedContinuation { continuation in
            finished = continuation
            node.scheduleBuffer(tail, completionCallbackType: .dataPlayedBack) { @Sendable [weak self] _ in
                Task { @MainActor [weak self] in
                    // A stopped sentence reports too, possibly after the next one began.
                    if self?.liveID == id { self?.resume() }
                }
            }
        }
        if !Task.isCancelled { endLive() }
        return true
    }

    private func begin(_ text: String) {
        node.play()
        player = nil
        speakingText = text
        isSpeaking = true
        if let activeTag { onStart(activeTag) }
    }

    private func endLive() {
        liveID = nil
        liveFrames = 0
        liveComplete = false
        node.stop()
    }

    private func speakWithSystem(_ text: String) async {
        startSound()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: settings.prefs.systemVoice)
            ?? AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = min(0.65, max(0.3, AVSpeechUtteranceDefaultSpeechRate * Float(settings.prefs.speechRate)))
        player = nil
        spokenOffset = 0
        speakingText = text
        isSpeaking = true
        if let activeTag { onStart(activeTag) }
        await withCheckedContinuation { continuation in
            finished = continuation
            currentUtterance = ObjectIdentifier(utterance)
            synthesizer.speak(utterance)
        }
    }

    /// The same sound made louder, as a WAV; nil when it cannot be read. A player's own volume stops
    /// at the file's level, so the samples themselves are raised, with the peaks rounded off.
    nonisolated private static func louder(_ data: Data, by gain: Float) -> Data? {
        let folder = FileManager.default.temporaryDirectory
        let name = UUID().uuidString
        let isWave = data.starts(with: Data("RIFF".utf8))
        let source = folder.appendingPathComponent(name + (isWave ? ".wav" : ".mp3"))
        let target = folder.appendingPathComponent(name + "-loud.wav")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: target)
        }
        do {
            try data.write(to: source)
            let input = try AVAudioFile(forReading: source)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat,
                                                frameCapacity: AVAudioFrameCount(input.length)) else { return nil }
            try input.read(into: buffer)
            amplify(buffer, by: gain)
            // The file is complete only once the writer has gone.
            try AVAudioFile(forWriting: target, settings: buffer.format.settings).write(from: buffer)
            return try Data(contentsOf: target)
        } catch {
            return nil
        }
    }

    /// Raises the samples themselves, with the peaks rounded off.
    nonisolated private static func amplify(_ buffer: AVAudioPCMBuffer, by gain: Float) {
        guard let channels = buffer.floatChannelData else { return }
        let knee: Float = 0.8
        for channel in 0..<Int(buffer.format.channelCount) {
            for frame in 0..<Int(buffer.frameLength) {
                let value = channels[channel][frame] * gain
                let size = abs(value)
                channels[channel][frame] = size <= knee ? value
                    : (value < 0 ? -1 : 1) * (knee + (1 - knee) * tanh((size - knee) / (1 - knee)))
            }
        }
    }

    private func play(_ data: Data, saying text: String) async {
        let gain = Float(settings.prefs.voiceBoost)
        let sound = gain > 1 ? await Task.detached { Self.louder(data, by: gain) }.value ?? data : data
        // Stopped while it was being prepared.
        if Task.isCancelled { return }
        do {
            let player = try AVAudioPlayer(data: sound)
            player.delegate = self
            // The OpenAI endpoint already synthesises at the chosen speed.
            if settings.prefs.ttsKind == .voiceAPI {
                player.enableRate = true
                player.rate = Float(settings.prefs.speechRate)
            }
            startSound()
            self.player = player
            speakingText = text
            isSpeaking = true
            if let activeTag { onStart(activeTag) }
            await withCheckedContinuation { continuation in
                finished = continuation
                if !player.play() { resume() }
            }
        } catch {
            lastError = "无法播放语音：\(error.localizedDescription)"
        }
    }

    private func resume() {
        currentUtterance = nil
        finished?.resume()
        finished = nil
    }

    private func synthesize(_ text: String) async -> Data? {
        do {
            return settings.prefs.ttsKind == .openAI
                ? try await openAISpeech(text)
                : try await voiceAPISpeech(text)
        } catch {
            if !Task.isCancelled { lastError = describe(error) }
            return nil
        }
    }

    private func describe(_ error: Error) -> String {
        let message = error.localizedDescription
        if message.hasPrefix("HTTP 401") { return "语音令牌缺失或无效，请到设置 → 语音 TTS 里填写。" }
        if message.hasPrefix("HTTP 403") { return "语音服务未开启外部 API，请在它的「设置 → API 服务」里打开。" }
        if (error as? URLError)?.code == .cannotConnectToHost { return "连不上语音服务，请确认它已启动、地址正确。" }
        return "语音合成失败：\(message)"
    }

    /// Voice catalogue of an OpenAI-compatible speech server.
    func voices() async throws -> [SpeechVoice] {
        struct List: Decodable { let data: [SpeechVoice] }
        do {
            let data = try await fetch(request(settings.prefs.openAITTSURL, "/v1/audio/voices", json: nil))
            let voices = try JSONDecoder().decode(List.self, from: data).data
            clearError()
            return voices
        } catch {
            throw ServiceError(message: describe(error))
        }
    }

    private func request(_ base: String, _ path: String, json: [String: Any]?) throws -> URLRequest {
        var root = base.trimmingCharacters(in: .whitespacesAndNewlines)
        while root.hasSuffix("/") { root.removeLast() }
        if path.hasPrefix("/v1/"), root.hasSuffix("/v1") { root.removeLast(3) }
        guard let url = URL(string: root + path), url.host() != nil else {
            throw ServiceError(message: "语音接口地址无效")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let key = settings.ttsAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if let json {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        try ServiceError.check(response, body: data)
        return data
    }

    private func openAISpeech(_ text: String) async throws -> Data {
        let prefs = settings.prefs
        return try await fetch(request(prefs.openAITTSURL, "/v1/audio/speech", json: [
            "model": prefs.openAITTSModel, "voice": prefs.openAITTSVoice,
            "input": String(text.prefix(4096)), "response_format": "mp3",
            "speed": min(2, max(0.5, (prefs.speechRate * 10).rounded() / 10)),
        ]))
    }

    private func voiceAPISpeech(_ text: String) async throws -> Data {
        let base = settings.prefs.voiceAPIURL
        let created = try await fetch(request(base, "/api/voice/create", json: [
            "cache": true, "speaker": settings.prefs.voiceAPISpeaker, "text_content": text,
        ]))
        struct Reply: Decodable {
            struct Payload: Decodable { let file_path: String }
            let data: Payload
        }
        let path = try JSONDecoder().decode(Reply.self, from: created).data.file_path
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~/")
        let encoded = path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
        return try await fetch(request(base, "/api/voice/preview?file_path=\(encoded)", json: nil))
    }
}

extension TTSService: AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            if currentUtterance == id { resume() }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let offset = NSMaxRange(characterRange)
        Task { @MainActor in
            if currentUtterance == id { spokenOffset = offset }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in
            if let current = self.player, ObjectIdentifier(current) == id { resume() }
        }
    }
}
