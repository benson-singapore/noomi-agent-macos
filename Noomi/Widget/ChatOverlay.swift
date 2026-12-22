import AppKit
import UniformTypeIdentifiers
import SwiftUI

/// Both inputs. Clicking her opens the slim bar beside her; the shortcut opens a card with her face
/// on its edge, wherever the pointer is, and tapping the face unfolds the conversation above it.
struct ChatOverlay: View {
    let model: AppModel
    /// Not enough room on the left: sit on the character's right.
    var onRight = false
    var onClose: () -> Void
    var onHistory: () -> Void
    var onResize: (ChatResize) -> Void = { _ in }

    static let padding: CGFloat = 14
    static let face: CGFloat = 78
    /// How far the face dips into the card.
    static let overlap: CGFloat = 28
    static let collapsedHeight: CGFloat = 220
    /// Height of the row of pictures waiting to be sent.
    static let attachmentRow: CGFloat = 64
    static let slashRow: CGFloat = 40
    /// Room for the command menu above the input.
    static func slashHeight(rows: Int) -> CGFloat { rows > 0 ? CGFloat(rows) * slashRow + 14 : 0 }
    static let expandedHeight: CGFloat = 500
    static func width(scale: CGFloat) -> CGFloat { min(420, max(250, 300 * scale)) }
    /// Roughly how tall the folded card is, to centre it on the pointer.
    static let foldedCardHeight: CGFloat = 104

    /// A bigger character does not make the input bigger; a smaller one still shrinks it a little.
    static func barWidth(scale: CGFloat) -> CGFloat { max(280, 300 * min(scale, 1)) }
    static func barHeight(scale: CGFloat) -> CGFloat { max(40, 40 * min(scale, 1)) }

    private var rich: Bool { model.inputStyle == .rich }

    /// The slim bar grows out of the side that faces the character.
    private var pop: AnyTransition {
        .scale(scale: 0.6, anchor: onRight ? .leading : .trailing)
            .combined(with: .opacity)
            .combined(with: .offset(x: onRight ? -16 : 16))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if model.inputOpen {
                if rich {
                    Card(model: model, onClose: onClose, onHistory: onHistory, onResize: onResize)
                        .transition(.scale(scale: 0.88, anchor: .bottom).combined(with: .opacity))
                } else {
                    InputBar(model: model, onClose: onClose)
                        .transition(pop)
                }
            }
        }
        .padding(Self.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: rich ? .bottom : (onRight ? .bottomLeading : .bottomTrailing))
        .animation(.spring(response: 0.3, dampingFraction: 0.78), value: model.inputOpen)
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: model.chatExpanded)
    }
}

/// The slim input beside the character.
private struct InputBar: View {
    @Bindable var model: AppModel
    var onClose: () -> Void
    @FocusState private var focused: Bool

    private var scale: CGFloat { model.settings.prefs.scale }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SlashMenu(model: model)
            AttachmentStrip(model: model)
        HStack(alignment: .bottom, spacing: 8) {
            TextField("和 \(model.settings.prefs.name) 说点什么…", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14 * min(scale, 1)))
                .lineLimit(1...5)
                .focused($focused)
                .onSubmit(submit)
                .slashKeys(model: model, onClose: onClose)
                .padding(.vertical, 5)
            Button {
                if showsStop { model.stop() } else { submit() }
            } label: {
                Image(systemName: showsStop ? "stop.fill" : "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(.pink.gradient, in: .circle)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
        }
        }
        .padding(.leading, 16)
        .padding(.trailing, 7)
        .padding(.vertical, 6)
        .frame(width: ChatOverlay.barWidth(scale: scale))
        .frame(minHeight: ChatOverlay.barHeight(scale: scale))
        .glassEffect(.regular, in: .rect(cornerRadius: 20))
        .modifier(ImageDrop(model: model))
        .task {
            // The panel becomes key in the same runloop turn; focus right after it.
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
    }

    private var showsStop: Bool {
        (model.isGenerating || model.tts.isBusy) && model.draft.isEmpty
    }

    private func submit() {
        if model.slashVisible {
            if model.runSlash() { onClose() }
            return
        }
        let text = model.draft
        guard model.canSend else { return }
        model.draft = ""
        model.send(text)
        onClose()
    }
}

enum ChatResize {
    enum Edge {
        case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

        /// Which way the pointer has to travel for the card to grow: -1, 0 or 1 across and up.
        var across: CGFloat {
            switch self {
            case .left, .topLeft, .bottomLeft: -1
            case .right, .topRight, .bottomRight: 1
            case .top, .bottom: 0
            }
        }
        var up: CGFloat {
            switch self {
            case .top, .topLeft, .topRight: 1
            case .bottom, .bottomLeft, .bottomRight: -1
            case .left, .right: 0
            }
        }

        var cursor: NSCursor {
            switch self {
            case .left, .right: .resizeLeftRight
            case .top, .bottom: .resizeUpDown
            case .topLeft: .frameResize(position: .topLeft, directions: .all)
            case .topRight: .frameResize(position: .topRight, directions: .all)
            case .bottomLeft: .frameResize(position: .bottomLeft, directions: .all)
            case .bottomRight: .frameResize(position: .bottomRight, directions: .all)
            }
        }
    }
    case begin
    /// Pointer travel since `begin`, in screen points (y grows upwards).
    case drag(Edge, dx: CGFloat, dy: CGFloat)
    case end
}

/// A thin strip on the card's edge: the pointer turns into a resize arrow, dragging reports how far.
struct ResizeHandle: NSViewRepresentable {
    let edge: ChatResize.Edge
    let onResize: (ChatResize) -> Void

    final class HandleView: NSView {
        var edge = ChatResize.Edge.right
        var onResize: (ChatResize) -> Void = { _ in }
        private var origin = NSPoint.zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeAlways, .inVisibleRect],
                                           owner: self))
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func cursorUpdate(with event: NSEvent) {
            edge.cursor.set()
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            origin = NSEvent.mouseLocation
            onResize(.begin)
        }

        override func mouseDragged(with event: NSEvent) {
            let now = NSEvent.mouseLocation
            onResize(.drag(edge, dx: now.x - origin.x, dy: now.y - origin.y))
        }

        override func mouseUp(with event: NSEvent) { onResize(.end) }
    }

    func makeNSView(context: Context) -> HandleView {
        let view = HandleView()
        view.edge = edge
        view.onResize = onResize
        return view
    }

    func updateNSView(_ view: HandleView, context: Context) {
        view.edge = edge
        view.onResize = onResize
    }
}

/// A square in one corner that changes width and height together.
struct CornerHandle: View {
    let edge: ChatResize.Edge
    let onResize: (ChatResize) -> Void

    var body: some View {
        ResizeHandle(edge: edge, onResize: onResize)
            .frame(width: 18, height: 18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    private var alignment: Alignment {
        switch edge {
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        default: .topLeading
        }
    }
}

/// Lets the card be dragged by its empty areas; buttons and text keep their own clicks.
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView, context: Context) {}
}

// MARK: Card

private struct Card: View {
    @Bindable var model: AppModel
    var onClose: () -> Void
    var onHistory: () -> Void
    var onResize: (ChatResize) -> Void

    private var expanded: Bool { model.chatExpanded }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if expanded {
                    Conversation(model: model)
                        .transition(.opacity)
                }
                InputCard(model: model, boxed: expanded, onClose: onClose)
            }
            .frame(maxWidth: .infinity, maxHeight: expanded ? .infinity : nil)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
            .overlay(alignment: .top) {
                // The card's top edge is its handle.
                WindowDragArea()
                    .frame(height: ChatOverlay.overlap + 12)
                    .help("拖动这里可以移动输入框")
            }
            .overlay(alignment: .leading) { ResizeHandle(edge: .left, onResize: onResize).frame(width: 9) }
            .overlay(alignment: .trailing) { ResizeHandle(edge: .right, onResize: onResize).frame(width: 9) }
            .overlay(alignment: .top) {
                if expanded { ResizeHandle(edge: .top, onResize: onResize).frame(height: 7) }
            }
            .overlay(alignment: .topLeading) {
                if expanded {
                    round("xmark", help: "关闭", action: onClose).padding(10)
                }
            }
            .overlay(alignment: .topTrailing) {
                if expanded {
                    round("arrow.up.left.and.arrow.down.right", help: "在聊天记录窗口中打开", action: onHistory)
                        .padding(10)
                }
            }
            .overlay {
                if expanded {
                    ForEach([ChatResize.Edge.topLeft, .topRight, .bottomLeft, .bottomRight], id: \.self) {
                        CornerHandle(edge: $0, onResize: onResize)
                    }
                }
            }
            .padding(.top, ChatOverlay.face - ChatOverlay.overlap)

            Face(model: model)
            if expanded {
                StatusPill(model: model)
                    .padding(.top, ChatOverlay.face - 6)
                    .transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
            }
        }
        .frame(maxHeight: expanded ? .infinity : nil)
        .background { WindowDragArea() }
    }

    private func round(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 26, height: 26)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Her moving portrait. Click to show or hide the conversation.
private struct Face: View {
    let model: AppModel
    @State private var hovering = false

    var body: some View {
        let media = model.avatarMedia
        Button {
            model.chatExpanded.toggle()
        } label: {
            AvatarView(url: media.url, framing: media.framing, headers: media.headers, isVideo: media.isVideo)
                .frame(width: ChatOverlay.face, height: ChatOverlay.face)
                .background(.white)
                .clipShape(.circle)
                .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 2.5))
                .shadow(color: .black.opacity(0.22), radius: 7, y: 2)
                .scaleEffect(hovering ? 1.06 : 1)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
        .help(model.chatExpanded ? "收起聊天内容" : "展开聊天内容")
    }
}

private struct StatusPill: View {
    let model: AppModel

    var body: some View {
        let mood = model.mood
        HStack(spacing: 5) {
            if let emoji = mood.emoji { Text(emoji) }
            Text(mood.caption)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.primary.opacity(0.8))
        .padding(.horizontal, 11)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
        .animation(.snappy, value: mood)
        .contentTransition(.opacity)
    }
}

// MARK: Input

private struct InputCard: View {
    @Bindable var model: AppModel
    /// Drawn as a card of its own, on top of the conversation.
    var boxed: Bool
    var onClose: () -> Void
    @FocusState private var focused: Bool

    private var hasText: Bool { model.canSend }
    private var showsStop: Bool { (model.isGenerating || model.tts.isBusy) && !hasText }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SlashMenu(model: model)
            AttachmentStrip(model: model)
            TextField("发消息", text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .lineLimit(1...5)
                .focused($focused)
                .onSubmit(submit)
                .slashKeys(model: model, onClose: onClose)
                .frame(minHeight: 20, alignment: .top)
            HStack(spacing: 12) {
                Menu {
                    Button("添加图片…", systemImage: "photo") { model.pickImages() }
                        .disabled(model.remainingImageSlots == 0)
                    Button("新会话", systemImage: "square.and.pencil") { model.newSession() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 16, weight: .regular))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("更多")
                Spacer()
                Button {
                    model.draft = "/"
                    model.slashSelection = 0
                    focused = true
                } label: {
                    Text("/")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 18, height: 18)
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(lineWidth: 1.2) }
                        .frame(width: 24, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.slashVisible)
                .accessibilityLabel("打开命令列表")
                .help("打开命令列表")
                Button {
                    // Uses the system's dictation, when it is switched on in System Settings.
                    focused = true
                    NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil)
                } label: {
                    Image(systemName: "mic").font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .help("语音输入（需要在系统设置里开启听写）")
                sendButton
            }
            .foregroundStyle(.primary.opacity(0.85))
        }
        .padding(.horizontal, 15)
        .padding(.top, boxed ? 11 : ChatOverlay.overlap + 2)
        .padding(.bottom, 11)
        .background {
            if boxed {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(.primary.opacity(0.07))
                    .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous)
                        .stroke(.primary.opacity(0.1), lineWidth: 1))
            }
        }
        .padding(boxed ? 9 : 0)
        .task {
            // The panel becomes key in the same runloop turn; focus right after it.
            try? await Task.sleep(for: .milliseconds(60))
            focused = true
        }
        .onChange(of: model.chatExpanded) { focused = true }
        .modifier(ImageDrop(model: model))
    }

    private var sendButton: some View {
        Button {
            if showsStop { model.stop() } else { submit() }
        } label: {
            Image(systemName: showsStop ? "stop.fill" : "arrow.up")
                .font(.system(size: showsStop ? 10 : 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.pink.gradient.opacity(hasText || showsStop ? 1 : 0.4), in: .circle)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.plain)
        .disabled(!hasText && !showsStop)
        .animation(.snappy, value: hasText)
    }

    private func submit() {
        if model.slashVisible {
            if model.runSlash(), !model.chatExpanded { onClose() }
            return
        }
        let text = model.draft
        guard hasText else { return }
        model.draft = ""
        model.send(text)
        // With the conversation open the answer is read right there; otherwise get out of the way.
        if !model.chatExpanded { onClose() }
    }
}

// MARK: Conversation

private struct Conversation: View {
    let model: AppModel

    var body: some View {
        let messages = model.chats.current.messages
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 7) {
                    if messages.isEmpty {
                        Text("还没有聊天，说点什么吧")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .padding(.top, 50)
                    }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if showsTime(messages, index) {
                            Text(label(for: message.date))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 5)
                        }
                        Row(model: model, message: message, speak: { model.tts.speak(message.text) })
                        if let reply = model.streamingReply, reply.questionID == message.id {
                            Row(model: model,
                                message: ChatMessage(role: .assistant, text: reply.text,
                                                     media: reply.media.isEmpty ? nil : reply.media),
                                typing: reply.text.isEmpty && reply.media.isEmpty)
                        }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
            .contentMargins(.top, overlapGap, for: .scrollContent)
            .defaultScrollAnchor(.bottom)
            .scrollIndicators(.hidden)
            .onChange(of: messages.count) { scroll(proxy) }
            .onChange(of: model.streamingReply?.text) { scroll(proxy) }
            .onAppear { scroll(proxy, animated: false) }
        }
        .mask {
            // Messages fade out under the face instead of being cut off.
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    /// Room for the part of the face and the status pill that sit over the card.
    private var overlapGap: CGFloat { 50 }

    private func scroll(_ proxy: ScrollViewProxy, animated: Bool = true) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("end", anchor: .bottom) }
            } else {
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
    }

    private func showsTime(_ messages: [ChatMessage], _ index: Int) -> Bool {
        index == 0 || messages[index].date.timeIntervalSince(messages[index - 1].date) > 600
    }

    private func label(for date: Date) -> String {
        Calendar.current.isDateInToday(date)
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(date: .abbreviated, time: .shortened)
    }
}

private struct Row: View {
    let model: AppModel
    let message: ChatMessage
    var typing = false
    var speak: (() -> Void)?

    var body: some View {
        let mine = message.role == .user
        HStack {
            if mine { Spacer(minLength: 36) }
            Group {
                if typing {
                    TypingDots().foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 10)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        if !message.text.isEmpty {
                            Text(Markdown.render(message.text))
                                .font(.system(size: 13))
                                .foregroundStyle(.primary)
                                .textSelection(.enabled)
                        }
                        if let media = message.media, !media.isEmpty {
                            MediaStrip(model: model, items: media, side: 120)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                }
            }
            .background(mine ? AnyShapeStyle(.pink.opacity(0.3)) : AnyShapeStyle(.primary.opacity(0.1)),
                        in: .rect(cornerRadius: 15, style: .continuous))
            .contextMenu {
                Button("复制", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(message.text, forType: .string)
                }
                if !mine, let speak {
                    Button("朗读", systemImage: "speaker.wave.2", action: speak)
                }
            }
            if !mine { Spacer(minLength: 36) }
        }
        .transition(.scale(scale: 0.92, anchor: mine ? .bottomTrailing : .bottomLeading).combined(with: .opacity))
    }
}

// MARK: Pictures in the input

/// Small previews of the pictures that will go with the message, each with a button to take it back.
private struct AttachmentStrip: View {
    let model: AppModel

    var body: some View {
        if !model.attachments.isEmpty {
            HStack(spacing: 8) {
                ForEach(model.attachments) { item in
                    AttachmentThumb(item: item) { model.removeAttachment(item.id) }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            .transition(.scale(scale: 0.8, anchor: .bottomLeading).combined(with: .opacity))
        }
    }
}

private struct AttachmentThumb: View {
    let item: MediaItem
    var onRemove: () -> Void
    @State private var image: NSImage?

    var body: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(.black.opacity(0.2))
            .frame(width: 54, height: 54)
            .overlay {
                if let image { Image(nsImage: image).resizable().scaledToFill() }
            }
            .clipShape(.rect(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(.black.opacity(0.7), in: .circle)
                        .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .help("移除这张图片")
            }
            .padding(.top, 6)
            .padding(.trailing, 4)
            .task { image = NSImage(contentsOfFile: item.source) }
    }
}

/// Pictures dragged onto the input join the message.
private struct ImageDrop: ViewModifier {
    let model: AppModel
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.pink, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(Color.pink.opacity(0.08), in: .rect(cornerRadius: 20, style: .continuous))
                        .overlay {
                            Label(model.remainingImageSlots > 0 ? "松手添加图片" : "每条消息最多 \(Attachments.limit) 张图片",
                                  systemImage: "photo.badge.plus")
                                .font(.callout).foregroundStyle(.pink)
                        }
                        .allowsHitTesting(false)
                }
            }
            .animation(.snappy(duration: 0.15), value: targeted)
            .onDrop(of: [.fileURL, .image], isTargeted: $targeted) { providers in
                guard model.remainingImageSlots > 0 else { return false }
                var taken = false
                for provider in providers {
                    if provider.hasItemConformingToTypeIdentifier("public.file-url") {
                        taken = true
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            Task { @MainActor in model.attach(fileURLs: [url]) }
                        }
                    } else if provider.hasItemConformingToTypeIdentifier("public.image") {
                        taken = true
                        provider.loadDataRepresentation(forTypeIdentifier: "public.image") { data, _ in
                            guard let data else { return }
                            Task { @MainActor in model.attach(data: data) }
                        }
                    }
                }
                return taken
            }
    }
}

// MARK: Slash commands

extension View {
    /// ↑ ↓ choose, Tab completes, Esc empties the command first and only then closes the input.
    fileprivate func slashKeys(model: AppModel, onClose: @escaping () -> Void) -> some View {
        self
            .onKeyPress(.upArrow) { model.moveSlash(-1) ? .handled : .ignored }
            .onKeyPress(.downArrow) { model.moveSlash(1) ? .handled : .ignored }
            .onKeyPress(.tab) { model.completeSlash() ? .handled : .ignored }
            .onChange(of: model.draft) { model.slashSelection = 0 }
            .onExitCommand {
                if model.slashVisible { model.draft = "" } else { onClose() }
            }
    }
}

/// The list that opens above the input when the message starts with "/".
private struct SlashMenu: View {
    @Bindable var model: AppModel

    var body: some View {
        let commands = model.slashMatches
        if !commands.isEmpty {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 2) {
                        ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                            row(command, selected: index == min(model.slashSelection, commands.count - 1))
                                .id(command.id)
                                .onHover { if $0 { model.slashSelection = index } }
                                .onTapGesture { model.runSlash(command) }
                        }
                    }
                }
                .frame(height: CGFloat(min(5, commands.count)) * ChatOverlay.slashRow)
                .onChange(of: model.slashSelection) { _, new in
                    if commands.indices.contains(new) { withAnimation(.snappy(duration: 0.12)) { proxy.scrollTo(commands[new].id) } }
                }
            }
            .padding(.bottom, 4)
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private func row(_ command: SlashCommand, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Text(command.icon)
                .font(.system(size: 15))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.55), in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("/" + command.name).font(.system(size: 13, weight: .semibold))
                    Text(command.aliases.prefix(2).map { "/" + $0 }.joined(separator: " "))
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                Text(command.usage.map { "\(command.title) · \($0)" } ?? command.title)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if selected { Image(systemName: "return").font(.system(size: 10)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 8)
        .frame(height: ChatOverlay.slashRow - 2)
        .background(selected ? AnyShapeStyle(.pink.opacity(0.18)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12, style: .continuous))
        .contentShape(.rect)
    }
}
