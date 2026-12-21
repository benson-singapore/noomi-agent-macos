import CommonCrypto
import CryptoKit
import Foundation
import SQLite3
import WebKit

/// Copies sign-in cookies from Chrome into the web panels' own storage, once, when asked.
/// Only the sites Noomi opens are read. Nothing is kept anywhere else.
enum ChromeCookies {
    enum Failure: LocalizedError {
        case missing, keychain, decrypt
        /// The system's privacy protection: only a file the user picks is let through.
        case blocked(URL)
        /// With what the system said, so a failure can be told apart from another.
        case database(String)

        var errorDescription: String? {
            switch self {
            case .blocked: "系统不让 Noomi 自己读 Chrome 的数据，需要你选一下 Cookies 文件。"
            case .missing: "没有找到 Chrome 的登录数据，请确认本机装了 Google Chrome 并登录过。"
            case .keychain: "没有拿到钥匙串里的 Chrome Safe Storage。弹出询问时请点“允许”。"
            case .database(let detail): "读不了 Chrome 的 Cookie 文件：\(detail)"
            case .decrypt: "Cookie 解不开，可能是 Chrome 改了加密方式。"
            }
        }
    }

    /// Music and video sign in through these, on whichever of their subdomains.
    private static let mediaDomains = ["youtube.com", "google.com"]

    /// The cookies of the Chrome profile used last. The app may read this one folder outside its
    /// sandbox; the sandbox's own home is not the user's.
    private static func cookieFile() throws -> URL {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { throw Failure.missing }
        let chrome = URL(filePath: String(cString: home)).appending(path: "Library/Application Support/Google/Chrome")
        let state = (try? Data(contentsOf: chrome.appending(path: "Local State")))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let used = (state?["profile"] as? [String: Any])?["last_used"] as? String
        let file = chrome.appending(path: used ?? "Default").appending(path: "Cookies")
        guard FileManager.default.fileExists(atPath: file.path) else { throw Failure.missing }
        return file
    }

    private static let bookmarkKey = "chromeCookiesBookmark"

    /// The file the user picked before, if it is still the one to read.
    private static func remembered(for file: URL) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
              url.path == file.path
        else { return nil }
        return url
    }

    private static func remember(_ url: URL) {
        let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    /// Returns how many cookies were written. `hosts` are the addresses of the user's own pages.
    /// Without a `picked` file, the one chosen earlier is used; if there is none, `Failure.blocked` asks for it.
    @MainActor
    static func importCookies(from picked: URL? = nil, hosts: [String]) async throws -> Int {
        let standard = try cookieFile()
        let file = picked ?? remembered(for: standard) ?? standard
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        // Off the main thread: the Keychain question blocks until it is answered.
        let cookies: [HTTPCookie]
        do {
            cookies = try await Task.detached { try read(file, hosts: hosts) }.value
        } catch Failure.blocked(let denied) {
            // A stale pick is dropped so the next try asks afresh.
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            throw Failure.blocked(denied)
        }
        if picked != nil { remember(file) }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in cookies { await store.setCookie(cookie) }
        return cookies.count
    }

    /// Signs the panels out of the same sites.
    @MainActor
    static func clear(hosts: [String]) async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types).filter { record in
            let name = record.displayName
            return mediaDomains.contains(name) || hosts.contains { $0 == name || $0.hasSuffix("." + name) }
        }
        await store.removeData(ofTypes: types, for: records)
    }

    /// Whether a cookie set for `domain` belongs to a site Noomi opens.
    private static func wanted(_ domain: String, hosts: [String]) -> Bool {
        let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return mediaDomains.contains { bare == $0 || bare.hasSuffix("." + $0) }
            || hosts.contains { $0 == bare || (domain.hasPrefix(".") && $0.hasSuffix(domain)) }
    }

    nonisolated private static func read(_ file: URL, hosts: [String]) throws -> [HTTPCookie] {
        // Read a copy: Chrome may be writing the original. It is removed as soon as this is done.
        let copy = FileManager.default.temporaryDirectory.appending(path: "chrome-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            try Data(contentsOf: file).write(to: copy)
        } catch {
            let reason = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
            if reason?.domain == NSPOSIXErrorDomain, reason?.code == Int(EPERM) { throw Failure.blocked(file) }
            throw Failure.database(reason.map { "\($0.localizedDescription)（\($0.domain) \($0.code)）" } ?? error.localizedDescription)
        }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw Failure.database(String(cString: sqlite3_errmsg(database)))
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = """
        SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite
        FROM cookies WHERE top_frame_site_key = ''
        """
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else {
            throw Failure.database(String(cString: sqlite3_errmsg(database)))
        }

        func text(_ column: Int32) -> String {
            sqlite3_column_text(statement, column).map { String(cString: $0) } ?? ""
        }

        var key: Data?
        var result: [HTTPCookie] = []
        var failed = 0
        while sqlite3_step(statement) == SQLITE_ROW {
            let domain = text(0)
            guard wanted(domain, hosts: hosts) else { continue }

            // Microseconds since 1601; zero for a cookie that lasts as long as the browser.
            let stamp = sqlite3_column_int64(statement, 5)
            let expires = stamp > 0 ? Date(timeIntervalSince1970: Double(stamp) / 1_000_000 - 11_644_473_600) : nil
            if let expires, expires < Date() { continue }

            var value = text(2)
            if value.isEmpty, let bytes = sqlite3_column_blob(statement, 3) {
                let secret = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 3)))
                // Asked for only once there is something to decrypt.
                let found = try key ?? safeStorageKey()
                key = found
                guard let plain = decrypt(secret, key: found, domain: domain) else {
                    failed += 1
                    continue
                }
                value = plain
            }

            var properties: [HTTPCookiePropertyKey: Any] = [
                .domain: domain, .name: text(1), .value: value, .path: text(4),
            ]
            if let expires { properties[.expires] = expires }
            if sqlite3_column_int(statement, 6) != 0 { properties[.secure] = "TRUE" }
            if sqlite3_column_int(statement, 7) != 0 { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            switch sqlite3_column_int(statement, 8) {
            case 1: properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax
            case 2: properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict
            default: break
            }
            if let cookie = HTTPCookie(properties: properties) { result.append(cookie) }
        }
        if result.isEmpty, failed > 0 { throw Failure.decrypt }
        return result
    }

    /// The key Chrome derives from the password it keeps in the login Keychain.
    nonisolated private static func safeStorageKey() throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Chrome Safe Storage",
            kSecAttrAccount as String: "Chrome",
            kSecReturnData as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let password = String(data: data, encoding: .utf8)
        else { throw Failure.keychain }
        let salt = Array("saltysalt".utf8)
        var key = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), password, password.utf8.count,
                                          salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                          &key, key.count)
        guard status == kCCSuccess else { throw Failure.keychain }
        return Data(key)
    }

    nonisolated private static func decrypt(_ secret: Data, key: Data, domain: String) -> String? {
        guard secret.starts(with: Data("v10".utf8)) else { return nil }
        let body = [UInt8](secret.dropFirst(3))
        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var output = [UInt8](repeating: 0, count: body.count + kCCBlockSizeAES128)
        var length = 0
        let status = CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                             [UInt8](key), key.count, iv, body, body.count, &output, output.count, &length)
        guard status == kCCSuccess else { return nil }
        var plain = Data(output.prefix(length))
        // Newer versions put a hash of the domain in front of the value.
        let hash = Data(SHA256.hash(data: Data(domain.utf8)))
        if plain.starts(with: hash) { plain = plain.dropFirst(hash.count) }
        return String(data: plain, encoding: .utf8)
    }
}
