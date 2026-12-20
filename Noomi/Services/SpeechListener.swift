import AVFoundation
import Speech

/// Turns one spoken sentence from the microphone into text, on this Mac.
/// The microphone stays open while a reply is read out, so the system cancels the echo.
final class SpeechListener {
    /// How long the words have to stay unchanged before the sentence counts as finished.
    private static let pause: TimeInterval = 1.2

    private var locale = Locale(identifier: "zh-CN")
    private var finalText = ""
    private var volatileText = ""
    private var changed = Date()
    private var failure: Error?
    /// Kept for the whole call: switching voice processing on again every sentence is slow.
    private let engine = AVAudioEngine()

    private var text: String {
        (finalText + volatileText).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Asks for the microphone and downloads the language model the first time.
    func prepare() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw ServiceError(message: "没有麦克风权限。请到 系统设置 → 隐私与安全性 → 麦克风 里允许 Noomi。")
        }
        guard SpeechTranscriber.isAvailable,
              let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
        else { throw ServiceError(message: "这台 Mac 不支持本机中文语音识别。") }
        locale = supported
        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }

    /// Listens until the speaker pauses; nil when cancelled.
    /// - Parameters:
    ///   - isEcho: whether some words are the Mac's own voice coming back, and so are dropped.
    ///   - tick: called several times a second while listening.
    ///   - partial: the sentence so far; false means it does not count yet and may be noise.
    func listen(isEcho: @escaping (String) -> Bool, tick: () -> Void,
                partial: (String) -> Bool) async throws -> String? {
        finalText = ""
        volatileText = ""
        changed = Date()
        failure = nil

        let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw ServiceError(message: "语音识别没有可用的音频格式。")
        }
        let input = engine.inputNode
        if !input.isVoiceProcessingEnabled {
            // Not every device offers it; the echo check on the words still applies then.
            try? input.setVoiceProcessingEnabled(true)
        }
        if input.isVoiceProcessingEnabled {
            // Without this the system turns down every other sound, her voice included.
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let source = input.outputFormat(forBus: 0)
        // Voice processing can deliver several channels; only the first carries the cleaned voice.
        guard source.sampleRate > 0, source.channelCount > 0,
              let mono = AVAudioFormat(standardFormatWithSampleRate: source.sampleRate, channels: 1),
              let converter = AVAudioConverter(from: mono, to: format)
        else { throw ServiceError(message: "没有找到可用的麦克风。") }
        converter.primeMethod = .none

        let (stream, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let reading = Task {
            do {
                for try await result in transcriber.results {
                    let words = String(result.text.characters)
                    if isEcho(words) {
                        volatileText = ""
                        continue
                    }
                    if result.isFinal {
                        finalText += words
                        volatileText = ""
                    } else {
                        volatileText = words
                    }
                    changed = Date()
                }
            } catch {
                failure = error
            }
        }
        Self.tap(input, from: source, mono: mono, to: format, with: converter, into: feed)
        defer {
            input.removeTap(onBus: 0)
            engine.stop()
            feed.finish()
        }
        do {
            engine.prepare()
            try engine.start()
            try await analyzer.start(inputSequence: stream)

            var shown = ""
            var counts = false
            // A device change stops the engine; the next round picks up the new one.
            while !Task.isCancelled, failure == nil, engine.isRunning {
                try? await Task.sleep(for: .milliseconds(100))
                tick()
                if text != shown {
                    shown = text
                    counts = !shown.isEmpty && partial(shown)
                }
                if !text.isEmpty, Date().timeIntervalSince(changed) >= Self.pause {
                    if counts { break }
                    finalText = ""
                    volatileText = ""
                }
            }

            if Task.isCancelled {
                await analyzer.cancelAndFinishNow()
                reading.cancel()
                return nil
            }
            if let failure { throw failure }
            input.removeTap(onBus: 0)
            engine.stop()
            feed.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            await reading.value
            if let failure { throw failure }
            return text
        } catch {
            await analyzer.cancelAndFinishNow()
            reading.cancel()
            throw error
        }
    }

    /// Kept off the main actor: the block runs on the audio thread.
    nonisolated private static func tap(_ input: AVAudioInputNode, from source: AVAudioFormat, mono: AVAudioFormat,
                                        to target: AVAudioFormat, with converter: AVAudioConverter,
                                        into feed: AsyncStream<AnalyzerInput>.Continuation) {
        input.installTap(onBus: 0, bufferSize: 4096, format: source) { buffer, _ in
            guard let channels = buffer.floatChannelData,
                  let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
                  let copy = first.floatChannelData else { return }
            first.frameLength = buffer.frameLength
            // Interleaved samples sit side by side, so the first channel is every `stride`th one.
            for frame in 0..<Int(buffer.frameLength) {
                copy[0][frame] = channels[0][frame * buffer.stride]
            }
            let ratio = target.sampleRate / source.sampleRate
            let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 16
            guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var used = false
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if used {
                    status.pointee = .noDataNow
                    return nil
                }
                used = true
                status.pointee = .haveData
                return first
            }
            if error == nil, output.frameLength > 0 {
                feed.yield(AnalyzerInput(buffer: output))
            }
        }
    }
}
