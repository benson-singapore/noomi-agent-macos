import AppKit
import Observation
import SwiftUI

@Observable
final class WardrobeState {
    var visible = false
    var source: WardrobeSource = .local
    /// 0 → 1 while the card pops in.
    var amount = 0.0
    var message = ""
    /// What is typed into the search field.
    var query = ""
}

/// A frosted card of every look, opened by a shortcut: pick one and she changes.
final class WardrobePanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let panel = FloatingPanel()
    private let state = WardrobeState()
    private var hideTask: Task<Void, Never>?
    private var clickMonitors: [Any] = []
    private var keyMonitor: Any?
    private var observing = false
    private static let positionKey = "wardrobePanelPosition"

    /// The fewest columns, which the header needs the width of.
    static let columns = 5
    static let cell: CGFloat = 104
    static let spacing: CGFloat = 10
    static let margin: CGFloat = 18
    static let header: CGFloat = 48
    static let maxRows = 3
    static var width: CGFloat { CGFloat(columns) * cell + CGFloat(columns - 1) * spacing + 2 * margin }

    init(model: AppModel) {
        self.model = model
        super.init()
        panel.allowsKey = true
        panel.delegate = self
        let host = FirstMouseHostingView(rootView: WardrobeRoot(model: model, state: state, close: { [weak self] in self?.close() },
                                                                  resize: { [weak self] in self?.resize($0) }))
        host.sizingOptions = []
        let container = NSView()
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
    }

    var isOpen: Bool { state.visible }

    func set(level: NSWindow.Level) { panel.level = level }

    func toggle() {
        if state.visible { close() } else { open() }
    }

    func open() {
        hideTask?.cancel()
        hideTask = nil
        state.source = switch model.wornLooks?.kind {
        case .daily: .daily
        case .preset: .preset
        case nil: .local
        }
        state.amount = 0
        state.query = ""
        state.visible = true
        corner = nil
        placement = model.settings.prefs.cardPosition
        origin = NSEvent.mouseLocation
        if placement == .last,
           let saved = UserDefaults.standard.string(forKey: Self.positionKey).map(NSPointFromString),
           NSScreen.screens.contains(where: { $0.frame.contains(saved) }) {
            origin = saved
        } else if placement == .last {
            placement = .center
        }
        reposition()
        panel.orderFrontRegardless()
        panel.makeKey()
        watch()
        observeSize()
        DispatchQueue.main.async { [state] in
            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { state.amount = 1 }
        }
    }

    func close() {
        guard state.visible else { return }
        state.visible = false
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        UserDefaults.standard.set(NSStringFromPoint(center), forKey: Self.positionKey)
        unwatch()
        withAnimation(.easeIn(duration: 0.18)) { state.amount = 0 }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(220))
            guard let self, !Task.isCancelled else { return }
            panel.orderOut(nil)
            hideTask = nil
        }
    }

    // MARK: Placement

    private var height: CGFloat {
        let count = listedCount
        let emptyList = count == 0
        let columns = max(Self.columns, Int((width - 2 * Self.margin + Self.spacing) / (Self.cell + Self.spacing)))
        let rows = min(Self.maxRows, max(1, (count + columns - 1) / columns))
        let rowHeight = Self.cell + (state.source != .local ? 36 : 8)
        let body = emptyList ? 90 : CGFloat(rows) * rowHeight + CGFloat(rows - 1) * Self.spacing
        return Self.header + body + Self.margin + 6
    }

    /// How many outfits the card lists right now.
    private var listedCount: Int {
        let prefs = model.settings.prefs
        if state.source == .local || (state.source == .daily && !prefs.usesDailyLooks) {
            return model.avatars.outfits.count
        }
        let store = state.source == .preset ? model.presets : model.looks
        return store.listed(favoritesOnly: prefs.wardrobeFavoritesOnly, group: store.selectedGroup).count
    }

    private var origin = NSPoint.zero
    private var placement: CardPlacement = .center
    /// Keep the top-left fixed when the list changes after a move or resize.
    private var corner: NSPoint?
    private var placing = false
    private var resizeStart: NSRect?

    func windowDidMove(_ notification: Notification) {
        guard state.visible, !placing, resizeStart == nil else { return }
        corner = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    }

    private var width: CGFloat { max(Self.width, model.settings.prefs.wardrobeWidth ?? 0) }

    private func resize(_ event: ChatResize) {
        switch event {
        case .begin:
            resizeStart = panel.frame
        case .drag(let edge, let dx, let dy):
            guard let start = resizeStart,
                  let screen = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
            var frame = start
            if edge.across != 0 {
                let room = edge.across > 0 ? screen.maxX - start.minX : start.maxX - screen.minX
                frame.size.width = max(Self.width, min(start.width + dx * edge.across, room))
                // The opposite side stays where it is.
                if edge.across < 0 { frame.origin.x = start.maxX - frame.width }
            }
            if edge.up != 0 {
                let room = edge.up > 0 ? screen.maxY - start.minY : start.maxY - screen.minY
                frame.size.height = max(Self.header + Self.cell + Self.margin + 14,
                                        min(start.height + dy * edge.up, room))
                if edge.up < 0 { frame.origin.y = start.maxY - frame.height }
            }
            frame = frame.integral
            corner = NSPoint(x: frame.minX, y: frame.maxY)
            panel.setFrame(frame, display: true)
            // A side that was not pulled keeps fitting what is listed.
            if edge.across != 0 { model.settings.prefs.wardrobeWidth = frame.width }
            if edge.up != 0 { model.settings.prefs.wardrobeHeight = frame.height }
        case .end:
            resizeStart = nil
        }
    }

    private func reposition() {
        let display = corner == nil ? NSScreen.screens.first { $0.frame.contains(origin) } : panel.screen
        guard let screen = (display ?? NSScreen.main)?.visibleFrame else { return }
        let size = CGSize(width: min(width, screen.width - 16),
                          height: min(model.settings.prefs.wardrobeHeight ?? height, screen.height - 16))
        let anchor = placement == .center ? NSPoint(x: screen.midX, y: screen.midY) : origin
        var x = anchor.x - size.width / 2
        var y = anchor.y - size.height / 2
        if let corner {
            x = corner.x
            y = corner.y - size.height
        } else if placement == .pointer {
            y = anchor.y - size.height - 14
            if y < screen.minY + 8 { y = anchor.y + 14 }
        }
        x = min(max(x, screen.minX + 8), screen.maxX - size.width - 8)
        y = min(max(y, screen.minY + 8), screen.maxY - size.height - 8)
        let frame = NSRect(origin: NSPoint(x: x, y: y), size: size).integral
        guard frame != panel.frame else { return }
        placing = true
        panel.setFrame(frame, display: true)
        placing = false
    }

    /// The card grows or shrinks with the number of looks.
    private func observeSize() {
        guard !observing else { return }
        observing = true
        withObservationTracking {
            _ = listedCount
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.observing = false
                guard self.state.visible else { return }
                self.reposition()
                self.observeSize()
            }
        }
    }

    // MARK: Closing by clicking away or Esc

    private func watch() {
        unwatch()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let check: () -> Void = { [weak self] in
            guard let self, state.visible, panel.attachedSheet == nil,
                  !panel.frame.contains(NSEvent.mouseLocation) else { return }
            close()
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in MainActor.assumeIsolated(check) }) {
            clickMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if event.window !== self?.panel { MainActor.assumeIsolated(check) }
            return event
        }) { clickMonitors.append(local) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, state.visible, panel.attachedSheet == nil, event.keyCode == 53 else { return event }
            // Esc first cancels what an input method is still composing.
            if (panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
            close()
            return nil
        }
    }

    private func unwatch() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}

private struct WardrobeRoot: View {
    let model: AppModel
    let state: WardrobeState
    let close: () -> Void
    let resize: (ChatResize) -> Void
    @State private var failure = ""
    @State private var viewing: Look?

    private var looks: LookStore { source == .preset ? model.presets : model.looks }
    private var inUse: Bool { model.settings.prefs.outfitID == looks.outfitID }
    private let radius: CGFloat = 26
    private var favoritesOnly: Bool { model.settings.prefs.wardrobeFavoritesOnly }
    private var shown: [Look] {
        let listed = looks.listed(favoritesOnly: favoritesOnly, group: looks.selectedGroup)
        let query = state.query.filter { !$0.isWhitespace }.lowercased()
        return query.isEmpty ? listed : listed.filter { matches(looks.name($0), query) }
    }

    /// Fuzzy: the typed characters appear in the name in this order, not necessarily side by side.
    private func matches(_ name: String, _ query: String) -> Bool {
        var rest = Substring(query)
        for character in name.lowercased() where character == rest.first { rest.removeFirst() }
        return rest.isEmpty
    }
    private var source: WardrobeSource {
        state.source == .daily && !model.settings.prefs.usesDailyLooks ? .local : state.source
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if source != .local, let line = looks.error ?? looks.status, !shown.isEmpty {
                Text(line)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(looks.error == nil ? Color.secondary : .red)
                    .lineLimit(2)
                    .padding(.bottom, 4)
            }
            if source == .local { localGrid } else if shown.isEmpty { empty } else { grid.id(source) }
        }
        .padding(.horizontal, WardrobePanelController.margin)
        .padding(.bottom, WardrobePanelController.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { WindowDragArea() }
        .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: radius)) }
        .clipShape(.rect(cornerRadius: radius))
        .task(id: state.visible ? source : .local) {
            if state.visible, source != .local, looks.refreshesOnOpen { await looks.refresh() }
        }
        .task(id: state.visible ? looks.looks.map(\.id) : []) {
            if state.visible { await model.nameLooks() }
        }
        .sheet(item: $viewing) { look in
            LookVideos(store: looks, look: look, settings: model.settings, retag: { await model.retag(look, in: looks) }) { choose(look) }
        }
        .overlay(alignment: .leading) { ResizeHandle(edge: .left, onResize: resize).frame(width: 8) }
        .overlay(alignment: .trailing) { ResizeHandle(edge: .right, onResize: resize).frame(width: 8) }
        .overlay(alignment: .top) { ResizeHandle(edge: .top, onResize: resize).frame(height: 7) }
        .overlay(alignment: .bottom) { ResizeHandle(edge: .bottom, onResize: resize).frame(height: 8) }
        .overlay {
            ForEach([ChatResize.Edge.topLeft, .topRight, .bottomLeft, .bottomRight], id: \.self) {
                CornerHandle(edge: $0, onResize: resize)
            }
        }
        .scaleEffect(0.86 + 0.14 * state.amount)
        .opacity(min(1, state.amount * 1.6))
    }

    private var header: some View {
        HStack(spacing: 8) {
            SourceTabs(source: Binding(get: { source }, set: { state.source = $0 }),
                       showDaily: model.settings.prefs.usesDailyLooks, glass: true)
            if source != .local {
                FavoritesTabs(favoritesOnly: Binding(get: { favoritesOnly },
                                                     set: { model.settings.prefs.wardrobeFavoritesOnly = $0 }),
                              count: looks.favoriteCount, glass: true)
                if source == .daily { AudienceFilter(store: looks) }
                GroupFilter(store: looks, group: Binding(get: { looks.selectedGroup },
                                                         set: { looks.selectedGroup = $0 }), glass: true)
                searchField
                if looks.isLoading { ProgressView().controlSize(.small) }
            }
            WindowDragArea()
                .frame(minWidth: 8)
                .help("拖动这里可以移动换装窗口")
            if source != .local {
                if source == .daily, let newest = looks.visibleLooks.first, looks.activeID != newest.id || !inUse {
                    Button("换回今日") { choose(newest) }
                        .fixedSize()
                        .buttonStyle(.plain)
                        .font(.callout)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .glassEffect(.regular.interactive(), in: .capsule)
                }
                roundButton("arrow.clockwise", help: "刷新") { Task { await looks.refresh() } }
                    .disabled(looks.isLoading || !looks.isConfigured)
            }
            roundButton("xmark", help: "关闭", action: close)
        }
        .frame(height: WardrobePanelController.header)
    }

    private var searchField: some View {
        @Bindable var state = state
        return HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索名称", text: $state.query)
                .textFieldStyle(.plain)
            if !state.query.isEmpty {
                Button("清除", systemImage: "xmark.circle.fill") { state.query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minWidth: 60, maxWidth: 200)
        .background(.white.opacity(0.14), in: .capsule)
    }

    private func roundButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(help)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text(looks.error ?? (!state.query.isEmpty && !looks.visibleLooks.isEmpty ? "没有名称匹配的形象。"
                 : looks.selectedGroup != nil && !looks.visibleLooks.isEmpty ? "这个分组里还没有形象。"
                 : favoritesOnly && !looks.visibleLooks.isEmpty ? "还没有收藏。点形象右上角的爱心，就会出现在这里。"
                 : looks.isConfigured ? (looks.isLoading ? looks.status ?? "正在拉取形象…" : "当前分级没有可播放的形象。") : "还没有配置形象接口，请到 设置 → 换装 里填写。"))
                .font(.callout)
                .foregroundStyle(looks.error == nil ? Color.secondary : Color.red)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: WardrobePanelController.cell, maximum: WardrobePanelController.cell),
                  spacing: WardrobePanelController.spacing)]
    }

    private func outfitGrid<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        GeometryReader { viewport in
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: gridColumns, spacing: WardrobePanelController.spacing, content: content)
                    .padding(.vertical, 2)
                    .frame(minHeight: viewport.size.height, alignment: .top)
                    .background { WindowDragArea() }
            }
        }
    }

    private var localGrid: some View {
        outfitGrid {
            ForEach(model.avatars.outfits) { outfit in
                LocalOutfitCard(library: model.avatars, outfit: outfit, selected: model.settings.prefs.outfitID == outfit.id) {
                    model.settings.prefs.outfitID = outfit.id
                    close()
                }
            }
        }
    }

    private var grid: some View {
        outfitGrid {
            ForEach(shown) { look in
                WardrobeCard(store: looks, look: look, selected: inUse && look.id == looks.activeID,
                             action: { choose(look) }, showVideos: { viewing = look })
            }
            if looks.nextOffset > 0 {
                Color.clear.frame(height: 1)
                    .id(looks.nextOffset)
                    .onAppear { Task { await looks.loadMore() } }
                    // Appearing while a refresh is still busy asks for nothing, so ask again once it is done.
                    .onChange(of: looks.isLoading) { _, loading in
                        if !loading, looks.error == nil { Task { await looks.loadMore() } }
                    }
            }
        }
    }

    private func choose(_ look: Look) {
        let store = looks
        model.settings.prefs.outfitID = store.outfitID
        Task {
            await store.pick(look)
            // Only put the card away if she really changed; otherwise the reason stays visible.
            if store.activeID == look.id { close() }
        }
    }
}

private struct WardrobeCard: View {
    let store: LookStore
    let look: Look
    let selected: Bool
    let action: () -> Void
    let showVideos: () -> Void
    @State private var image: NSImage?
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .top) {
                button
                FavoriteHeart(store: store, look: look, size: 22)
                    .frame(width: 76, height: 76, alignment: .topLeading)
                    .offset(x: 56, y: 0)
            }
            Button("查看动作", systemImage: "play.circle", action: showVideos)
                .controlSize(.small)
        }
        .frame(width: WardrobePanelController.cell, height: WardrobePanelController.cell + 36, alignment: .top)
    }

    private var button: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Color.white
                    .overlay { if let image = image ?? store.cachedPortrait(look) { Image(nsImage: image).resizable().scaledToFill() } }
                    .overlay {
                        if store.downloadingID == look.id {
                            ProgressView().controlSize(.small).padding(8).background(.regularMaterial, in: .circle)
                        }
                    }
                    .frame(width: 76, height: 76)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1) }
                    .overlay { Circle().stroke(selected ? Color.pink : .clear, lineWidth: 3).padding(-4) }
                    .scaleEffect(hovering ? 1.07 : 1)
                    .shadow(color: .black.opacity(0.18), radius: hovering ? 6 : 3, y: 2)
                Text(look.id == store.visibleLooks.first?.id ? "\(store.name(look)) · 最新" : store.name(look))
                    .font(.caption)
                    .foregroundStyle(selected ? Color.pink : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: WardrobePanelController.cell, height: WardrobePanelController.cell + 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
        .help(look.summary)
        .task(id: CoverKey(look: look, version: store.coverVersion)) {
            // The one shown stays until the new one is here.
            if let latest = await store.portrait(look) { image = latest }
        }
    }
}


private struct LocalOutfitCard: View {
    let library: AvatarLibrary
    let outfit: Outfit
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                OutfitCover(library: library, outfit: outfit)
                    .frame(width: 76, height: 76)
                    .clipShape(.circle)
                    .overlay { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1) }
                    .overlay { Circle().stroke(selected ? Color.pink : .clear, lineWidth: 3).padding(-4) }
                    .scaleEffect(hovering ? 1.07 : 1)
                    .shadow(color: .black.opacity(0.18), radius: hovering ? 6 : 3, y: 2)
                Text(outfit.name)
                    .font(.caption)
                    .foregroundStyle(selected ? Color.pink : .primary)
                    .lineLimit(1)
            }
            .frame(width: WardrobePanelController.cell, height: WardrobePanelController.cell + 8)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovering)
    }
}
