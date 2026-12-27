import Foundation
import Observation

/// One thing worth knowing about the user in every later conversation.
struct Memory: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        case profile, preference, event
        var title: String {
            switch self {
            case .profile: "画像"
            case .preference: "偏好"
            case .event: "事情"
            }
        }
    }

    /// Short, as in `m12`, so that the model can name the one it wants changed. Never given out twice.
    var id: String
    var type: Kind
    var text: String
    /// The last day an event matters, as `yyyy-MM-dd`, which also sorts by date.
    var until: String?
    /// The message it was learned from.
    var source: UUID?
    /// The messages behind the entries that were merged into this one.
    var merged: [UUID]?
    /// Written or changed by the user, so nothing touches it unasked.
    var edited = false
    var createdAt = Date()
    var updatedAt = Date()
    /// When it last went along with a question.
    var usedAt = Date()

    var sources: [UUID] { (source.map { [$0] } ?? []) + (merged ?? []) }
}

/// What Noomi remembers across conversations, whichever model is answering.
@Observable
final class MemoryStore {
    /// Characters in all, and in one entry.
    static let limit = 3_000
    static let entryLimit = 100
    /// From here on the entries are tidied up, before room runs out.
    private static let tidyFrom = 2_400
    static let tidyTo = 1_800
    /// How many events go along with a question.
    private static let eventsSent = 8

    enum Change {
        case added(Memory), updated(Memory), deleted(Memory)
        /// There was no room, and nothing that may be dropped.
        case full
    }

    private struct File: Codable {
        var next = 1
        var entries: [Memory] = []
        /// Messages whose content was taken back or has been superseded: not to be learned from again.
        var forgotten: [UUID] = []
        /// The entries as they were before they were last tidied up, when that was, and what was left.
        var previous: [Memory]?
        var tidiedAt: Date?
        var tidiedSize: Int?
    }

    private var file = File()
    var forgotten: Set<UUID> { Set(file.forgotten) }
    var entries: [Memory] { file.entries }
    var size: Int { file.entries.reduce(0) { $0 + $1.text.count } }
    private let fileURL = AppPaths.support.appendingPathComponent("memory.json")

    init() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            file = try JSONDecoder().decode(File.self, from: data)
        } catch {
            // Keep the unreadable file instead of overwriting it on next save.
            let backup = fileURL.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    // MARK: Going along with a question

    /// The entries the model gets to see: all about the user, and the events that matter most just now.
    func recall(for question: String, now: Date = Date()) -> [Memory] {
        dropExpired(now: now)
        let events = MemoryRecall.events(file.entries.filter { $0.type == .event }, for: question, today: Self.day(now),
                                         soon: Self.day(now.addingTimeInterval(7 * 86_400)), limit: Self.eventsSent)
        if !events.touched.isEmpty {
            for index in file.entries.indices where events.touched.contains(file.entries[index].id) {
                file.entries[index].usedAt = now
            }
            save()
        }
        return file.entries.filter { $0.type == .profile } + file.entries.filter { $0.type == .preference } + events.chosen
    }

    func dropExpired(now: Date = Date()) {
        let today = Self.day(now)
        let kept = file.entries.filter { ($0.until ?? today) >= today }
        guard kept.count < file.entries.count else { return }
        file.entries = kept
        save()
    }

    // MARK: By hand

    /// Stores what the user wrote; an empty id makes a new entry. False when there is no room.
    func write(_ entry: Memory, now: Date = Date()) -> Bool {
        var entry = entry
        let isNew = entry.id.isEmpty
        if isNew {
            entry.id = "m\(file.next)"
            entry.createdAt = now
        }
        let sources = entry.sources
        entry.source = nil
        entry.merged = nil
        entry.edited = true
        entry.updatedAt = now
        entry.usedAt = now
        guard put(entry) else { return false }
        if isNew { file.next += 1 }
        sources.forEach(neverAgain)
        save()
        return true
    }

    func delete(_ id: String) {
        remove(id)
        save()
    }

    func clear() {
        file.entries.flatMap(\.sources).forEach(neverAgain)
        file.entries = []
        file.previous = nil
        save()
    }

    /// Entries of an imported backup join the existing ones, as far as there is room; none gives way.
    func merge(_ incoming: [Memory], now: Date = Date()) {
        let today = Self.day(now)
        for var entry in incoming where (entry.until ?? today) >= today {
            guard !file.entries.contains(where: { $0.type == entry.type && Self.key($0.text) == Self.key(entry.text) }),
                  size + entry.text.count <= Self.limit else { continue }
            // The other Mac counted its own.
            entry.id = "m\(file.next)"
            file.next += 1
            file.entries.append(entry)
        }
        save()
    }

    // MARK: Learning

    /// Carries out what the model asked for in its reply to `question`; see `MemorySkill`.
    /// Anything malformed, or not backed by the user's own words, is ignored.
    func apply(_ requests: [String], from question: ChatMessage, now: Date = Date()) -> [Change] {
        dropExpired(now: now)
        let changes = requests.prefix(MemorySkill.limit).compactMap { change($0, from: question, now: now) }
        if !changes.isEmpty { save() }
        return changes
    }

    /// Adds what was missed at the time, from messages that are being condensed. Only ever adds: what is
    /// known by now may be newer than what was said then.
    func catchUp(_ requests: [String], from messages: [ChatMessage], now: Date = Date()) {
        let candidates = messages.filter { $0.role == .user && !file.forgotten.contains($0.id) }
        for request in requests.prefix(MemorySkill.catchUpLimit) {
            guard let json = Self.object(request), (json["op"] as? String)?.lowercased() == "add",
                  let quote = json["quote"] as? String, let text = json["text"] as? String,
                  !file.entries.contains(where: { Self.key($0.text) == Self.key(text) }),
                  let message = candidates.last(where: { Self.isBacked(quote, by: $0.text) }) else { continue }
            _ = change(request, from: message, now: now)
        }
        save()
    }

    private static func object(_ reply: String) -> [String: Any]? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(reply[start...end].utf8))) as? [String: Any]
    }

    private func change(_ request: String, from question: ChatMessage, now: Date) -> Change? {
        guard let json = Self.object(request), let quote = json["quote"] as? String, Self.isBacked(quote, by: question.text) else { return nil }
        let text = (json["text"] as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let until = (json["until"] as? String).flatMap(Self.validDay)
        let today = Self.day(now)

        switch (json["op"] as? String)?.lowercased() {
        case "add":
            guard !text.isEmpty, let kind = (json["type"] as? String).flatMap({ Memory.Kind(rawValue: $0.lowercased()) }),
                  (until ?? today) >= today else { return nil }
            var entry = Memory(id: "m\(file.next)", type: kind, text: String(text.prefix(Self.entryLimit)),
                               until: kind == .event ? until : nil, source: question.id,
                               createdAt: now, updatedAt: now, usedAt: now)
            // Known word for word already. Anything less alike may well be about somebody or something else.
            if let known = file.entries.first(where: { $0.type == kind && Self.key($0.text) == Self.key(entry.text) }) {
                guard kind == .event, let until, until != known.until, mayChange(known, asked: question.text) else { return nil }
                entry = known
                entry.until = until
                entry.updatedAt = now
                return put(entry) ? .updated(entry) : .full
            }
            guard put(entry) else { return .full }
            file.next += 1
            return .added(entry)

        case "update":
            guard !text.isEmpty, var entry = entry(json["id"]), mayChange(entry, asked: question.text) else { return nil }
            entry.sources.forEach(neverAgain)
            entry.merged = nil
            entry.text = String(text.prefix(Self.entryLimit))
            if entry.type == .event, let until { entry.until = until }
            entry.source = question.id
            entry.updatedAt = now
            return put(entry) ? .updated(entry) : .full

        case "delete":
            guard let entry = entry(json["id"]), mayChange(entry, asked: question.text) else { return nil }
            // "Forget that I don't eat coriander" says it once more.
            neverAgain(question.id)
            remove(entry.id)
            return .deleted(entry)

        default:
            return nil
        }
    }

    private func entry(_ id: Any?) -> Memory? {
        guard let id = (id as? String)?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
        return file.entries.first { $0.id == id }
    }

    /// The user's own wording only gives way when the user says so.
    private func mayChange(_ entry: Memory, asked text: String) -> Bool {
        !entry.edited || ["记住", "记一下", "记下", "别记", "不要记", "忘", "改", "删"].contains { text.contains($0) }
    }

    /// Stores an entry, new or changed. When that takes too much room, the event that has gone unused
    /// the longest makes way, then the preference that is oldest. False if that is still not enough.
    private func put(_ entry: Memory) -> Bool {
        var others = file.entries.filter { $0.id != entry.id }
        var size = others.reduce(entry.text.count) { $0 + $1.text.count }
        while size > Self.limit {
            let spare = others.filter { !$0.edited }
            guard let victim = spare.filter({ $0.type == .event }).min(by: { $0.usedAt < $1.usedAt })
                ?? spare.filter({ $0.type == .preference }).min(by: { $0.updatedAt < $1.updatedAt }) else { return false }
            others.removeAll { $0.id == victim.id }
            size -= victim.text.count
        }
        if let index = others.firstIndex(where: { $0.createdAt > entry.createdAt }) {
            others.insert(entry, at: index)
        } else {
            others.append(entry)
        }
        file.entries = others
        return true
    }

    private func remove(_ id: String) {
        guard let entry = file.entries.first(where: { $0.id == id }) else { return }
        entry.sources.forEach(neverAgain)
        file.entries.removeAll { $0.id == id }
        // Going back to before the last tidying must not bring it back either.
        file.previous?.removeAll { $0.id == id || !Set($0.sources).isDisjoint(with: entry.sources) }
    }

    private func neverAgain(_ message: UUID) {
        guard !file.forgotten.contains(message) else { return }
        file.forgotten = (file.forgotten + [message]).suffix(200)
    }

    // MARK: Tidying up

    /// True once it is getting full, and again only after it has grown noticeably since the last time.
    var needsTidying: Bool {
        size >= Self.tidyFrom && size >= (file.tidiedSize ?? 0) + 200 && file.entries.contains { !$0.edited }
    }

    var canRestore: Bool { file.previous != nil }

    /// Merges and drops what the model picked out of `seen`; see `MemorySkill.tidying`. All or nothing.
    /// Entries that have changed since it was asked, or that the user wrote, stay as they are.
    func tidy(_ reply: String, seen: [Memory], now: Date = Date()) throws {
        guard let json = Self.object(reply), json["merge"] != nil || json["delete"] != nil else {
            throw ServiceError(message: "模型没有返回整理结果")
        }
        let known = Dictionary(uniqueKeysWithValues: seen.map { ($0.id, $0.updatedAt) })
        var free = Dictionary(uniqueKeysWithValues: file.entries
            .filter { !$0.edited && known[$0.id] == $0.updatedAt }.map { ($0.id, $0) })
        var result = file.entries

        for item in json["merge"] as? [[String: Any]] ?? [] {
            let ids = item["ids"] as? [String] ?? []
            let parts = ids.compactMap { free[$0] }
            let text = (item["text"] as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard let first = parts.first, parts.count == Set(ids).count, parts.count == ids.count,
                  parts.allSatisfy({ $0.type == first.type }), !text.isEmpty, text.count <= Self.entryLimit,
                  text.count <= parts.reduce(0, { $0 + $1.text.count }) else { continue }
            var entry = first
            entry.text = text
            entry.until = parts.contains { $0.until == nil } ? nil : parts.compactMap(\.until).max()
            entry.merged = Array(parts.flatMap(\.sources).filter { $0 != entry.source })
            entry.updatedAt = parts.map(\.updatedAt).max() ?? now
            entry.usedAt = parts.map(\.usedAt).max() ?? now
            ids.forEach { free[$0] = nil }
            result = result.compactMap { $0.id == entry.id ? entry : ids.contains($0.id) ? nil : $0 }
        }
        for id in json["delete"] as? [String] ?? [] {
            // Who the user is never goes on its own.
            guard let entry = free[id], entry.type != .profile else { continue }
            result.removeAll { $0.id == id }
        }

        // Losing this much is a misunderstanding, not a tidy-up.
        let left = result.reduce(0) { $0 + $1.text.count }
        guard left * 5 >= size * 2 else { throw ServiceError(message: "整理删得太多，没有采用") }
        if result != file.entries {
            file.previous = file.entries
            file.tidiedAt = now
            file.entries = result
        }
        file.tidiedSize = left
        save()
    }

    /// Back to before the last tidying. What was learned or changed since then stays.
    func restore() {
        guard let previous = file.previous, let tidiedAt = file.tidiedAt else { return }
        let newer = file.entries.filter { $0.updatedAt > tidiedAt }
        let ids = Set(newer.map(\.id))
        file.entries = (previous.filter { !ids.contains($0.id) } + newer).sorted { $0.createdAt < $1.createdAt }
        file.previous = nil
        // Not straight back to tidying.
        file.tidiedSize = size
        dropExpired()
        save()
    }

    // MARK: Checking

    private static func letters(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func isBacked(_ quote: String, by text: String) -> Bool {
        let quote = letters(quote)
        return quote.count >= 2 && letters(text).contains(quote)
    }

    /// "用户不吃香菜" and "不吃香菜。" are the same thing.
    private static func key(_ text: String) -> String {
        let plain = letters(text)
        return plain.hasPrefix("用户") ? String(plain.dropFirst(2)) : plain
    }

    static func day(_ date: Date) -> String {
        ScheduledTask.formatter("yyyy-MM-dd", locale: "en_US_POSIX").string(from: date)
    }

    static func date(_ day: String) -> Date? {
        ScheduledTask.formatter("yyyy-MM-dd", locale: "en_US_POSIX").date(from: day.trimmingCharacters(in: .whitespaces))
    }

    /// Written out again, so that "2026-1-5" sorts like the rest.
    private static func validDay(_ text: String) -> String? {
        date(text).map(day)
    }

    private func save() {
        if size < Self.tidyFrom { file.tidiedSize = nil }
        if let data = try? JSONEncoder().encode(file) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}
