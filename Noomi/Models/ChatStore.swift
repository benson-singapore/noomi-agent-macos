import Foundation
import Observation

struct ChatMessage: Codable, Identifiable, Equatable {
    enum Role: String, Codable { case user, assistant }
    var id = UUID()
    var role: Role
    var text: String
    var date = Date()
    /// Pictures and clips that came with a reply; their text is not part of `text`.
    var media: [MediaItem]?
    /// Something the model should know about this message that the user does not see.
    var note: String?
}

struct ChatSession: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = "新会话"
    var createdAt = Date()
    var updatedAt = Date()
    var messages: [ChatMessage] = []
    /// The older part in brief, and the last message it covers; see `ContextCompressor`.
    var summary: String?
    var summarizedThrough: UUID?

    var remoteID: String { "noomi-" + id.uuidString.lowercased() }
}

@Observable
final class ChatStore {
    private(set) var sessions: [ChatSession] = []
    var currentID: UUID

    private let fileURL = AppPaths.support.appendingPathComponent("chats.json")

    init() {
        var loaded: [ChatSession] = []
        if let data = try? Data(contentsOf: fileURL) {
            do {
                loaded = try JSONDecoder().decode([ChatSession].self, from: data)
            } catch {
                // Keep the unreadable file instead of overwriting it on next save.
                let backup = fileURL.appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970))")
                try? FileManager.default.moveItem(at: fileURL, to: backup)
            }
        }
        if loaded.isEmpty { loaded = [ChatSession()] }
        loaded.sort { $0.updatedAt > $1.updatedAt }
        currentID = loaded[0].id
        sessions = loaded
    }

    var current: ChatSession {
        sessions.first { $0.id == currentID } ?? sessions[0]
    }

    func newSession() {
        if let empty = sessions.first(where: { $0.messages.isEmpty }) {
            currentID = empty.id
            return
        }
        let session = ChatSession()
        sessions.insert(session, at: 0)
        currentID = session.id
        save()
    }

    /// Appends, or slots a reply in right after the question it answers.
    func append(_ message: ChatMessage, to sessionID: UUID, after questionID: UUID? = nil) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        let messages = sessions[index].messages
        let position = messages.firstIndex { $0.id == questionID }.map { $0 + 1 } ?? messages.count
        sessions[index].messages.insert(message, at: position)
        sessions[index].updatedAt = Date()
        if sessions[index].title == "新会话", message.role == .user {
            sessions[index].title = message.text.isEmpty ? "图片对话" : String(message.text.prefix(24))
        }
        sessions.insert(sessions.remove(at: index), at: 0)
        save()
    }

    /// False when the conversation has been deleted in the meantime.
    func setSummary(_ summary: String, through messageID: UUID, of sessionID: UUID) -> Bool {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }),
              sessions[index].messages.contains(where: { $0.id == messageID }) else { return false }
        sessions[index].summary = summary
        sessions[index].summarizedThrough = messageID
        save()
        return true
    }

    func add(_ session: ChatSession) {
        sessions.append(session)
        sessions.sort { $0.updatedAt > $1.updatedAt }
        save()
    }

    /// Recorded files are not part of a backup, so messages lose their attachments in it.
    var exportable: [ChatSession] {
        sessions.map { session in
            var copy = session
            copy.messages = copy.messages.map { message in
                var message = message
                message.media = nil
                return message
            }
            return copy
        }
    }

    func delete(_ sessionID: UUID) {
        sessions.removeAll { $0.id == sessionID }
        if sessions.isEmpty { sessions = [ChatSession()] }
        if !sessions.contains(where: { $0.id == currentID }) { currentID = sessions[0].id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(sessions) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

enum AppPaths {
    static let support: URL = {
        let url = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Noomi", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
}
