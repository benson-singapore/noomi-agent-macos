import SwiftUI
import UniformTypeIdentifiers

/// A still of an outfit for cards: the cover made from (or picked for) it.
struct OutfitCover: View {
    let library: AvatarLibrary
    let outfit: Outfit
    @State private var image: NSImage?

    var body: some View {
        Group {
            Color.white.overlay {
                GeometryReader { box in
                    if let image {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: box.size.width, height: box.size.height, alignment: .top)
                            .clipped()
                    } else if outfit.isBuiltIn {
                        Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                            .frame(width: box.size.width, height: box.size.height)
                    } else {
                        ProgressView().controlSize(.small).frame(width: box.size.width, height: box.size.height)
                    }
                }
            }
        }
        .task(id: outfit.coverFile) {
            if outfit.isBuiltIn {
                image = library.coverURL(outfit).flatMap { try? Data(contentsOf: $0) }.flatMap(Portrait.crop)
                return
            }
            if outfit.coverFile == nil { await library.makeCover(for: outfit.id) }
            image = library.coverURL(outfit).flatMap { NSImage(contentsOf: $0) }
        }
    }
}

private struct OutfitRef: Identifiable { let id: String }

/// The outfits the user uploaded, each with its own actions and expressions.
struct LocalWardrobe: View {
    let model: AppModel
    @State private var editing: OutfitRef?
    @State private var error = ""
    @State private var busy = false
    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    private var library: AvatarLibrary { model.avatars }
    private var current: String { model.settings.prefs.outfitID }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("我的形象").font(.headline).padding(.leading, 10)
                Text(current == Outfit.dailyID || current == Outfit.presetID
                     ? "正在使用\(current == Outfit.dailyID ? "每日" : "其他")形象，点下面任意一套换成本地形象" : "共 \(library.outfits.count) 套")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(library.outfits) { outfit in
                        VStack(spacing: 6) {
                            AvatarCard(title: outfit.name, selected: current == outfit.id) {
                                model.settings.prefs.outfitID = outfit.id
                            } picture: {
                                OutfitCover(library: library, outfit: outfit).allowsHitTesting(false)
                            }
                            Button(actionTitle(outfit), systemImage: "film.stack") {
                                editing = OutfitRef(id: outfit.id)
                            }
                            .controlSize(.small)
                        }
                    }
                    VStack(spacing: 6) {
                        AvatarCard(title: "添加形象", selected: false, action: add) {
                            Group {
                                if busy { ProgressView().controlSize(.small) } else { Image(systemName: "plus").font(.title) }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.quaternary)
                        }
                        .disabled(busy)
                        Color.clear.frame(height: 22)
                    }
                }
                Text("支持视频（mp4 / mov）、GIF 和静态图片，画面会裁成圆形。添加后点“动作素材”，可以再给这套衣服上传更多动作和表情，她会按场景轮流播放。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
        }
        .sheet(item: $editing) { ref in
            OutfitEditor(model: model, id: ref.id)
        }
    }

    private func actionTitle(_ outfit: Outfit) -> String {
        if outfit.isBuiltIn { return "查看视频（\(outfit.actions.count)）" }
        return outfit.actions.isEmpty ? "动作素材" : "动作素材 \(outfit.actions.count)"
    }

    private func add() {
        guard let url = AvatarLibrary.pickMedia(message: "选择这套形象的封面或待机素材（视频、GIF 或图片）").first else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let outfit = try await library.addOutfit(from: url)
                model.settings.prefs.outfitID = outfit.id
                // Straight on to adding its actions.
                editing = OutfitRef(id: outfit.id)
            } catch {
                self.error = "导入失败：\(error.localizedDescription)"
            }
        }
    }
}

/// One outfit's standby media, cover and actions.
struct OutfitEditor: View {
    let model: AppModel
    let id: String
    @Environment(\.dismiss) private var dismiss
    @State private var problems: [String] = []
    @State private var busy = false
    @State private var confirmDelete = false
    @State private var targeted = false
    @State private var sorting = false
    @State private var sortFailed = false

    private var library: AvatarLibrary { model.avatars }

    var body: some View {
        let outfit = library.outfit(id)
        VStack(alignment: .leading, spacing: 14) {
            if outfit.isBuiltIn {
                HStack {
                    Text("\(outfit.name)的形象视频").font(.headline)
                    Spacer()
                    retagButton(outfit)
                }
                framingControls(outfit)
                sortHint
                ScrollView { actionTiles(outfit) }
                    .frame(height: 380)
            } else {
                HStack {
                    TextField("名称", text: Binding(get: { outfit.name }, set: { library.rename(id, to: $0) }))
                        .textFieldStyle(.roundedBorder)
                        .font(.headline)
                    Button("删除这套形象", role: .destructive) { confirmDelete = true }
                }
                main(outfit)
                Divider()
                actions(outfit)
            }
            if !problems.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(problems, id: \.self) { Text($0) }
                }
                .font(.caption).foregroundStyle(.red)
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("用这套形象") {
                    model.settings.prefs.outfitID = id
                    dismiss()
                }
                Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 600)
        .confirmationDialog("删除“\(outfit.name)”？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                if model.settings.prefs.outfitID == id { model.settings.prefs.outfitID = Outfit.builtInID }
                library.delete(id)
                dismiss()
            }
        } message: {
            Text("这套形象的封面和所有动作素材都会被删除。")
        }
    }

    // MARK: Standby

    private func main(_ outfit: Outfit) -> some View {
        HStack(alignment: .top, spacing: 16) {
            OutfitCover(library: library, outfit: outfit)
                .frame(width: 84, height: 84)
                .clipShape(.circle)
                .overlay { Circle().strokeBorder(.quaternary) }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("待机素材").font(.callout.weight(.medium))
                    Text(outfit.idleFile.map { kind(of: $0) } ?? "")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("更换…") { replace { try await library.replaceIdle($0, for: id) } }
                    Button("更换封面…") { cover() }
                }
                HStack {
                    Text("说话时").font(.callout.weight(.medium))
                    Text(outfit.speakingFile == nil ? "沿用待机画面" : "使用单独的素材")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(outfit.speakingFile == nil ? "选择…" : "更换…") {
                        replace { try await library.setSpeakingMedia($0, for: id) }
                    }
                    if outfit.speakingFile != nil {
                        Button("清除") { replace(url: nil) { _ in try await library.setSpeakingMedia(nil, for: id) } }
                    }
                }
                Text("没有动作素材时，她始终播放待机素材；封面只在这里和换装列表里显示。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func kind(of file: String) -> String {
        let type = UTType(filenameExtension: (file as NSString).pathExtension)
        if type?.conforms(to: .movie) == true { return "视频" }
        if type?.conforms(to: .gif) == true { return "GIF" }
        return "图片"
    }

    // MARK: Actions

    private func actions(_ outfit: Outfit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("动作与表情").font(.callout.weight(.medium))
                Text("\(outfit.actions.count) 段").font(.caption).foregroundStyle(.secondary)
                Spacer()
                retagButton(outfit)
                Button("添加素材…", systemImage: "plus") {
                    let urls = AvatarLibrary.pickMedia(multiple: true, message: "选择动作或表情素材，可以多选（视频、GIF、图片）")
                    add(urls)
                }
            }
            Text("她会按场景轮流播放：待机/说话、思考、工作、开心、伸懒腰、撒娇、展示。导入时按文件名猜了场景，可以在每段下面修改；一个场景有几段就轮着播。")
                .font(.caption).foregroundStyle(.secondary)
            framingControls(outfit)
            sortHint
            ScrollView {
                if outfit.actions.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "square.and.arrow.down").font(.title2).foregroundStyle(.secondary)
                        Text("把视频、GIF 或图片拖到这里，或点“添加素材”").font(.callout).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 150)
                } else {
                    actionTiles(outfit)
                }
            }
            .frame(height: 300)
            .padding(8)
            .background(targeted ? Color.pink.opacity(0.12) : Color.clear, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(targeted ? Color.pink : Color.secondary.opacity(0.25),
                                                                     style: StrokeStyle(lineWidth: 1, dash: targeted ? [] : [5])) }
            .dropDestination(for: URL.self, action: { urls, _ in
                add(urls)
                return true
            }, isTargeted: { targeted = $0 })
        }
    }

    private func actionTiles(_ outfit: Outfit) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 16) {
            ForEach(outfit.actions) { clip in tile(clip, outfit: outfit) }
        }
        .padding(2)
    }

    private func tile(_ clip: OutfitClip, outfit: Outfit) -> some View {
        VStack(spacing: 5) {
            AvatarView(url: library.mediaFileURL(clip.file, for: outfit), framing: outfit.framing)
                .frame(width: 150, height: 150)
                .background(.white)
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary) }
                .overlay(alignment: .topTrailing) {
                    if !outfit.isBuiltIn {
                        Button { library.removeClip(clip.id, from: id) } label: {
                            Image(systemName: "trash").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(.black.opacity(0.5), in: .circle)
                        }
                        .buttonStyle(.plain)
                        .padding(6)
                        .help("删除这段素材")
                    }
                }
            Text(clip.name).font(.caption).lineLimit(1).frame(width: 150)
            sceneMenu(clip)
        }
    }

    // MARK: Framing and sorting

    /// Two sliders for all of the outfit's media: how large, and which part of the picture is in view.
    private func framingControls(_ outfit: Outfit) -> some View {
        let zoom = Binding(get: { outfit.zoom ?? Outfit.defaultZoom },
                           set: { library.setFraming(id, zoom: $0, focusY: library.outfit(id).focusY, persist: false) })
        let focus = Binding(get: { outfit.focusY ?? Outfit.defaultFocusY },
                            set: { library.setFraming(id, zoom: library.outfit(id).zoom, focusY: $0, persist: false) })
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary).help("放大")
                    Slider(value: zoom, in: 1...2) { if !$0 { library.persist() } }
                }
                HStack(spacing: 6) {
                    // To the right the picture moves up, so more of the lower body shows.
                    Image(systemName: "arrow.up.and.down").foregroundStyle(.secondary).help("上下移动")
                    Slider(value: focus, in: 0...1) { if !$0 { library.persist() } }
                }
                Button("默认") { library.setFraming(id, zoom: nil, focusY: nil) }
                    .disabled(!outfit.isAdjusted)
            }
            if (outfit.zoom ?? Outfit.defaultZoom) <= 1.001 {
                Text("放大之后才能上下移动。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func retagButton(_ outfit: Outfit) -> some View {
        Button {
            sorting = true
            sortFailed = false
            Task {
                sortFailed = !(await model.retag(outfit: id))
                sorting = false
            }
        } label: {
            if sorting { ProgressView().controlSize(.small) } else { Text("重新分配") }
        }
        .disabled(outfit.actions.count < 2 || sorting)
        .help("让 AI 重新判断每段视频适合什么场景，每段最多两个")
    }

    @ViewBuilder private var sortHint: some View {
        if sortFailed {
            Text("AI 没有给出可用的分配，请稍后再试，或在每段视频下面手动选择。")
                .font(.caption).foregroundStyle(.red)
        }
    }

    private func sceneMenu(_ clip: OutfitClip) -> some View {
        Menu {
            ForEach(LookSlot.core + [nil] + LookSlot.extra.map(Optional.some), id: \.self) { slot in
                if let slot {
                    Toggle(slot.title, isOn: Binding(
                        get: { clip.slots.contains(slot) },
                        set: { on in
                            var slots = clip.slots.filter { $0 != slot }
                            if on { slots.append(slot) }
                            library.setScenes(slots, of: clip.id, in: id)
                        }))
                } else {
                    Divider()
                }
            }
        } label: {
            Text(clip.slots.isEmpty ? "未选场景（不会播放）" : clip.slots.map(\.title).joined(separator: " · "))
                .font(.caption2).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .frame(maxWidth: 150)
    }

    // MARK: Importing

    private func add(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        busy = true
        problems = []
        Task {
            defer { busy = false }
            problems = await library.addClips(urls, to: id)
        }
    }

    private func replace(_ work: @escaping (URL) async throws -> Void) {
        guard let url = AvatarLibrary.pickMedia().first else { return }
        replace(url: url, work)
    }

    private func replace(url: URL?, _ work: @escaping (URL) async throws -> Void) {
        busy = true
        problems = []
        Task {
            defer { busy = false }
            do { try await work(url ?? URL(fileURLWithPath: "/")) } catch { problems = [error.localizedDescription] }
        }
    }

    private func cover() {
        guard let url = AvatarLibrary.pickPicture() else { return }
        replace(url: url) { try await library.setCover($0, for: id) }
    }
}
