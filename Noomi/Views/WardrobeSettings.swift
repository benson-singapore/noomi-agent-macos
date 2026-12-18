import SwiftUI

/// Once daily looks are loading, this tab is their gallery; until then it offers local outfits.
struct WardrobeSettings: View {
    let model: AppModel
    @State private var error = ""
    @State private var showConnection = false
    @State private var pulled = false
    @State private var viewing: Look?

    private var looks: LookStore { model.looks }
    private var inUse: Bool { model.settings.prefs.outfitID == Outfit.dailyID }
    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    var body: some View {
        ScrollView {
            // Lazy, so older looks are only fetched once the bottom is scrolled to.
            LazyVStack(alignment: .leading, spacing: 10) {
                quickKey
                if looks.isReady {
                    gallery
                } else {
                    title("每日形象")
                    box { connection }
                    title("本地形象").padding(.top, 10)
                    box { local }
                }
            }
            .padding(20)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
            // Pulling down past the top reloads.
            if offset < -50, !pulled {
                pulled = true
                Task { await looks.refresh() }
            } else if offset > -5 {
                pulled = false
            }
        }
        .onAppear { Task { if looks.isConfigured { await looks.refresh() } } }
        .sheet(item: $viewing) { look in
            LookVideos(store: looks, look: look) { choose(look) }
        }
    }

    // MARK: Quick wardrobe

    /// The shortcut that brings up a card of all looks wherever the pointer is.
    @ViewBuilder private var quickKey: some View {
        @Bindable var settings = model.settings
        HStack {
            Toggle("快捷键快速换装", isOn: $settings.prefs.wardrobeHotKey)
            Spacer()
            if settings.prefs.wardrobeHotKey {
                ShortcutRecorder(code: $settings.prefs.wardrobeKeyCode, modifiers: $settings.prefs.wardrobeKeyModifiers,
                                 label: $settings.prefs.wardrobeKeyLabel)
                Button("恢复默认") {
                    settings.prefs.wardrobeKeyCode = 13
                    settings.prefs.wardrobeKeyModifiers = 6144
                    settings.prefs.wardrobeKeyLabel = "⌃⌥W"
                }
            }
        }
        if settings.prefs.wardrobeHotKey {
            if model.wardrobeKeyConflict {
                Text("这个组合已被别的程序占用，请换一个。").font(.caption).foregroundStyle(.red)
            } else {
                Text("按下后在鼠标位置弹出毛玻璃卡片，点哪套就换哪套，右上角可以刷新最新形象；点空白处或按 Esc 收起。右键菜单里也有“快速换装”。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Divider().padding(.vertical, 4)
    }

    // MARK: Daily looks

    /// How the day's videos are picked.
    @ViewBuilder private var clipOptions: some View {
        @Bindable var settings = model.settings
        HStack {
            Text("视频选择").font(.callout)
            Picker("", selection: $settings.prefs.clipMode) {
                ForEach(ClipMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if settings.prefs.clipMode == .smart {
                Button("让 AI 重新分配") { model.tagClipsIfNeeded(force: true) }
                    .help("按视频文件名，请 AI 判断每段视频适合什么场景")
            }
            Spacer()
        }
        Text(settings.prefs.clipMode == .smart
             ? "AI 会根据视频文件名，决定思考、工作、开心、撒娇、展示等场景各用哪些视频；一套形象只问一次。"
             : "不管她在做什么，每隔十几秒随机换一段今天的视频。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var gallery: some View {
        HStack(alignment: .firstTextBaseline) {
            title("形象库")
            Text(status)
                .font(.caption)
                .foregroundStyle(looks.error == nil ? Color.secondary : .red)
                .lineLimit(2)
            Spacer()
            if looks.isLoading { ProgressView().controlSize(.small) }
            if let newest = looks.looks.first, looks.pickedAt != nil || !inUse {
                Button("换回今日") { choose(newest) }
            }
            Button("刷新", systemImage: "arrow.clockwise") { Task { await looks.refresh() } }
                .labelStyle(.iconOnly)
                .disabled(looks.isLoading)
        }
        if inUse { clipOptions }
        box {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(looks.looks) { look in
                    LookCard(store: looks, look: look, selected: inUse && look.id == looks.activeID,
                             pick: { choose(look) }, showVideos: { viewing = look })
                }
            }
        }
        DisclosureGroup("接口设置", isExpanded: $showConnection) {
            box { connection }.padding(.top, 8)
        }
        .padding(.horizontal, 4)
        if looks.nextOffset > 0 {
            Button(looks.isLoading ? "正在加载…" : "加载更多") { Task { await looks.loadMore() } }
                .buttonStyle(.link)
                .frame(maxWidth: .infinity)
                // A new identity per page, so a still-visible loader asks again.
                .id(looks.nextOffset)
                .onAppear { Task { await looks.loadMore() } }
        }
    }

    private var status: String {
        if let error = looks.error { return error }
        let note = looks.lastRefresh == nil ? nil : looks.note
        if looks.pickedAt != nil { return "手动挑选中，明天 12:05 换回当日" + (note.map { " · \($0)" } ?? "") }
        if let note { return note }
        guard let date = looks.lastRefresh else { return "每天 12:05 换上当日形象" }
        let time = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                                   locale: Locale(identifier: "zh_CN")))
        return "每天 12:05 更新 · 上次 \(time)"
    }

    private func choose(_ look: Look) {
        model.settings.prefs.outfitID = Outfit.dailyID
        Task { await looks.pick(look) }
    }

    @ViewBuilder private var connection: some View {
        @Bindable var settings = model.settings
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("接口地址") {
                TextField("接口地址", text: $settings.prefs.looksURL).labelsHidden()
            }
            LabeledContent("API Key") {
                SecureField("API Key", text: $settings.looksAPIKey, prompt: Text("保存在钥匙串")).labelsHidden()
            }
            if !looks.isReady {
                HStack {
                    Button("加载每日形象") {
                        settings.prefs.outfitID = Outfit.dailyID
                        Task { await looks.refresh() }
                    }
                    .disabled(!looks.isConfigured || looks.isLoading)
                    if looks.isLoading { ProgressView().controlSize(.small) }
                    if let message = looks.error {
                        Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                    }
                }
            }
        }
    }

    // MARK: Local outfits

    @ViewBuilder private var local: some View {
        let prefs = model.settings.prefs
        let selected = model.avatars.outfit(prefs.outfitID)
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(model.avatars.outfits) { outfit in
                    AvatarCard(title: outfit.name, selected: prefs.outfitID == outfit.id) {
                        model.settings.prefs.outfitID = outfit.id
                    } picture: {
                        AvatarView(url: model.avatars.mediaURL(outfit, speaking: false))
                            .allowsHitTesting(false)
                    }
                }
                AvatarCard(title: "添加形象", selected: false, action: add) {
                    Image(systemName: "plus")
                        .font(.title)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.quaternary)
                }
            }
            if prefs.outfitID == selected.id, !selected.isBuiltIn {
                Divider()
                TextField("名称", text: Binding(
                    get: { selected.name },
                    set: { model.avatars.rename(selected.id, to: $0) }))
                HStack {
                    Text(selected.speakingFile == nil ? "说话时：沿用待机画面" : "说话时：使用单独的视频/图片")
                    Spacer()
                    Button("选择说话素材…") { chooseSpeaking(selected.id) }
                    if selected.speakingFile != nil {
                        Button("清除") { attempt { try model.avatars.setSpeakingMedia(nil, for: selected.id) } }
                    }
                }
                Button("删除这个形象", role: .destructive) {
                    model.avatars.delete(selected.id)
                    model.settings.prefs.outfitID = Outfit.builtInID
                }
            }
            Text("支持短视频、图片和 GIF，画面会裁成圆形。")
                .font(.caption)
                .foregroundStyle(.secondary)
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
    }

    // MARK: Pieces

    /// Matches the headers and cards of the grouped forms on the other tabs.
    private func title(_ text: String) -> some View {
        Text(text).font(.headline).padding(.horizontal, 10)
    }

    private func box(@ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
    }

    private func add() {
        guard let url = AvatarLibrary.pickMedia() else { return }
        attempt { model.settings.prefs.outfitID = try model.avatars.addOutfit(from: url).id }
    }

    private func chooseSpeaking(_ id: String) {
        guard let url = AvatarLibrary.pickMedia() else { return }
        attempt { try model.avatars.setSpeakingMedia(url, for: id) }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            error = ""
        } catch {
            self.error = "导入失败：\(error.localizedDescription)"
        }
    }
}
