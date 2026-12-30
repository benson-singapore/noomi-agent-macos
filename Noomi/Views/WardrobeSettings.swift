import SwiftUI

/// Local outfits and preset looks; with daily looks switched on, their gallery as well.
struct WardrobeSettings: View {
    let model: AppModel
    @State private var showConnection = false
    @State private var pulled = false
    @State private var viewing: Look?

    /// The store behind the chosen tab.
    private var looks: LookStore { source == .preset ? model.presets : model.looks }
    private var inUse: Bool { model.settings.prefs.outfitID == looks.outfitID }
    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    var body: some View {
        ScrollView {
            // Lazy, so older looks are only fetched once the bottom is scrolled to.
            LazyVStack(alignment: .leading, spacing: 10) {
                quickKey
                dailySwitch
                sourcePicker
                if source == .local {
                    LocalWardrobe(model: model)
                } else if source == .preset || looks.isReady {
                    // A new identity per store, so cards do not keep each other's pictures.
                    Group { gallery }.id(source)
                } else {
                    title("每日形象")
                    box { connection }
                }
            }
            .padding(20)
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
            // Pulling down past the top reloads.
            if offset < -50, !pulled, source != .local {
                pulled = true
                Task { await looks.refresh() }
            } else if offset > -5 {
                pulled = false
            }
        }
        .task(id: source) { if source != .local, looks.refreshesOnOpen { await looks.refresh() } }
        .task(id: looks.looks.map(\.id)) { await model.nameLooks() }
        .sheet(item: $viewing) { look in
            LookVideos(store: looks, look: look, settings: model.settings, retag: { await model.retag(look, in: looks) }) { choose(look) }
        }
    }

    private var source: WardrobeSource {
        let chosen = model.settings.prefs.wardrobeSource
        return chosen == .daily && !model.settings.prefs.usesDailyLooks ? .local : chosen
    }

    private static let guide = URL(string: "https://github.com/benson-singapore/noomi-agent-macos/blob/main/docs/daily-looks-api.md")!

    /// Daily looks need a server of the user's own, so they are off to begin with.
    @ViewBuilder private var dailySwitch: some View {
        HStack {
            Toggle("开启每日形象（接口）", isOn: Binding(
                get: { model.settings.prefs.usesDailyLooks },
                set: { enabled in
                    model.settings.prefs.setDailyLooks(enabled)
                    if enabled, model.looks.isConfigured { Task { await model.looks.refresh() } }
                }))
            Spacer()
            Link("查看对接文档", destination: Self.guide)
                .buttonStyle(.bordered)
        }
        Text("从 Noomi Moments 加载每日形象。在接口设置中填写访问 Token。")
            .font(.caption).foregroundStyle(.secondary)
        Divider().padding(.vertical, 4)
    }

    /// Uploaded outfits, the presets or the daily looks.
    @ViewBuilder private var sourcePicker: some View {
        @Bindable var settings = model.settings
        Picker("", selection: Binding(get: { source }, set: { settings.prefs.wardrobeSource = $0 })) {
            ForEach(WardrobeSource.allCases.filter { $0 != .daily || settings.prefs.usesDailyLooks }) {
                Text($0.title).tag($0)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.bottom, 4)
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
                    let defaults = Preferences()
                    var prefs = settings.prefs
                    prefs.wardrobeKeyCode = defaults.wardrobeKeyCode
                    prefs.wardrobeKeyModifiers = defaults.wardrobeKeyModifiers
                    prefs.wardrobeKeyLabel = defaults.wardrobeKeyLabel
                    settings.prefs = prefs
                }
            }
        }
        if settings.prefs.wardrobeHotKey {
            if model.wardrobeKeyConflict {
                Text("这个组合已被别的程序占用，请换一个。").font(.caption).foregroundStyle(.red)
            } else {
                Text("按下后在鼠标位置弹出毛玻璃卡片，点哪套就换哪套\(settings.prefs.usesDailyLooks ? "，右上角可以刷新最新形象" : "")；点空白处或按 Esc 收起。右键菜单里也有“快速换装”。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        HStack {
            Toggle("快捷键表情预览", isOn: $settings.prefs.previewShortcut.enabled)
            Spacer()
            if settings.prefs.previewShortcut.enabled {
                ShortcutRecorder(code: $settings.prefs.previewShortcut.code, modifiers: $settings.prefs.previewShortcut.modifiers,
                                 label: $settings.prefs.previewShortcut.label)
                Button("恢复默认") { settings.prefs.previewKey = nil }
            }
        }
        if settings.prefs.previewShortcut.enabled {
            if model.previewKeyConflict {
                Text("这个组合已被别的程序占用，请换一个。").font(.caption).foregroundStyle(.red)
            } else {
                Text("按下后在屏幕正中间用大圆圈预览当前形象的动作，← → 切换；点动作名会在底部排出所有动作的动态画面，可以左右拖动、点选；拖动边缘调整圆圈大小，拖动中间移动圆圈。↑ ↓ 或滚动移动画面，⌘+ ⌘- 或双指捏合缩放画面，⌘0 恢复默认，桌面上的她会同步，每套形象分别记住；也可以点圆圈里的调节按钮用滑块调；点空白处或按 Esc 收起。")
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
             : "不管她在做什么，每隔十几秒随机换一段这套形象的视频。")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var gallery: some View {
        @Bindable var settings = model.settings
        HStack(alignment: .center, spacing: 10) {
            title("形象库")
            FavoritesTabs(favoritesOnly: $settings.prefs.wardrobeFavoritesOnly, count: looks.favoriteCount)
            if source == .daily { AudienceFilter(store: looks) }
            GroupFilter(store: looks, group: Binding(get: { looks.selectedGroup }, set: { looks.selectedGroup = $0 }))
            Text(status)
                .font(.caption)
                .foregroundStyle(looks.error == nil ? Color.secondary : .red)
                .lineLimit(2)
            Spacer()
            if looks.isLoading { ProgressView().controlSize(.small) }
            if source == .daily, let newest = looks.visibleLooks.first, looks.activeID != newest.id || !inUse {
                Button("换回今日") { choose(newest) }
            }
            Button("刷新", systemImage: "arrow.clockwise") { Task { await looks.refresh() } }
                .labelStyle(.iconOnly)
                .disabled(looks.isLoading)
        }
        if inUse { clipOptions }
        box {
            let shown = looks.listed(favoritesOnly: settings.prefs.wardrobeFavoritesOnly,
                                     group: looks.selectedGroup)
            if looks.visibleLooks.isEmpty {
                Text(looks.error ?? (looks.isLoading ? "正在拉取形象…" : "当前分级没有可播放的形象。"))
                    .font(.callout).foregroundStyle(looks.error == nil ? Color.secondary : .red)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else if shown.isEmpty, looks.selectedGroup != nil {
                Text(source == .daily ? "当前筛选没有匹配的形象。"
                    : "这个分组里还没有形象。在“全部分组”里点形象下面的“查看视频”，就可以把它分到这里。")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else if shown.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "heart").font(.title2).foregroundStyle(.secondary)
                    Text("还没有收藏的形象").font(.callout)
                    Text("在“全部”里点形象右上角的爱心，它就会出现在这里。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(shown) { look in
                        LookCard(store: looks, look: look, selected: inUse && look.id == looks.activeID,
                                 pick: { choose(look) }, showVideos: { viewing = look })
                    }
                }
            }
        }
        if source == .daily {
            DisclosureGroup("接口设置", isExpanded: $showConnection) {
                box { connection }.padding(.top, 8)
            }
            .padding(.horizontal, 4)
        }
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
        if let status = looks.status { return status }
        let note = looks.lastRefresh == nil ? nil : looks.note
        if let note { return note }
        guard let date = looks.lastRefresh else { return "点刷新拉取最新形象" }
        let time = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened,
                                                   locale: Locale(identifier: "zh_CN")))
        return "上次刷新 \(time)"
    }

    private func choose(_ look: Look) {
        let store = looks
        model.settings.prefs.outfitID = store.outfitID
        Task { await store.pick(look) }
    }

    @ViewBuilder private var connection: some View {
        @Bindable var settings = model.settings
        VStack(alignment: .leading, spacing: 10) {
            LabeledContent("接口地址") {
                Text(LookStore.dailyServiceURL).textSelection(.enabled)
            }
            LabeledContent("访问 Token") {
                SecureField("访问 Token", text: $settings.looksAPIKey, prompt: Text("保存在钥匙串")).labelsHidden()
            }
            if !looks.isReady {
                Text("访问 Token 在 Noomi Moments 后台的「访问凭证」中创建。")
                    .font(.caption).foregroundStyle(.secondary)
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
}
