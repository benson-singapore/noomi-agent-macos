import CommonCrypto
import CryptoKit
import Foundation

/// Everything that makes this Mac's Noomi yours, in one password-protected file, so a second Mac
/// can be set up with a single import.
struct SettingsBundle: Codable {
    var version = 1
    var exportedAt = Date()
    var prefs: Preferences
    var llmAPIKey: String
    var ttsAPIKey: String
    var looksAPIKey: String
    var webPanels: [WebPanelEntry]
    /// Only when asked for.
    var chats: [ChatSession]?
    /// Missing in backups from before there were reminders.
    var tasks: [ScheduledTask]?
    /// Missing in backups from before anything was remembered.
    var memories: [Memory]?
}

enum BackupError: LocalizedError {
    case weakPassword, wrongPassword, notABackup, newerVersion

    var errorDescription: String? {
        switch self {
        case .weakPassword: "密码至少 6 个字符。"
        case .wrongPassword: "密码不对，或者文件已损坏。"
        case .notABackup: "这不是 Noomi 的配置文件。"
        case .newerVersion: "这个文件来自更新版本的 Noomi，请先升级这台电脑上的 Noomi。"
        }
    }
}

/// The file on disk: the bundle sealed with AES-GCM under a key stretched from the password.
enum SettingsBackup {
    private struct Envelope: Codable {
        var noomi = 1
        var kdf = "pbkdf2-sha256"
        var iterations: Int
        var salt: Data
        var sealed: Data
    }

    private static let iterations = 310_000

    static func seal(_ bundle: SettingsBundle, password: String) throws -> Data {
        guard password.count >= 6 else { throw BackupError.weakPassword }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plain = try encoder.encode(bundle)
        var salt = Data(count: 16)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        let key = derive(password, salt: salt, iterations: iterations)
        let box = try AES.GCM.seal(plain, using: key)
        let envelope = Envelope(iterations: iterations, salt: salt, sealed: box.combined!)
        let out = JSONEncoder()
        out.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try out.encode(envelope)
    }

    static func open(_ data: Data, password: String) throws -> SettingsBundle {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data), envelope.noomi >= 1
        else { throw BackupError.notABackup }
        guard envelope.noomi == 1, envelope.kdf == "pbkdf2-sha256",
              (1...5_000_000).contains(envelope.iterations) else { throw BackupError.newerVersion }
        let key = derive(password, salt: envelope.salt, iterations: envelope.iterations)
        guard let box = try? AES.GCM.SealedBox(combined: envelope.sealed),
              let plain = try? AES.GCM.open(box, using: key)
        else { throw BackupError.wrongPassword }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let bundle = try? decoder.decode(SettingsBundle.self, from: plain) else { throw BackupError.notABackup }
        guard bundle.version == 1 else { throw BackupError.newerVersion }
        return bundle
    }

    private static func derive(_ password: String, salt: Data, iterations: Int) -> SymmetricKey {
        var key = [UInt8](repeating: 0, count: 32)
        let passwordBytes = Array(password.utf8)
        _ = salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), passwordBytes.map(Int8.init(bitPattern:)), passwordBytes.count,
                                 saltBytes.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &key, key.count)
        }
        return SymmetricKey(data: key)
    }
}

extension AppSettings {
    func makeBundle(chats: [ChatSession]?, tasks: [ScheduledTask], memories: [Memory]) -> SettingsBundle {
        SettingsBundle(prefs: prefs, llmAPIKey: llmAPIKey, ttsAPIKey: ttsAPIKey, looksAPIKey: looksAPIKey,
                       webPanels: webPanels, chats: chats, tasks: tasks, memories: memories)
    }

    /// Takes over everything in a bundle.
    func apply(_ bundle: SettingsBundle) {
        var imported = bundle.prefs
        imported.adoptDailyLooks()
        prefs = imported
        llmAPIKey = bundle.llmAPIKey
        ttsAPIKey = bundle.ttsAPIKey
        looksAPIKey = bundle.looksAPIKey
        webPanels = bundle.webPanels
        saveWebPanels()
    }
}

extension ChatStore {
    /// Sessions of an imported backup join the existing ones; none is overwritten.
    func merge(_ incoming: [ChatSession]) {
        let known = Set(sessions.map(\.id))
        for session in incoming where !known.contains(session.id) { add(session) }
    }
}
