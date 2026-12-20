import AppKit
import SwiftUI

struct HistoryView: View {
    let model: AppModel
    @State private var search = ""
    @State private var draft = ""
    @State private var pendingDelete: ChatSession?

    private var sessions: [ChatSession] {
        guard !search.isEmpty else { return model.chats.sessions }
        return model.chats.sessions.filter { session in
            session.title.localizedCaseInsensitiveContains(search)
                || session.messages.contains { $0.text.localizedCaseInsensitiveContains(search) }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(sessions, selection: selection) { session in
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).lineLimit(1)
                    Text(session.updatedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .tag(session.id)
                .contextMenu {
                    Button("删除会话", role: .destructive) { pendingDelete = session }
                }
            }
            .scrollContentBackground(.hidden)
            .searchable(text: $search, placement: .sidebar, prompt: "搜索聊天内容")
            .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        } detail: {
            VStack(spacing: 0) {
                messages
                composer
            }
            .navigationTitle(model.chats.current.title)
            .toolbar {
                Button("删除会话", systemImage: "trash") { pendingDelete = model.chats.current }
                Button("新会话", systemImage: "square.and.pencil") { model.newSession() }
            }
        }
        .containerBackground(.clear, for: .window)
        .background {
            Color.clear
                .glassEffect(.regular, in: .rect(cornerRadius: 16))
                .ignoresSafeArea()
        }
        .confirmationDialog("删除“\(pendingDelete?.title ?? "")”？此操作无法撤销。",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } })) {
            Button("删除", role: .destructive) {
                if let session = pendingDelete {
                    if session.id == model.chats.currentID { model.dismissBubble() }
                    model.chats.delete(session.id)
                }
            }
        }
    }

    private var selection: Binding<UUID?> {
        Binding(get: { model.chats.currentID }, set: { if let id = $0 { model.selectSession(id) } })
    }

    private var messages: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                ForEach(model.chats.current.messages) { message in
                    MessageRow(model: model, message: message) { model.tts.speak(message.text) }
                    if let reply = model.streamingReply, reply.questionID == message.id {
                        MessageRow(model: model, message: ChatMessage(role: .assistant, text: reply.text.isEmpty && reply.media.isEmpty ? "…" : reply.text,
                                                                     media: reply.media.isEmpty ? nil : reply.media))
                    }
                }
            }
            .padding(16)
        }
        .defaultScrollAnchor(.bottom)
        .id(model.chats.currentID)
    }

    private var composer: some View {
        HStack {
            TextField("继续聊…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .onSubmit(send)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.quaternary, in: .rect(cornerRadius: 8))
            if (model.isGenerating || model.tts.isSpeaking), draft.isEmpty {
                Button("停止") { model.stop() }
            } else {
                Button("发送", action: send)
            }
        }
        .padding(12)
    }

    private func send() {
        let text = draft
        draft = ""
        model.send(text)
    }
}

private struct MessageRow: View {
    let model: AppModel
    let message: ChatMessage
    var onSpeak: (() -> Void)?

    var body: some View {
        let mine = message.role == .user
        HStack {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 6) {
                    if !message.text.isEmpty {
                        Text(Markdown.render(message.text))
                            .contextMenu {
                                Button("复制", systemImage: "doc.on.doc") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(message.text, forType: .string)
                                }
                            }
                    }
                    if let media = message.media, !media.isEmpty {
                        MediaStrip(model: model, items: media, side: 180)
                    }
                }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(mine ? AnyShapeStyle(.pink.opacity(0.22)) : AnyShapeStyle(.quaternary),
                                in: .rect(cornerRadius: 14))
                HStack(spacing: 8) {
                    Text(message.date.formatted(date: .omitted, time: .shortened))
                    if !mine, let onSpeak {
                        Button("朗读", systemImage: "speaker.wave.2", action: onSpeak)
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            if !mine { Spacer(minLength: 60) }
        }
    }
}
