import Foundation

/// Something to say, and the id of the sound the model wants heard with it.
struct SpokenSentence {
    let text: String
    var sound: String?
}

/// Turns streamed Markdown into speakable sentences.
struct SentenceSplitter {
    private var buffer = ""
    private var inCodeBlock = false
    /// Until something has been handed out, a comma is enough, so that her voice starts sooner.
    private var started = false
    /// Asked for, but its sentence has not come yet.
    private var sound: String?
    /// Stands in for a sound marker, which the parser below would remove along with its place.
    private static let soundMark = try! NSRegularExpression(pattern: "\u{E000}([^\u{E001}]*)\u{E001}")

    mutating func feed(_ chunk: String) -> [SpokenSentence] {
        buffer += chunk
        if buffer.contains("[[") {
            buffer = AIActions.sound.stringByReplacingMatches(
                in: buffer, range: NSRange(buffer.startIndex..., in: buffer), withTemplate: "\u{E000}$1\u{E001}")
            // "No sound" is no mark at all, or it would hold back the early first piece.
            buffer = buffer.replacingOccurrences(of: "\u{E000}none\u{E001}", with: "", options: .caseInsensitive)
        }
        // Paths and pictures are shown, never read out.
        buffer = MediaParser.parse(buffer, final: false, trim: false, hideUnfinished: false).text
        var result: [SpokenSentence] = []
        while let end = boundary() {
            let piece = String(buffer[..<end])
            buffer = String(buffer[end...])
            if let clean = clean(piece) { result.append(clean) }
        }
        return result
    }

    mutating func flush() -> SpokenSentence? {
        defer { buffer = ""; inCodeBlock = false; sound = nil; started = false }
        return clean(MediaParser.parse(buffer, final: true, trim: false, hideUnfinished: true).text)
    }

    private func boundary() -> String.Index? {
        var index = buffer.startIndex
        var length = 0
        // Half a tag is not speech yet; wait for the rest of it.
        let limit = MediaParser.unfinishedStart(in: buffer) ?? buffer.endIndex
        while index < limit {
            let character = buffer[index]
            let next = buffer.index(after: index)
            length += 1
            if "。！？!?；\n".contains(character) { return next }
            // A period only ends a sentence before whitespace, so "3.14" stays whole.
            if character == ".", next < buffer.endIndex, buffer[next].isWhitespace { return next }
            if length > 80, "，,、".contains(character) { return next }
            // Not with a sound, which would end along with this short piece.
            if !started, length >= 8, "，,".contains(character), sound == nil,
               !buffer[..<index].contains("\u{E000}") { return next }
            index = next
        }
        return nil
    }

    private mutating func clean(_ marked: String) -> SpokenSentence? {
        let range = NSRange(marked.startIndex..., in: marked)
        if !inCodeBlock, let mark = Self.soundMark.firstMatch(in: marked, range: range),
           let id = Range(mark.range(at: 1), in: marked) {
            sound = marked[id].lowercased()
        }
        let piece = Self.soundMark.stringByReplacingMatches(in: marked, range: range, withTemplate: "")
        if piece.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            inCodeBlock.toggle()
            return nil
        }
        if inCodeBlock { return nil }
        var text = piece
        for (pattern, replacement) in [
            (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),
            (#"https?://\S+"#, ""),
            (#"[*_`#>|~]"#, ""),
        ] {
            text = text.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        text.unicodeScalars.removeAll { $0.properties.isEmojiPresentation || $0.value == 0xFE0F }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
        defer { sound = nil; started = true }
        return SpokenSentence(text: text, sound: sound)
    }
}
