import SwiftUI

/// The round portrait used for every character in the wardrobe.
struct AvatarCard<Picture: View>: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                picture
                    .frame(width: 96, height: 96)
                    .background(.white)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(.quaternary, lineWidth: 1) }
                    .overlay { Circle().stroke(selected ? Color.pink : .clear, lineWidth: 3).padding(-4) }
                Text(title)
                    .font(.callout)
                    .foregroundStyle(selected ? Color.pink : .primary)
                    .lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The little heart on a look's picture.
struct FavoriteHeart: View {
    let store: LookStore
    let look: Look
    var size: CGFloat = 26

    var body: some View {
        let on = store.isFavorite(look)
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { store.toggleFavorite(look) }
        } label: {
            Image(systemName: on ? "heart.fill" : "heart")
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(on ? Color.pink : .white)
                .frame(width: size, height: size)
                .background(.black.opacity(on ? 0.12 : 0.35), in: .circle)
                .background(.ultraThinMaterial, in: .circle)
                .overlay(Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1))
                .scaleEffect(on ? 1.08 : 1)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .help(on ? "取消收藏" : "收藏")
        .accessibilityLabel(on ? "取消收藏" : "收藏")
    }
}

/// A row of pill-shaped tabs.
struct PillTabs: View {
    struct Item { var title: String; var symbol: String? = nil }
    var items: [Item]
    @Binding var selection: Int
    var glass = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                tab(item, selected: index == selection) { selection = index }
            }
        }
        .padding(3)
        // The tabs keep their full width; a crowded row must not wrap their titles.
        .fixedSize()
        .background(glass ? AnyShapeStyle(.white.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.7)), in: .capsule)
        .animation(.snappy(duration: 0.2), value: selection)
    }

    private func tab(_ item: Item, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol = item.symbol { Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(selected ? Color.pink : .secondary) }
                Text(item.title).font(.system(size: 12, weight: selected ? .semibold : .regular))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? Color.primary : .secondary)
            .background {
                if selected {
                    Capsule().fill(glass ? AnyShapeStyle(.white.opacity(0.35)) : AnyShapeStyle(.background))
                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// "All | Favourites" above the list.
struct FavoritesTabs: View {
    @Binding var favoritesOnly: Bool
    var count: Int
    var glass = false

    var body: some View {
        PillTabs(items: [.init(title: "全部"), .init(title: count > 0 ? "收藏 \(count)" : "收藏", symbol: "heart.fill")],
                 selection: Binding(get: { favoritesOnly ? 1 : 0 }, set: { favoritesOnly = $0 == 1 }), glass: glass)
    }
}

struct AudienceFilter: View {
    let store: LookStore

    var body: some View {
        Menu {
            Picker("年龄分级", selection: Binding(get: { store.audience }, set: { value in
                Task { await store.selectAudience(value) }
            })) {
                ForEach(store.audienceOptions) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Text(store.audienceOptions.first { $0.value == store.audience }?.label ?? "分级")
                .font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("年龄分级")
        .disabled(store.isLoading || store.audienceOptions.isEmpty)
    }
}

/// Picks which group the list shows, and opens the group editor.
struct GroupFilter: View {
    let store: LookStore
    @Binding var group: String?
    var glass = false
    @State private var managing = false

    var body: some View {
        Menu {
            Picker("分组", selection: $group) {
                Text("全部分组").tag(String?.none)
                ForEach(store.groups, id: \.self) { Text($0).tag(Optional($0)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if store.kind == .preset {
                Divider()
                Button("管理分组…") { managing = true }
            }
        } label: {
            Label(group ?? "分组", systemImage: "folder").font(.system(size: 12))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(glass ? AnyShapeStyle(.white.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.7)), in: .capsule)
        .sheet(isPresented: $managing) { GroupEditor(store: store) }
    }
}

/// Adds, renames and deletes the groups.
struct GroupEditor: View {
    let store: LookStore
    @Environment(\.dismiss) private var dismiss
    @State private var added = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("管理分组").font(.headline)
            ForEach(store.groups, id: \.self) { GroupRow(store: store, name: $0) }
            HStack {
                TextField("新分组名称", text: $added).onSubmit(add)
                Button("添加", action: add)
            }
            Text("改名后按回车生效。删除分组不会删除里面的形象。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("完成") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 300)
    }

    private func add() {
        if store.addGroup(added) { added = "" }
    }
}

private struct GroupRow: View {
    let store: LookStore
    let name: String
    @State private var text = ""

    var body: some View {
        HStack {
            TextField("分组名称", text: $text)
                .onSubmit { if !store.renameGroup(name, to: text) { text = name } }
            Button("删除", systemImage: "trash") { store.removeGroup(name) }
                .labelStyle(.iconOnly)
        }
        .onAppear { text = name }
    }
}

/// "Uploaded | Presets | Daily", the last only when daily looks are switched on.
struct SourceTabs: View {
    @Binding var source: WardrobeSource
    var showDaily: Bool
    var glass = false

    var body: some View {
        let sources: [WardrobeSource] = showDaily ? [.local, .preset, .daily] : [.local, .preset]
        let titles: [WardrobeSource: String] = [.local: "本地", .preset: "其他", .daily: "每日"]
        PillTabs(items: sources.map { .init(title: titles[$0] ?? "") },
                 selection: Binding(get: { sources.firstIndex(of: source) ?? 0 }, set: { source = sources[$0] }), glass: glass)
    }
}

/// When a card has to load its cover again.
struct CoverKey: Equatable {
    var look: Look
    var version: Int
}

struct LookCard: View {
    let store: LookStore
    let look: Look
    let selected: Bool
    let pick: () -> Void
    let showVideos: () -> Void
    @State private var image: NSImage?

    var body: some View {
        VStack(spacing: 6) {
            portrait
            Button("查看视频", systemImage: "play.circle", action: showVideos)
                .controlSize(.small)
        }
    }

    private var portrait: some View {
        ZStack(alignment: .top) {
            card
            // Sits on the picture's upper right edge; the picture itself is 96 points wide.
            FavoriteHeart(store: store, look: look)
                .frame(width: 96, height: 96, alignment: .topLeading)
                .offset(x: 70, y: 0)
        }
    }

    private var card: some View {
        AvatarCard(title: look.id == store.visibleLooks.first?.id ? "\(store.name(look)) · 最新" : store.name(look),
                   selected: selected, action: pick) {
            Color.white
                .overlay {
                    if let image = image ?? store.cachedPortrait(look) {
                        Image(nsImage: image).resizable().scaledToFill()
                    }
                }
                .overlay {
                    if store.downloadingID == look.id {
                        ProgressView().controlSize(.small).padding(8).background(.regularMaterial, in: .circle)
                    }
                }
        }
        .help(look.summary)
        .task(id: CoverKey(look: look, version: store.coverVersion)) {
            // The one shown stays until the new one is here.
            if let latest = await store.portrait(look) { image = latest }
        }
    }
}

/// Every clip of one look, playing side by side.
struct LookVideos: View {
    let store: LookStore
    let look: Look
    @Bindable var settings: AppSettings
    /// Has the model sort the clips into situations again; false when it could not.
    let retag: () async -> Bool
    let use: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var clips: [LookClip] = []
    @State private var loading = true
    @State private var sorting = false
    @State private var sortFailed = false
    @State private var managingGroups = false
    /// The size while an edge is being dragged, and what it was when the drag began.
    @State private var dragged: CGSize?
    @State private var resizeStart: CGSize?
    @State private var dragging = false
    @State private var zoom = LookVideo.defaultZoom
    @State private var focusY = LookVideo.defaultFocusY

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(store.name(look))的形象视频").font(.headline).lineLimit(1)
                Picker("每行列数", selection: $settings.prefs.clipColumns) {
                    ForEach(3...6, id: \.self) { Text("\($0) 列").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .padding(.leading, 8)
                .help("每行展示几个视频")
                Spacer()
                Button {
                    sorting = true
                    sortFailed = false
                    Task {
                        sortFailed = !(await retag())
                        clips = store.clips(look)
                        sorting = false
                    }
                } label: {
                    if sorting { ProgressView().controlSize(.small) } else { Text("重新分配") }
                }
                .disabled(clips.count < 2 || sorting)
                .help("让 AI 重新判断每段视频适合什么场景，每段最多两个")
            }
            HStack {
                if store.kind == .daily {
                    if let tags = look.feedTags, !tags.isEmpty {
                        Text(tags.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Picker("分组", selection: Binding(get: { store.grouping[look.id] },
                                                     set: { store.setGroup($0, of: look) })) {
                        Text("未分组").tag(String?.none)
                        ForEach(store.groups, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    .fixedSize()
                    Button("管理分组…") { managingGroups = true }
                        .padding(.trailing, 8)
                }
                framingControls
            }
            .sheet(isPresented: $managingGroups) { GroupEditor(store: store) }
            if sortFailed {
                Text("AI 没有给出可用的分配，请稍后再试，或在每段视频下面手动选择。")
                    .font(.footnote).foregroundStyle(.red)
            }
            Text(look.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(clipSide), spacing: 14), count: settings.prefs.clipColumns), spacing: 14) {
                ForEach(clips) { clip in
                    VStack(spacing: 6) {
                        AvatarView(url: clip.url, framing: clip.video.framing(for: clip.video.slots.first ?? .idle),
                                   headers: store.headers(for: clip.url), isVideo: true)
                            .frame(width: clipSide, height: clipSide)
                            .background(.white)
                            .clipShape(.rect(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
                        Text(clip.video.label).font(.caption).lineLimit(1)
                        sceneMenu(clip)
                    }
                }
            }
            .frame(width: size.width - 40)
            }
            .frame(maxHeight: .infinity)
            .overlay {
                if loading {
                    ProgressView("正在下载视频…")
                }
            }
            HStack {
                Spacer()
                Button("用这套形象") {
                    use()
                    dismiss()
                }
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .leading) { ResizeHandle(edge: .left, onResize: resize).frame(width: 8) }
        .overlay(alignment: .trailing) { ResizeHandle(edge: .right, onResize: resize).frame(width: 8) }
        .overlay(alignment: .bottom) { ResizeHandle(edge: .bottom, onResize: resize).frame(height: 8) }
        .overlay {
            ForEach([ChatResize.Edge.bottomLeft, .bottomRight], id: \.self) {
                CornerHandle(edge: $0, onResize: resize)
            }
        }
        .task {
            clips = store.clips(look)
            loading = false
            zoom = clips.first?.video.zoom ?? LookVideo.defaultZoom
            focusY = clips.first?.video.focusY ?? LookVideo.defaultFocusY
        }
    }

    /// As dragged now, else as dragged before, else the default; never larger than the screen.
    private var size: CGSize {
        dragged ?? fitted(CGSize(width: settings.prefs.clipWindowWidth ?? 728,
                                 height: settings.prefs.clipWindowHeight ?? 800))
    }

    private func fitted(_ size: CGSize) -> CGSize {
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        return CGSize(width: max(640, min(size.width, screen.width - 16)).rounded(),
                      height: max(480, min(size.height, screen.height - 60)).rounded())
    }

    private func resize(_ event: ChatResize) {
        switch event {
        case .begin:
            resizeStart = size
        case .drag(let edge, let dx, let dy):
            guard let start = resizeStart else { return }
            // A sheet stays centred, so it widens on both sides: twice the pointer's travel.
            dragged = fitted(CGSize(width: start.width + 2 * dx * edge.across, height: start.height + dy * edge.up))
        case .end:
            if let dragged {
                settings.prefs.clipWindowWidth = dragged.width
                settings.prefs.clipWindowHeight = dragged.height
            }
            dragged = nil
            resizeStart = nil
        }
    }

    /// What each video gets of the row.
    private var clipSide: CGFloat {
        let count = CGFloat(settings.prefs.clipColumns)
        return ((size.width - 40 - (count - 1) * 14) / count).rounded(.down)
    }

    /// Two sliders for the whole set: how large, and which part of the picture is in view.
    private var framingControls: some View {
        HStack(spacing: 16) {
            slider("放大", systemImage: "plus.magnifyingglass", value: $zoom, range: 1...2)
            let verticalPosition = Binding(get: { -focusY }, set: { focusY = -$0 })
            slider("向左上移，向右下移", systemImage: "arrow.up.and.down",
                   value: verticalPosition, range: -1...0.25)
            Button("默认") {
                zoom = LookVideo.defaultZoom
                focusY = LookVideo.defaultFocusY
                store.setFraming(look.id, zoom: nil, focusY: nil)
                clips = store.clips(look)
            }
            .disabled(clips.isEmpty || !clips.contains { $0.video.isAdjusted })
            .help("回到每个场景各自的默认取景")
        }
        .disabled(clips.isEmpty)
    }

    private func slider(_ title: String, systemImage: String, value: Binding<Double>,
                        range: ClosedRange<Double>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage).foregroundStyle(.secondary).help(title)
            Slider(value: value, in: range) { editing in
                dragging = editing
                if !editing { commitFraming() }
            }
            // Only while being dragged: setting the sliders up from the saved values is not a change.
            .onChange(of: value.wrappedValue) { if dragging { preview() } }
        }
    }

    /// Shows the sliders' values on the clips while they are dragged; nothing is saved yet.
    private func preview() {
        clips = clips.map { clip in
            var clip = clip
            clip.video.zoom = zoom
            clip.video.focusY = focusY
            clip.video.crop = nil
            return clip
        }
    }

    private func commitFraming() {
        store.setFraming(look.id, zoom: zoom, focusY: focusY)
        clips = store.clips(look)
    }
}

extension LookVideos {
    /// What a clip is for, changed by hand. A clip that has none is never played.
    fileprivate func sceneMenu(_ clip: LookClip) -> some View {
        Menu {
            ForEach(LookSlot.core + [nil] + LookSlot.extra.map(Optional.some), id: \.self) { slot in
                if let slot {
                    Toggle(slot.title, isOn: Binding(
                        get: { clip.video.slots.contains(slot) },
                        set: { on in
                            var slots = clip.video.slots.filter { $0 != slot }
                            if on { slots.append(slot) }
                            store.setSlots(look.id, clip: clip.id, slots)
                            clips = store.clips(look)
                        }))
                } else {
                    Divider()
                }
            }
        } label: {
            Text(clip.video.slots.isEmpty ? "未选场景（不会播放）" : clip.video.slots.map(\.title).joined(separator: " · "))
                .font(.caption2).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: min(150, clipSide))
    }
}

/// Cuts head and shoulders out of a full-length picture on a white background.
nonisolated enum Portrait {
    /// `crop` away from the main thread, which scrolling needs to itself.
    @concurrent static func load(_ data: Data) async -> NSImage? { crop(data) }

    static func crop(_ data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 600,
              ] as CFDictionary)
        else { return nil }
        let figure = bounds(of: image)
        let width = CGFloat(image.width), height = CGFloat(image.height)
        // A standing figure is cut at the waist; a picture already close up stays as it is.
        let side = min(min(width, height), max(figure.width * 1.1, figure.height * 0.36))
        let x = min(max(0, figure.midX - side / 2), width - side)
        let y = min(max(0, figure.minY - side * 0.04), height - side)
        let square = image.cropping(to: CGRect(x: x, y: y, width: side, height: side)) ?? image
        return NSImage(cgImage: square, size: NSSize(width: square.width, height: square.height))
    }

    /// Box around everything that is not near-white, in pixels from the top left.
    private static func bounds(of image: CGImage) -> CGRect {
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let size = 100
        var pixels = [UInt8](repeating: 255, count: size * size)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: size, height: size,
                                          bitsPerComponent: 8, bytesPerRow: size,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
            return true
        }
        let marked = (0..<size * size).filter { pixels[$0] < 235 }
        guard drawn, !marked.isEmpty else { return full }
        let columns = marked.map { $0 % size }, rows = marked.map { $0 / size }
        let sx = full.width / CGFloat(size), sy = full.height / CGFloat(size)
        return CGRect(x: CGFloat(columns.min()!) * sx, y: CGFloat(rows.min()!) * sy,
                      width: CGFloat(columns.max()! - columns.min()! + 1) * sx,
                      height: CGFloat(rows.max()! - rows.min()! + 1) * sy)
    }
}
