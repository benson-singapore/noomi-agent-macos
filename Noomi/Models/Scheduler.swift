import AppKit
import Observation

/// Keeps the reminders, notices when one is due, and has her say it.
@Observable
final class Scheduler {
    /// How many reminders may be waiting at once.
    static let limit = 50
    /// Up to this late a reminder simply goes off; later than that the user is asked first.
    private static let grace: TimeInterval = 300

    /// A reminder that came due while Noomi was closed or the Mac asleep.
    struct Overdue: Identifiable, Equatable {
        /// The task's own id.
        let id: UUID
        var title: String
        var due: Date
    }

    private struct Ring {
        var title: String
        /// Set when it is late and the user asked for it all the same.
        var due: Date?
    }

    private(set) var tasks: [ScheduledTask] = []
    /// Waiting for the user to say whether they still matter.
    private(set) var overdue: [Overdue] = []

    private weak var model: AppModel?
    @ObservationIgnored private var rings: [Ring] = []
    @ObservationIgnored private var delivering = false
    @ObservationIgnored private var lastRing = Date.distantPast
    @ObservationIgnored private let notifier = PomodoroNotifier()
    private let fileURL = AppPaths.support.appendingPathComponent("tasks.json")

    func attach(_ model: AppModel) {
        self.model = model
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            let cutoff = Date().addingTimeInterval(-30 * 86_400)
            tasks = try JSONDecoder().decode([ScheduledTask].self, from: data)
                .filter { ($0.closedAt ?? .distantFuture) > cutoff }
        } catch {
            // Keep the unreadable file instead of overwriting it on next save.
            let backup = fileURL.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    // MARK: The list

    /// Still to come, or switched off; soonest first.
    var open: [ScheduledTask] {
        tasks.filter { $0.state == .waiting || $0.state == .off }.sorted { $0.next < $1.next }
    }

    /// One-off reminders that are over; latest first.
    var closed: [ScheduledTask] {
        tasks.filter { $0.state == .done || $0.state == .missed }.sorted { $0.next > $1.next }
    }

    /// Adds a reminder, or replaces the one with the same id.
    func put(_ task: ScheduledTask) throws {
        let others = tasks.filter { $0.id != task.id }
        guard others.filter({ $0.state == .waiting }).count < Self.limit else { throw TaskError.full }
        tasks = others + [task]
        overdue.removeAll { $0.id == task.id }
        save()
        notifier.prepare()
    }

    func delete(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        overdue.removeAll { $0.id == id }
        save()
    }

    func clearClosed() {
        let ids = Set(closed.map(\.id))
        tasks.removeAll { ids.contains($0.id) }
        overdue.removeAll { ids.contains($0.id) }
        save()
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        // Whatever came due while it was off is not made up for.
        if enabled, tasks[index].next <= Date() {
            if let next = tasks[index].following(Date()) {
                tasks[index].next = next
            } else {
                tasks[index].state = .missed
                tasks[index].closedAt = Date()
                save()
                return
            }
        }
        tasks[index].state = enabled ? .waiting : .off
        save()
    }

    /// Reminders of an imported backup join the existing ones; those that are over stay behind.
    func merge(_ incoming: [ScheduledTask]) {
        let known = Set(tasks.map(\.id)), now = Date()
        for var task in incoming where !known.contains(task.id) && (task.state == .waiting || task.state == .off) {
            if task.next <= now {
                guard let next = task.following(now) else { continue }
                task.next = next
            }
            tasks.append(task)
        }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tasks) { try? data.write(to: fileURL, options: .atomic) }
    }

    // MARK: Time passing

    func tick() {
        let now = Date()
        var changed = false
        for index in tasks.indices where tasks[index].state == .waiting && tasks[index].next <= now {
            var task = tasks[index]
            var due = task.next
            // Of several missed in a row only the latest counts.
            if task.rule != .interval {
                while let later = task.following(due), later <= now { due = later }
            }
            let onTime = now.timeIntervalSince(due) < Self.grace
            if let next = task.following(now) {
                task.next = next
            } else {
                task.state = onTime ? .done : .missed
                task.closedAt = now
            }
            tasks[index] = task
            changed = true
            if onTime {
                notifier.post(title: "⏰ 定时提醒", body: task.title)
                rings.append(Ring(title: task.title))
            } else if task.rule != .interval {
                missed(task, due: due)
            }
        }
        // Written down before anything is said, so that quitting now cannot repeat it.
        if changed { save() }
        ringNext()
    }

    private func missed(_ task: ScheduledTask, due: Date) {
        overdue.removeAll { $0.id == task.id }
        overdue.append(Overdue(id: task.id, title: task.title, due: due))
        // The question is asked above her head, which cannot be seen while she is put away.
        if model?.hiddenByUser == true || model?.coveredByFullScreen == true {
            notifier.post(title: "⏰ 提醒已超时", body: "「\(task.title)」原定\(ScheduledTask.short(due))，可在 设置 → 定时任务 里查看。")
        }
    }

    // MARK: Overdue

    /// Goes off now after all.
    func run(_ id: UUID) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        let due = overdue.first { $0.id == id }?.due ?? tasks[index].next
        overdue.removeAll { $0.id == id }
        if tasks[index].rule == .once {
            tasks[index].state = .done
            tasks[index].closedAt = Date()
            save()
        }
        rings.append(Ring(title: tasks[index].title, due: due))
        ringNext()
    }

    func ignore(_ id: UUID) {
        overdue.removeAll { $0.id == id }
    }

    func ignoreAll() {
        overdue = []
    }

    // MARK: Saying it

    /// Nothing else is being said, and the last reminder has had a moment to be read.
    private func isClear(_ model: AppModel) -> Bool {
        !model.isGenerating && !model.tts.isBusy && !model.isCaptionRunning && !model.call.isActive
            && Date().timeIntervalSince(lastRing) > 8
    }

    private func ringNext() {
        guard !delivering, let model, !rings.isEmpty, isClear(model) else { return }
        let ring = rings.removeFirst()
        delivering = true
        Task {
            defer { delivering = false }
            var line = "时间到啦，提醒你：\(ring.title)。"
            if let due = ring.due {
                line = "提醒你：\(ring.title)。原定是\(ScheduledTask.short(due))，现在去做吧～"
            } else {
                let prompt = ScheduleSkill.announcement(ring.title, name: model.settings.prefs.name)
                line = Proactive.clean(await model.oneShot(prompt, timeout: 12)) ?? line
                // A conversation may have started meanwhile.
                while !isClear(model) { try? await Task.sleep(for: .seconds(1)) }
            }
            let quiet = Proactive.isQuiet(Date(), model.settings.prefs)
            if !quiet { NSSound(named: "Glass")?.play() }
            model.proactive.announce(.reminder, line, speak: model.settings.prefs.autoSpeak && !quiet)
            model.noteForModel(line, note: "定时提醒：用户之前设的提醒「\(ring.title)」到点了，你刚刚提醒了用户。")
            lastRing = Date()
        }
    }
}
