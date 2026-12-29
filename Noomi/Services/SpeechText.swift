import Foundation

/// Something to say, and the id of the sound the model wants heard with it.
struct SpokenSentence {
    /// Empty when a reply ends in nothing but markers.
    let text: String
    var sound: String?
    /// To be heard once the sentence is over.
    var after: String?
    /// Where she is from here on; `none` for silence.
    var scene: String?
}

/// Turns streamed Markdown into speakable sentences.
struct SentenceSplitter {
    private var buffer = ""
    private var inCodeBlock = false
    /// Until something has been handed out, a comma is enough, so that her voice starts sooner.
    private var started = false
    /// Asked for, but its sentence has not come yet.
    private var sound: String?
    private var scene: String?
    /// The word 场景 is easily forgotten; a sound of the other kind always names its shelf.
    private static let sceneMark = try! NSRegularExpression(pattern: "\u{E000}(none|场景[/／][^\u{E001}]*|[^/／\u{E001}]+)\u{E001}", options: .caseInsensitive)
    /// Stands in for a sound marker, which the parser below would remove along with its place.
    private static let soundMark = try! NSRegularExpression(pattern: "\u{E000}([^\u{E001}]*)\u{E001}")

    mutating func feed(_ chunk: String) -> [SpokenSentence] {
        buffer += chunk
        if buffer.contains("[[") {
            buffer = AIActions.sound.stringByReplacingMatches(
                in: buffer, range: NSRange(buffer.startIndex..., in: buffer), withTemplate: "\u{E000}$1\u{E001}")
            // A scene belongs to no sentence in particular, and must not hold back the early first piece.
            let range = NSRange(buffer.startIndex..., in: buffer)
            if let mark = Self.sceneMark.matches(in: buffer, range: range).last,
               let name = Range(mark.range(at: 1), in: buffer) {
                scene = buffer[name].lowercased()
                buffer = Self.sceneMark.stringByReplacingMatches(in: buffer, range: range, withTemplate: "")
            }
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
        defer { buffer = ""; inCodeBlock = false; sound = nil; scene = nil; started = false }
        if let last = clean(MediaParser.parse(buffer, final: true, trim: false, hideUnfinished: true).text) { return last }
        // A sound behind the last sentence is meant to follow it.
        return sound == nil && scene == nil ? nil : SpokenSentence(text: "", after: sound, scene: scene)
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
        var after: String?
        if !inCodeBlock {
            for mark in Self.soundMark.matches(in: marked, range: range) {
                guard let whole = Range(mark.range, in: marked), let id = Range(mark.range(at: 1), in: marked) else { continue }
                // Between the last word and its full stop, it comes after the sentence.
                if Self.hasWords(marked[..<whole.lowerBound]), !Self.hasWords(marked[whole.upperBound...]) {
                    after = marked[id].lowercased()
                } else {
                    sound = marked[id].lowercased()
                }
            }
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
        defer { sound = nil; scene = nil; started = true }
        return SpokenSentence(text: text, sound: sound, after: after, scene: scene)
    }

    private static func hasWords(_ part: Substring) -> Bool {
        let part = String(part)
        return soundMark.stringByReplacingMatches(in: part, range: NSRange(part.startIndex..., in: part), withTemplate: "")
            .contains { $0.isLetter || $0.isNumber }
    }
}
