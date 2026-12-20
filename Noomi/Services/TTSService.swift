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
    private struct Sentence {
        let text: String
        let tag: UUID?
        let audio: Task<Data?, Never>
    }

    private var queue: [Sentence] = []
    private var activeTag: UUID?
    private var worker: Task<Void, Never>?
    private var finished: CheckedContinuation<Void, Never>?
    private var currentUtterance: ObjectIdentifier?

    init(settings: AppSettings) {
        self.settings = settings
        super.init()
        synthesizer.delegate = self
    }

    /// Something is queued, being synthesised or playing.
    var isBusy: Bool { worker != nil }

    /// How far through `speakingText` the voice is, from 0 to 1. Read it on a timer.
    func progress() -> Double {
        if let player, player.duration > 0 { return player.currentTime / player.duration }
        let length = speakingText?.utf16.count ?? 0
        return length > 0 ? Double(spokenOffset) / Double(length) : 0
    }

    /// Whether anything tagged `tag` is still to be heard.
    func hasPending(_ tag: UUID) -> Bool {
        activeTag == tag || queue.contains { $0.tag == tag }
    }

    /// Adds to the end of the line; audio is fetched right away, even while something else plays.
    func enqueue(_ text: String, tag: UUID? = nil) {
        if worker == nil { lastError = nil }
        let audio: Task<Data?, Never> = settings.prefs.ttsKind == .system
            ? Task { nil }
            : Task { await synthesize(text) }
        queue.append(Sentence(text: text, tag: tag, audio: audio))
        if worker == nil {
            worker = Task { await drain() }
        }
    }

    func speak(_ text: String) {
        stop()
        var splitter = SentenceSplitter()
        for sentence in splitter.feed(text) { enqueue(sentence) }
        if let rest = splitter.flush() { enqueue(rest) }
    }

    func clearError() {
        lastError = nil
    }

    func stop() {
        worker?.cancel()
        worker = nil
        queue.forEach { $0.audio.cancel() }
        queue = []
        activeTag = nil
        player?.stop()
        player = nil
        synthesizer.stopSpeaking(at: .immediate)
        resume()
        speakingText = nil
        isSpeaking = false
    }

    private func drain() async {
        while !Task.isCancelled, !queue.isEmpty {
            let sentence = queue.removeFirst()
            activeTag = sentence.tag
            let data = await sentence.audio.value
            if Task.isCancelled { return }
            if settings.prefs.ttsKind == .system {
                await speakWithSystem(sentence.text)
            } else if let data {
                await play(data, saying: sentence.text)
            }
            if Task.isCancelled { return }
            // Nothing is being said while the next one is fetched.
            speakingText = nil
            activeTag = nil
        }
        if Task.isCancelled { return }
        worker = nil
        isSpeaking = false
    }

    private func speakWithSystem(_ text: String) async {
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
            guard let channels = buffer.floatChannelData else { return nil }
            let knee: Float = 0.8
            for channel in 0..<Int(buffer.format.channelCount) {
                for frame in 0..<Int(buffer.frameLength) {
                    let value = channels[channel][frame] * gain
                    let size = abs(value)
                    channels[channel][frame] = size <= knee ? value
                        : (value < 0 ? -1 : 1) * (knee + (1 - knee) * tanh((size - knee) / (1 - knee)))
                }
            }
            // The file is complete only once the writer has gone.
            try AVAudioFile(forWriting: target, settings: buffer.format.settings).write(from: buffer)
            return try Data(contentsOf: target)
        } catch {
            return nil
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
