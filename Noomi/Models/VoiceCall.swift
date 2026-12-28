import Foundation
import Observation

/// A spoken conversation: the microphone stays open, and talking over a reply cuts it off.
@Observable
final class VoiceCall {
    enum Phase { case preparing, listening, thinking, speaking }

    /// Nil when there is no call.
    private(set) var phase: Phase?
    /// What has been heard of the current sentence.
    private(set) var heard = ""

    /// When the call got through; nil while it is still being set up.
    private(set) var startedAt: Date?

    var isActive: Bool { phase != nil }

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// What was last read out, to recognise it if the microphone picks it up.
    @ObservationIgnored private var spoken = ""
    @ObservationIgnored private var spokenAt = Date.distantPast

    func attach(_ model: AppModel) {
        self.model = model
    }

    func toggle() {
        isActive ? end() : start()
    }

    func start() {
        guard !isActive else { return }
        phase = .preparing
        heard = ""
        startedAt = nil
        // It may have people talking in it.
        model?.tts.leaveScene()
        task = Task { await run() }
    }

    func end() {
        guard isActive else { return }
        task?.cancel()
        task = nil
        phase = nil
        heard = ""
        startedAt = nil
        model?.stop()
    }

    /// Cuts the reply short so the user can talk.
    func interrupt() {
        if phase == .thinking || phase == .speaking { model?.stop() }
    }

    private func run() async {
        let listener = SpeechListener()
        do {
            try await listener.prepare()
            // Hung up while the language model was downloading.
            try Task.checkCancellation()
            startedAt = Date()
            while true {
                try Task.checkCancellation()
                guard let model else { return }
                follow(model)
                let text = try await listener.listen(
                    isEcho: { [weak self] in self?.isEcho($0) ?? false },
                    tick: { follow(model) },
                    partial: { words in
                        if isBusy(model) {
                            // A lone syllable is more likely a cough or a leftover of her voice.
                            guard Self.letters(words).count >= 2 else { return false }
                            model.stop()
                            set(.listening)
                        }
                        heard = words
                        return true
                    })
                try Task.checkCancellation()
                guard let text, !text.isEmpty else {
                    // The microphone went away; do not spin while it comes back.
                    try await Task.sleep(for: .milliseconds(300))
                    continue
                }
                heard = text
                set(.thinking)
                model.send(text)
            }
        } catch {
            // Hanging up cancels the task; that is not a failure.
            if Task.isCancelled { return }
            end()
            model?.say("通话结束了：\(error.localizedDescription)")
        }
    }

    private func isBusy(_ model: AppModel) -> Bool {
        model.isGenerating || model.tts.isBusy
    }

    /// Keeps the phase, and the record of what is being said, in step with the reply.
    private func follow(_ model: AppModel) {
        guard isActive, task?.isCancelled == false else { return }
        if model.tts.isBusy {
            spoken = Self.letters((model.bubble?.text ?? "") + (model.tts.speakingText ?? ""))
            spokenAt = Date()
        }
        if isBusy(model) {
            set(model.tts.isSpeaking ? .speaking : .thinking)
        } else if phase != .listening {
            heard = ""
            set(.listening)
        }
    }

    /// Whether most of these words were just read out. Compared in pairs of characters,
    /// because recognising her voice rarely gives back exactly what was written.
    private func isEcho(_ words: String) -> Bool {
        guard Date().timeIntervalSince(spokenAt) < 1.5 else { return false }
        let characters = Array(Self.letters(words))
        guard characters.count > 1 else { return spoken.contains(String(characters)) }
        let pairs = (1..<characters.count).map { String(characters[$0 - 1...$0]) }
        return pairs.filter { spoken.contains($0) }.count * 2 > pairs.count
    }

    private static func letters(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private func set(_ next: Phase) {
        if phase != next { phase = next }
    }
}
