import AppKit
import Observation

/// Decides when Noomi comes to find you, writes what she says, and runs the life of the card on the island.
@Observable
final class Proactive {
    /// How long an unanswered card stays up.
    static let stay = 120
    /// How long the card lingers after it has been read out.
    static let afterReading = 2

    private(set) var current: Nudge?
    /// The user tapped the card; it follows the voice until it ends.
    private(set) var reading = false
    /// Something is being written right now.
    private(set) var writing = false
    private(set) var secondsLeft = Proactive.stay
    var isHovering = false

    private weak var model: AppModel?
    private let launched = Date()
    private var lastNudge = Date()
    private var lastByKind: [NudgeKind: Date] = [:]
    private var activeSince: Date?
    private var day = Calendar.current.startOfDay(for: Date())
    private var todayCount = 0
    private var lastKind: NudgeKind?
    private var task: Task<Void, Never>?
    private var readStarted = false
    /// Seconds a reading card has waited for the voice to start.
    private var readWait = 0

    func attach(_ model: AppModel) {
        self.model = model
    }

    // MARK: Schedule

    func tick() {
        guard let model else { return }
        let prefs = model.settings.prefs
        let now = Date()
        trackPresence(now)

        if current != nil {
            tickCard(model)
            return
        }
        guard prefs.proactive, !writing, !model.isOccupied else { return }
        // Someone must be there to see it.
        guard Self.secondsSinceInput() < 300 else { return }
        if now >= day.addingTimeInterval(86_400) {
            day = Calendar.current.startOfDay(for: now)
            todayCount = 0
        }
        let quietMinutes = Int(now.timeIntervalSince(model.lastInteraction) / 60)
        let threshold = Int(prefs.proactiveMinutes)
        guard quietMinutes >= threshold, todayCount < 10, !Self.isQuiet(now, prefs),
              now.timeIntervalSince(lastNudge) >= Double(max(threshold, 20)) * 60
        else { return }
        trigger(pick(now: now, quietMinutes: quietMinutes, prefs: prefs), quietMinutes: quietMinutes)
    }

    private func trackPresence(_ now: Date) {
        if Self.secondsSinceInput() >= 300 {
            activeSince = nil
        } else if activeSince == nil {
            activeSince = now
        }
    }

    static func secondsSinceInput() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    static func isQuiet(_ now: Date, _ prefs: Preferences) -> Bool {
        let hour = Calendar.current.component(.hour, from: now)
        let (from, to) = (prefs.quietFrom, prefs.quietTo)
        if from == to { return false }
        return from < to ? (from..<to).contains(hour) : (hour >= from || hour < to)
    }

    /// A weighted draw among what makes sense right now.
    func pick(now: Date, quietMinutes: Int, prefs: Preferences) -> NudgeKind {
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: now)
        let minutes = hour * 60 + calendar.component(.minute, from: now)
        let weekday = !calendar.isDateInWeekend(now)
        let sitting = activeSince.map { now.timeIntervalSince($0) / 60 } ?? 0

        func due(_ kind: NudgeKind, every hours: Double) -> Bool {
            guard let last = lastByKind[kind] else { return true }
            return now.timeIntervalSince(last) >= hours * 3600
        }
        var options: [(NudgeKind, Double)] = []
        if (7..<10).contains(hour), due(.morning, every: 20) { options.append((.morning, 8)) }
        if (690..<810).contains(minutes), due(.lunch, every: 20) { options.append((.lunch, 8)) }
        if (22..<23).contains(hour), due(.night, every: 20) { options.append((.night, 6)) }
        if sitting >= 55, due(.move, every: 1) { options.append((.move, 6)) }
        if (8..<22).contains(hour), due(.water, every: 1.5) { options.append((.water, 3)) }
        if (9..<22).contains(hour), due(.study, every: 3) { options.append((.study, weekday ? 2 : 0.8)) }
        if (9..<22).contains(hour), due(.fun, every: 20) { options.append((.fun, 2)) }
        if quietMinutes >= 90, due(.checkin, every: 2) { options.append((.checkin, 2)) }
        if quietMinutes >= 120, due(.miss, every: 3) { options.append((.miss, 1.5)) }

        let off = Set(prefs.proactiveOff)
        options = options.filter { !off.contains($0.0.rawValue) && $0.0 != lastKind }
        if options.isEmpty {
            let fallback = [NudgeKind.checkin, .miss, .water].filter { !off.contains($0.rawValue) && $0 != lastKind }
            return fallback.randomElement() ?? .checkin
        }
        var roll = Double.random(in: 0..<options.reduce(0) { $0 + $1.1 })
        for (kind, weight) in options {
            roll -= weight
            if roll < 0 { return kind }
        }
        return options[0].0
    }

    // MARK: A card on the island

    /// Starts writing what she will say; the card appears when it is ready.
    func trigger(_ kind: NudgeKind, quietMinutes: Int? = nil) {
        guard let model, current == nil, !writing else { return }
        writing = true
        task = Task { [weak self] in
            let quiet = quietMinutes ?? Int(Date().timeIntervalSince(model.lastInteraction) / 60)
            var text: String?
            if model.settings.prefs.proactiveUseLLM {
                let prompt = NudgePrompt.make(kind, name: model.settings.prefs.name, now: Date(), quietMinutes: quiet)
                text = await model.oneShot(prompt)
            }
            guard let self, !Task.isCancelled else { return }
            writing = false
            let line = Self.clean(text) ?? kind.lines.randomElement()!
            present(Nudge(kind: kind, text: line))
        }
    }

    /// A card that appears at once and, unless told otherwise, is read out in her voice.
    func announce(_ kind: NudgeKind, _ text: String, speak: Bool) {
        guard let model else { return }
        task?.cancel()
        writing = false
        if reading { model.tts.stop() }
        present(Nudge(kind: kind, text: text), record: false)
        guard speak else { return }
        reading = true
        readStarted = false
        readWait = 0
        model.speakNow(text)
    }

    private func present(_ nudge: Nudge, record: Bool = true) {
        guard let model else { return }
        let now = Date()
        lastNudge = now
        lastByKind[nudge.kind] = now
        lastKind = nudge.kind
        todayCount += 1
        secondsLeft = Self.stay
        reading = false
        readStarted = false
        current = nudge
        // So that answering her carries on from what she just said.
        if record { model.chats.append(ChatMessage(role: .assistant, text: nudge.text), to: model.chats.currentID) }
        // The words appear above her avatar, silently; the island only says she is here.
        model.say(nudge.text)
    }

    static func clean(_ text: String?) -> String? {
        guard var line = text?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty else { return nil }
        let quotes = CharacterSet(charactersIn: "\"“”「」'")
        line = line.trimmingCharacters(in: quotes).trimmingCharacters(in: .whitespacesAndNewlines)
        // A rambling answer is not what was asked for.
        return line.isEmpty || line.count > 120 ? nil : line
    }

    private func tickCard(_ model: AppModel) {
        if reading {
            // The card follows the voice, then lets go a little later.
            if model.tts.isBusy {
                readStarted = true
                secondsLeft = Self.afterReading
            } else if readStarted {
                secondsLeft -= 1
                if secondsLeft <= 0 { dismiss() }
            } else {
                // The voice never came (an error, or it is switched off): do not hang there.
                readWait += 1
                if readWait > 25 { dismiss() }
            }
            return
        }
        if isHovering { secondsLeft = max(secondsLeft, 15); return }
        secondsLeft -= 1
        if secondsLeft <= 0 { dismiss() }
    }

    /// Tapping the card reads it out, with the words following the voice above her avatar.
    /// Tapping again while it is being read sends her away.
    func tap() {
        guard let model, let nudge = current else { return }
        if reading {
            dismiss()
            return
        }
        model.touch()
        reading = true
        readStarted = false
        model.readAloud(nudge.text)
    }

    func dismiss() {
        task?.cancel()
        writing = false
        if reading { model?.tts.stop() }
        current = nil
        reading = false
        isHovering = false
    }
}

