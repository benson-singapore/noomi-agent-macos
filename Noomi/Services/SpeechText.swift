import Foundation

/// Turns streamed Markdown into speakable sentences.
struct SentenceSplitter {
    private var buffer = ""
    private var inCodeBlock = false

    mutating func feed(_ chunk: String) -> [String] {
        buffer += chunk
        // Paths and pictures are shown, never read out.
        buffer = MediaParser.parse(buffer, final: false, trim: false, hideUnfinished: false).text
        var result: [String] = []
        while let end = boundary() {
            let piece = String(buffer[..<end])
            buffer = String(buffer[end...])
            if let clean = clean(piece) { result.append(clean) }
        }
        return result
    }

    mutating func flush() -> String? {
        defer { buffer = ""; inCodeBlock = false }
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
            index = next
        }
        return nil
    }

    private mutating func clean(_ piece: String) -> String? {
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
        return text.contains(where: { $0.isLetter || $0.isNumber }) ? text : nil
    }
}
