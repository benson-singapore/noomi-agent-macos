import CryptoKit
import Foundation

/// A picture, clip or sound that came with a reply.
struct MediaItem: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case image, video, audio }

    var id = UUID()
    var kind: Kind
    /// An http(s) address, or a file path (on this Mac, or on the server that wrote the reply).
    var source: String

    var name: String { (source as NSString).lastPathComponent }
    var symbol: String {
        switch kind {
        case .image: "photo.fill"
        case .video: "play.rectangle.fill"
        case .audio: "waveform"
        }
    }

    var isRemote: Bool { source.hasPrefix("http://") || source.hasPrefix("https://") }
}

/// Finds media in a reply and takes it out of the text, so it is neither shown as raw paths
/// nor read out loud.
enum MediaParser {
    private static let images = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "heif"]
    private static let videos = ["mp4", "mov", "m4v", "webm"]
    private static let audios = ["mp3", "wav", "m4a", "ogg", "opus", "aac", "flac"]
    private static var extensions: String { (images + videos + audios).joined(separator: "|") }

    static func kind(ofExtension ext: String) -> MediaItem.Kind? {
        let ext = ext.lowercased()
        if images.contains(ext) { return .image }
        if videos.contains(ext) { return .video }
        if audios.contains(ext) { return .audio }
        return nil
    }

    // `MEDIA:/path/file.png`, also wrapped in quotes or backticks as models like to do.
    private static let tag = try! NSRegularExpression(
        pattern: #"[`"'*_]{0,3}MEDIA:\s*(?:`([^`\n]+)`|"([^"\n]+)"|'([^'\n]+)'|((?:~/|/|[A-Za-z]:[/\\])[^\n]*?\.(?:"# + extensions
            + #")))(?=[\s,;:)\]}。，！？"'`*_]|$)[`"'*_]{0,3}"#,
        options: [.caseInsensitive])
    // `![alt](url)`
    private static let markdownImage = try! NSRegularExpression(pattern: #"!\[[^\]\n]*\]\(\s*<?([^)\s>]+)>?[^)]*\)"#)
    // A bare link straight to a picture or clip.
    private static let bareLink = try! NSRegularExpression(
        pattern: #"https?://[^\s)\]>"']+?\.(?:"# + extensions + #")(?:\?[^\s)\]>"']*)?(?=[\s)\]>"'。，！？]|$)"#,
        options: [.caseInsensitive])
    private static let directive = try! NSRegularExpression(pattern: #"\[\[(?:audio_as_voice|as_document)\]\]"#)
    // What is left of a tag that is still being written.
    private static let unfinishedTag = try! NSRegularExpression(pattern: #"[`"'*_]{0,3}MEDIA:[^\n]*$"#)
    private static let unfinishedImage = try! NSRegularExpression(pattern: #"!\[[^\]\n]*\]?\(?[^)\n]*$"#)

    /// The reply without its media, and the media found in it.
    /// While a reply is still arriving (`final: false`) nothing is written to disk.
    static func parse(_ text: String, final: Bool, trim: Bool = true,
                      hideUnfinished: Bool? = nil) -> (text: String, items: [MediaItem]) {
        guard text.contains("MEDIA:") || text.contains("![") || text.contains("http")
            || text.contains("[[") else { return (text, []) }
        var items: [MediaItem] = []
        var work = text

        func add(_ source: String, kind: MediaItem.Kind?) {
            guard let kind else { return }
            let source = source.trimmingCharacters(in: CharacterSet(charactersIn: "`\"' "))
            guard !source.isEmpty, !items.contains(where: { $0.source == source }) else { return }
            items.append(MediaItem(kind: kind, source: source))
        }

        work = replace(tag, in: work) { match, ns in
            for group in 1...4 where match.range(at: group).location != NSNotFound {
                let path = ns.substring(with: match.range(at: group))
                add(path, kind: kind(ofExtension: (path as NSString).pathExtension))
                break
            }
        }
        work = replace(markdownImage, in: work) { match, ns in
            let url = ns.substring(with: match.range(at: 1))
            if url.hasPrefix("data:") {
                // Decoded once the reply is complete: a picture is megabytes of text.
                guard final, let path = MediaStore.save(dataURL: url) else { return }
                add(path, kind: kind(ofExtension: (path as NSString).pathExtension) ?? .image)
            } else if url.hasPrefix("http") || url.hasPrefix("/") || url.hasPrefix("file://") || url.hasPrefix("~/") {
                let path = url.hasPrefix("file://") ? String(url.dropFirst(7)) : url
                let ext = ((path as NSString).pathExtension.split(separator: "?").first).map(String.init) ?? ""
                add(path, kind: kind(ofExtension: ext) ?? (url.hasPrefix("http") ? .image : nil))
            }
        }
        work = replace(bareLink, in: work) { match, ns in
            let url = ns.substring(with: match.range)
            let ext = ((URL(string: url)?.pathExtension) ?? "")
            add(url, kind: kind(ofExtension: ext))
        }
        work = directive.stringByReplacingMatches(in: work, range: NSRange(work.startIndex..., in: work), withTemplate: "")
        // Actions the model asks of the app are carried out elsewhere; they are never shown or read.
        work = AIActions.strip(work)

        if hideUnfinished ?? !final {
            // The first half of a tag must not flash by on screen.
            for pattern in [unfinishedTag, unfinishedImage, AIActions.unfinished] {
                work = pattern.stringByReplacingMatches(in: work, range: NSRange(work.startIndex..., in: work),
                                                        withTemplate: "")
            }
        }
        if !items.isEmpty || work != text {
            work = work.replacingOccurrences(of: #"[ \t]+\n"#, with: "\n", options: .regularExpression)
            work = work.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
        }
        return (trim ? work.trimmingCharacters(in: .whitespacesAndNewlines) : work, items)
    }

    /// Where a half-written tag begins, so speech can wait for the rest of it.
    static func unfinishedStart(in text: String) -> String.Index? {
        for pattern in [unfinishedTag, unfinishedImage, AIActions.unfinished] {
            if let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let range = Range(match.range, in: text) {
                return range.lowerBound
            }
        }
        return nil
    }

    private static func replace(_ regex: NSRegularExpression, in text: String,
                                found: (NSTextCheckingResult, NSString) -> Void) -> String {
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var result = text
        for match in matches.reversed() {
            found(match, ns)
            if let range = Range(match.range, in: result) { result.removeSubrange(range) }
        }
        return result
    }
}

/// Where media lives on this Mac, and how it gets there.
enum MediaStore {
    static let directory: URL = {
        let url = AppPaths.support.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // What was fetched for a week-old message is not worth the disk space.
        let manager = FileManager.default
        let week = Date().addingTimeInterval(-7 * 86400)
        for file in (try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            if modified < week { try? manager.removeItem(at: file) }
        }
        return url
    }()

    /// Writes an inline `data:` picture to disk and returns its path.
    static func save(dataURL: String) -> String? {
        guard let comma = dataURL.firstIndex(of: ","), dataURL.hasPrefix("data:") else { return nil }
        let header = dataURL[dataURL.index(dataURL.startIndex, offsetBy: 5)..<comma]
        guard header.contains("base64"),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]),
                              options: .ignoreUnknownCharacters)
        else { return nil }
        let mime = header.split(separator: ";").first.map(String.init) ?? "image/png"
        let ext = switch mime {
        case "image/jpeg": "jpg"
        case "image/gif": "gif"
        case "image/webp": "webp"
        case "image/bmp": "bmp"
        case "video/mp4": "mp4"
        default: "png"
        }
        let name = SHA256.hash(data: data.prefix(4096) + Data(String(data.count).utf8))
            .prefix(10).map { String(format: "%02x", $0) }.joined()
        let url = directory.appendingPathComponent("\(name).\(ext)")
        if !FileManager.default.fileExists(atPath: url.path) { try? data.write(to: url) }
        return url.path
    }

    /// An address on the server, from the "media address" in the settings.
    static func remoteURL(forServerPath path: String, template: String) -> URL? {
        let template = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !template.isEmpty else { return nil }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let encoded = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        let full = template.contains("{path}")
            ? template.replacingOccurrences(of: "{path}", with: encoded)
            : template.hasSuffix("/") ? template + encoded : template + "/" + encoded
        return URL(string: full)
    }
}

/// What opening an item came to.
enum MediaResolution {
    case ready(URL)
    case unavailable(String)
}
