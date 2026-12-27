import SwiftUI

/// Where the caption panel sits relative to the character.
@Observable
final class CaptionLayout {
    /// No room above the head: show it underneath.
    var below = false
    /// The character's horizontal centre, in panel coordinates.
    var anchorX: CGFloat = 0
}

/// What Noomi is saying, popping up over her head one short line at a time.
/// Click the line to read the whole reply.
struct CaptionOverlay: View {
    let model: AppModel
    let layout: CaptionLayout

    static let padding: CGFloat = 14
    // A bigger character does not make the words bigger; a smaller one still shrinks them.
    static func width(scale: CGFloat) -> CGFloat { max(280, 300 * min(scale, 1)) }
    static func height(scale: CGFloat) -> CGFloat { max(420, 440 * min(scale, 1)) }

    private var scale: CGFloat { min(model.settings.prefs.scale, 1) }

    var body: some View {
        let edge: Alignment = layout.below ? .top : .bottom
        ZStack(alignment: edge) {
            if let bubble = model.bubble {
                ReplyCaption(model: model, bubble: bubble, scale: scale, below: layout.below,
                             width: Self.width(scale: scale), centre: layout.anchorX - Self.padding)
                    .id(model.replyID)
                    .transition(.scale(scale: 0.5, anchor: layout.below ? .top : .bottom)
                        .combined(with: .opacity))
            } else if !model.scheduler.overdue.isEmpty {
                OverdueCard(scheduler: model.scheduler, scale: scale)
                    .transition(.scale(scale: 0.5, anchor: layout.below ? .top : .bottom)
                        .combined(with: .opacity))
            }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge)
        .animation(.spring(response: 0.34, dampingFraction: 0.74), value: model.bubble != nil)
    }
}

private extension View {
    /// Centres on `x` within a leading-aligned stack, without leaving `0...width`.
    /// Each view uses its own size, so one drifting away stays put as the next appears.
    func centred(at x: CGFloat, within width: CGFloat) -> some View {
        alignmentGuide(.leading) { size in
            -min(max(0, width - size.width), max(0, x - size.width / 2))
        }
    }
}

private struct CaptionLine: Equatable {
    var id: String
    var text: String
}

/// One reply: the running line, or the full card once opened.
private struct ReplyCaption: View {
    let model: AppModel
    let bubble: Bubble
    let scale: CGFloat
    let below: Bool
    let width: CGFloat
    /// Where the character's centre falls within `width`.
    let centre: CGFloat

    @State private var expanded = false
    @State private var line: CaptionLine?
    /// Set once the voice has been heard, so the text is not paged through again.
    @State private var heard = false
    /// Position of the silent read-through.
    @State private var page = 0
    @State private var shown = 0.0
    @State private var rest = 0.0

    private static let frame = 0.06
    /// Characters per second when there is no voice to follow.
    private static let readingSpeed = 9.0

    var body: some View {
        ZStack(alignment: below ? .topLeading : .bottomLeading) {
            Color.clear.frame(width: width, height: 0)
            if expanded || bubble.approval != nil || bubble.isError {
                BubbleView(model: model, bubble: bubble, scale: scale) { expanded = false }
                    .frame(maxWidth: width, alignment: .leading)
                    .centred(at: centre, within: width)
            } else {
                running
                if !bubble.actions.isEmpty {
                    // Clear of the running line, which goes on underneath.
                    ActionButtons(model: model, actions: bubble.actions)
                        .onHover { model.isHoveringBubble = $0 }
                        .onDisappear { model.isHoveringBubble = false }
                        .padding(below ? .top : .bottom, 38 * scale)
                        .centred(at: centre, within: width)
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.66),
                   value: bubble.toolLine ?? line?.id ?? "waiting")
        .animation(.easeOut(duration: 0.25), value: bubble.actions)
        .task {
            while !Task.isCancelled {
                advance()
                try? await Task.sleep(for: .seconds(Self.frame))
            }
        }
        .onDisappear { model.isCaptionRunning = false }
    }

    @ViewBuilder private var running: some View {
        if let toolLine = bubble.toolLine, !model.tts.isSpeaking {
            pill(id: "tool") { Text(toolLine).foregroundStyle(.secondary) }
        } else if let line {
            pill(id: line.id) { Text(line.text) }
        } else if bubble.isStreaming || model.tts.isBusy {
            pill(id: "waiting") { TypingDots() }
        }
    }

    private func pill(id: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 5) {
            if model.tts.lastError != nil, !bubble.isStreaming {
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: 10 * scale))
                    .foregroundStyle(.secondary)
            }
            content()
            if model.queuedCount > 0 {
                Text("+\(model.queuedCount)")
                    .font(.system(size: 10 * scale, weight: .semibold))
                    .foregroundStyle(.pink)
            }
        }
        .font(.system(size: 13 * scale, weight: .medium))
        .lineLimit(1)
        .padding(.horizontal, 13 * scale)
        .frame(height: 30 * scale)
        .glassEffect(.regular, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { if !bubble.text.isEmpty { expanded = true } }
        .onHover { model.isHoveringBubble = $0 }
        .help(model.tts.lastError ?? "点击查看全文")
        .id(id)
        // Each line bubbles up from the head; the previous one drifts away.
        .transition(.asymmetric(
            insertion: .scale(scale: 0.4, anchor: below ? .top : .bottom)
                .combined(with: .offset(y: below ? -12 : 12))
                .combined(with: .opacity),
            removal: .offset(y: below ? 24 : -24)
                .combined(with: .scale(scale: 0.85))
                .combined(with: .opacity)))
        .centred(at: centre, within: width)
    }

    private func advance() {
        // Read through the model: this task still holds the `bubble` it started with.
        guard let bubble = model.bubble else { return }
        let tts = model.tts
        if tts.isSpeaking, let sentence = tts.speakingText {
            heard = true
            model.isCaptionRunning = false
            follow(sentence, progress: tts.progress())
        } else if tts.isBusy || heard {
            // Between sentences, or finished: the last line stays up.
            model.isCaptionRunning = false
        } else if !(model.settings.prefs.autoSpeak && bubble.isStreaming && tts.lastError == nil) {
            readSilently(bubble)
        }
    }

    /// Reveals the spoken sentence in step with the voice.
    private func follow(_ sentence: String, progress: Double) {
        let parts = CaptionText.lines(sentence)
        guard !parts.isEmpty else { return }
        // Slightly ahead of the voice reads better than slightly behind.
        var spoken = min(1, max(0, progress)) * parts.reduce(0) { $0 + CaptionText.weight($1) } + 1.5
        var index = 0
        while index < parts.count - 1, spoken > CaptionText.weight(parts[index]) + 1.5 {
            spoken -= CaptionText.weight(parts[index])
            index += 1
        }
        set(CaptionLine(id: "voice:\(sentence.hashValue):\(index)",
                        text: CaptionText.prefix(parts[index], weight: spoken)))
    }

    private func readSilently(_ bubble: Bubble) {
        let parts = CaptionText.lines(bubble.text)
        guard page < parts.count else {
            model.isCaptionRunning = false
            return
        }
        let weight = CaptionText.weight(parts[page])
        // The last line may still be streaming in.
        let complete = page < parts.count - 1 || !bubble.isStreaming
        model.isCaptionRunning = !(complete && page == parts.count - 1 && shown >= weight)
        if shown < weight {
            shown += Self.readingSpeed * Self.frame
        } else if complete, page < parts.count - 1 {
            rest += Self.frame
            if rest >= 0.8 {
                page += 1
                shown = 0
                rest = 0
                return
            }
        }
        set(CaptionLine(id: "text:\(page)", text: CaptionText.prefix(parts[page], weight: shown)))
    }

    private func set(_ new: CaptionLine) {
        if line != new { line = new }
    }
}

/// Cuts a reply into lines short enough to sit over the character.
enum CaptionText {
    /// Full-width characters per line.
    static let limit = 15.0

    static func weight(_ text: some StringProtocol) -> Double {
        text.reduce(0) { $0 + ($1.isASCII ? 0.55 : 1) }
    }

    /// The start of `text`, up to roughly `weight`, never empty.
    static func prefix(_ text: String, weight limit: Double) -> String {
        var used = 0.0
        var result = ""
        for character in text {
            result.append(character)
            used += character.isASCII ? 0.55 : 1
            if used >= limit { break }
        }
        return result
    }

    static func lines(_ text: String) -> [String] {
        let plain = text
            .replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`#>]"#, with: "", options: .regularExpression)

        // Clauses, each keeping its punctuation.
        var clauses: [String] = []
        var clause = ""
        for character in plain {
            if character.isNewline {
                clauses.append(clause)
                clauses.append("\n")
                clause = ""
                continue
            }
            let ends = "，。！？；～…,!?;~".contains(character)
            // Keeps "！！" and "～。" with the clause they close.
            if ends, clause.isEmpty, let last = clauses.last, last != "\n" {
                clauses[clauses.count - 1].append(character)
                continue
            }
            clause.append(character)
            if ends {
                clauses.append(clause)
                clause = ""
            }
        }
        clauses.append(clause)

        var lines: [String] = []
        var current = ""
        func close() {
            let trimmed = current.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { lines.append(trimmed) }
            current = ""
        }
        for clause in clauses {
            if clause == "\n" {
                close()
                continue
            }
            if weight(current) + weight(clause) > limit { close() }
            current += clause
            // Too long on its own: wrap, at a space when there is one.
            while weight(current) > limit + 1 {
                var head = prefix(current, weight: limit)
                if let space = head.lastIndex(of: " "), space > head.startIndex {
                    head = String(head[..<space])
                }
                let tail = String(current.dropFirst(head.count))
                current = head
                close()
                current = tail
            }
        }
        close()
        return lines
    }
}

/// Reminders that came due while Noomi was not running: do they still matter?
private struct OverdueCard: View {
    let scheduler: Scheduler
    let scale: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if scheduler.overdue.count > 3 {
                ScrollView { list }
                    .scrollIndicators(.never)
                    .frame(height: 240)
            } else {
                list
            }
            if scheduler.overdue.count > 1 {
                Button("全部忽略") { scheduler.ignoreAll() }
                    .buttonStyle(.glass)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(scheduler.overdue) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text("⏰「\(item.title)」原定\(ScheduledTask.short(item.due))，已经超时了，现在还需要执行吗？")
                        .font(.system(size: 13 * scale))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("现在执行") { scheduler.run(item.id) }
                            .buttonStyle(.glassProminent)
                        Button("忽略") { scheduler.ignore(item.id) }
                            .buttonStyle(.glass)
                    }
                    .controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the model did in the app; see `BubbleAction`.
private struct ActionButtons: View {
    let model: AppModel
    let actions: [BubbleAction]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(actions) { action in
                Button(action.label) { model.repeatAction(action) }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                    .lineLimit(1)
                    .help(action.commandID == AIActions.taskCommand ? "查看定时任务"
                        : action.commandID == AIActions.memoryCommand ? "查看记忆" : "再来一次")
            }
        }
    }
}

/// The whole reply, with actions and Hermes approval prompts.
private struct BubbleView: View {
    let model: AppModel
    let bubble: Bubble
    let scale: CGFloat
    var collapse: () -> Void
    @State private var textHeight: CGFloat = 20

    private var text: String {
        bubble.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !text.isEmpty {
                ScrollView {
                    Text(Markdown.render(text))
                        .font(.system(size: 13 * scale))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
                }
                .defaultScrollAnchor(bubble.isStreaming ? .bottom : .top)
                .scrollIndicators(.never)
                .frame(height: min(textHeight, 240 * scale))
            } else if bubble.isStreaming {
                TypingDots()
            }
            if let toolLine = bubble.toolLine {
                Text(toolLine)
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !bubble.actions.isEmpty {
                ActionButtons(model: model, actions: bubble.actions)
            }
            if !bubble.isStreaming, let error = model.tts.lastError {
                Text("🔇 \(error)")
                    .font(.system(size: 11 * scale))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let approval = bubble.approval {
                Divider()
                Text(approval.summary)
                    .font(.system(size: 11 * scale, design: .monospaced))
                    .lineLimit(6)
                    .textSelection(.enabled)
                HStack {
                    Button("允许一次") { model.answerApproval(allow: true) }
                        .buttonStyle(.glassProminent)
                    Button("拒绝") { model.answerApproval(allow: false) }
                        .buttonStyle(.glass)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minWidth: 60, alignment: .leading)
        .fixedSize(horizontal: text.count < 18 && bubble.approval == nil, vertical: false)
        .glassEffect(.regular.tint(bubble.isError ? .red.opacity(0.18) : .clear),
                     in: .rect(cornerRadius: 20))
        .overlay(alignment: .topLeading) {
            if model.isHoveringBubble { toolbar }
        }
        .onHover { model.isHoveringBubble = $0 }
        .onDisappear { model.isHoveringBubble = false }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            if !bubble.isStreaming {
                button("doc.on.doc", "复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bubble.text, forType: .string)
                }
                button(model.tts.isSpeaking ? "stop.fill" : "speaker.wave.2.fill", "朗读") {
                    model.tts.isSpeaking ? model.tts.stop() : model.tts.speak(bubble.text)
                }
            }
            if !bubble.isError, bubble.approval == nil {
                button("chevron.down", "收起", action: collapse)
            }
            button("xmark", "关闭") { model.dismissBubble() }
        }
        .offset(x: -6, y: -10)
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 22, height: 22)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(help)
    }
}

enum Markdown {
    /// Inline styling only, keeping the reply's own line breaks.
    static func render(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

struct TypingDots: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.28)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / 0.28) % 3
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .frame(width: 6, height: 6)
                        .opacity(index == step ? 0.9 : 0.3)
                        .animation(.easeInOut(duration: 0.2), value: step)
                }
            }
            .frame(height: 18)
        }
    }
}
