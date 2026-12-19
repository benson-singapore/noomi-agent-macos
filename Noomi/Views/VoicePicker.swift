import SwiftUI

/// A select with type-to-filter, for voice catalogues too long for a menu.
struct VoicePicker: View {
    let voices: [SpeechVoice]
    @Binding var selection: String
    @State private var open = false

    var body: some View {
        LabeledContent("从目录选择") {
            Button {
                open = true
            } label: {
                HStack(spacing: 6) {
                    Text(voices.first { $0.id == selection }?.name ?? "自定义")
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                }
            }
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VoiceList(voices: voices, selected: selection) {
                    selection = $0
                    open = false
                }
            }
        }
    }
}

struct VoiceList: View {
    let voices: [SpeechVoice]
    let selected: String
    let onPick: (String) -> Void
    @State private var query: String
    @State private var hovered: String?
    @FocusState private var searching: Bool

    init(voices: [SpeechVoice], selected: String, query: String = "", onPick: @escaping (String) -> Void) {
        self.voices = voices
        self.selected = selected
        self.onPick = onPick
        _query = State(initialValue: query)
    }

    /// Every space-separated word must appear in the name or the ID.
    private var matches: [SpeechVoice] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return voices.filter { voice in
            words.allSatisfy {
                voice.name.localizedCaseInsensitiveContains($0) || voice.id.localizedCaseInsensitiveContains($0)
            }
        }
    }

    var body: some View {
        let matches = matches
        VStack(spacing: 0) {
            TextField("搜索名称或 ID，回车选第一个", text: $query)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .focused($searching)
                .onSubmit {
                    if let first = matches.first { onPick(first.id) }
                }
                .padding(10)
            Divider()
            if matches.isEmpty {
                ContentUnavailableView("没有匹配的音色", systemImage: "magnifyingglass")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(matches) { row($0).id($0.id) }
                        }
                        .padding(6)
                    }
                    .task { proxy.scrollTo(selected, anchor: .center) }
                }
            }
            Divider()
            Text("\(matches.count) / \(voices.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(6)
        }
        .frame(width: 340, height: 380)
        .onAppear { searching = true }
    }

    private func row(_ voice: SpeechVoice) -> some View {
        Button {
            onPick(voice.id)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(voice.name)
                    Text(voice.id)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer()
                if voice.id == selected {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(hovered == voice.id ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                        in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? voice.id : nil }
    }
}
