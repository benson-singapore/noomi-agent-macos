import AppKit
import Carbon.HIToolbox
import SwiftUI

@Observable
final class OverlayLayout {
    var onRight = false
}

/// Owns the character, input and caption panels and keeps them together.
final class WidgetController: NSObject {
    private let model: AppModel
    private let windows: WindowManager
    private let avatarPanel = FloatingPanel()
    private let chatPanel = FloatingPanel()
    private var fullScreenTimer: Timer?
    private let captionPanel = FloatingPanel()
    private let layout = OverlayLayout()
    private let captionLayout = CaptionLayout()
    private let hover = HoverState()
    private var avatarSize = CGSize(width: 220, height: 110)
    private var hiding: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var keyMonitor: Any?
    let web: WebPanelController
    let wardrobe: WardrobePanelController
    let preview: PreviewPanelController
    private var lastBody = NSRect.zero
    private var lastScreen = NSRect.zero
    private var panelExpanded = false
    private static let cardAnchorKey = "cardAnchor"
    /// Bottom centre of the card opened by the shortcut.
    private var richAnchor = NSPoint.zero
    private var settingFrame = false
    // Sizes of the shortcut's card; kept in the preferences once a drag has ended.
    private var cardWidth: CGFloat
    private var expandedCardWidth: CGFloat
    private var expandedCardHeight: CGFloat
    private var resizeStart: NSRect?
    /// Until the open card has been resized itself, it is as wide as the folded one.
    private var expandedWidthChosen: Bool
    private var shrinkTask: Task<Void, Never>?
    private let hotKeys: HotKeys
    private var pointerKeys: [UInt32] = []

    /// Bottom-right corner of the character, so zooming grows up and to the left.
    private var anchor: NSPoint {
        didSet { UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: "widgetAnchor") }
    }

    init(model: AppModel, windows: WindowManager, hotKeys: HotKeys) {
        self.model = model
        self.windows = windows
        self.hotKeys = hotKeys
        web = WebPanelController(model: model)
        wardrobe = WardrobePanelController(model: model)
        preview = PreviewPanelController(model: model)
        // The primary display, not whichever one happens to have keyboard focus.
        let screen = NSScreen.screens.first?.visibleFrame ?? .zero
        let saved = UserDefaults.standard.string(forKey: "widgetAnchor").map(NSPointFromString)
        if let saved, NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(saved) }) {
            anchor = saved
        } else {
            anchor = NSPoint(x: screen.maxX - 8, y: screen.minY + 8)
        }
        let prefs = model.settings.prefs
        cardWidth = prefs.richWidth
        expandedCardWidth = prefs.richExpandedWidth ?? prefs.richWidth
        expandedWidthChosen = prefs.richExpandedWidth != nil
        expandedCardHeight = prefs.richExpandedHeight
        super.init()
        model.openWebPanel = { [weak self] in self?.toggleWebPanel($0) }
        model.openSite = { [weak self] id, query in
            guard let self else { return }
            if !avatarPanel.isVisible, !model.hiddenByUser { avatarPanel.orderFrontRegardless() }
            web.run(id, query: query)
        }
        model.nowPlaying = { [weak self] in await self?.web.nowPlaying() ?? [] }
        model.openHistory = { [windows] in windows.showHistory() }
        model.openSettings = { [windows] in windows.showSettings() }
        model.openTasks = { [windows] in windows.showTasks() }
        model.openMemory = { [windows] in windows.showMemory() }
        model.openWardrobe = { [weak self] in self?.wardrobe.open() }
        web.anchor = { [weak self] in (self?.lastBody ?? .zero, self?.lastScreen ?? .zero) }
        buildPanels()
        observe()
        registerPointerKeys()
        watchFullScreen()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handleKey(event) == true ? nil : event
        }
        NotificationCenter.default.addObserver(self, selector: #selector(chatMoved),
                                               name: NSWindow.didMoveNotification, object: chatPanel)
        NotificationCenter.default.addObserver(self, selector: #selector(chatResignedKey),
                                               name: NSWindow.didResignKeyNotification, object: chatPanel)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: Full-screen apps

    /// With "show over full-screen apps" off, notices when the screen she is on turns to a full-screen
    /// app and when it comes back. Space changes announce themselves; the timer catches the rest.
    private func watchFullScreen() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        fullScreenTimer = Timer.scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCover() }
        }
    }

    @objc private func spaceChanged() {
        updateCover()
        // The new Space may settle a moment later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.updateCover() }
    }

    private func updateCover() {
        let wants = !model.settings.prefs.fullScreenVisible
        var avatar = false, island = false
        if wants {
            let mine = avatarPanel.screen ?? NSScreen.main
            avatar = mine.flatMap(Spaces.isFullScreen(on:)) ?? false
            island = NSScreen.screens.first.flatMap(Spaces.isFullScreen(on:)) ?? false
        }
        if model.coveredByFullScreen != avatar { model.coveredByFullScreen = avatar }
        if model.islandCovered != island { model.islandCovered = island }
    }

    private func buildPanels() {
        let root = WidgetView(model: model, hover: hover)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [weak self] size in
                guard let self, size != avatarSize else { return }
                avatarSize = size
                // Not right away: this fires while `position()` is still setting the window's frame,
                // and the outer call would finish with the old size.
                DispatchQueue.main.async { [weak self] in self?.position() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        let host = CharacterHostView(content: hosting, hover: hover)
        host.onClick = { [weak self] in self?.toggleInput() }
        host.onMedia = { [model] in model.openMedia(model.mediaBadge) }
        host.onPages = { [weak self] in self?.web.toggleBackground() }
        host.makePageMenu = { [weak self] in self?.pageMenu() ?? NSMenu() }
        host.onDrag = { [weak self] origin in
            guard let self else { return }
            anchor = NSPoint(x: origin.x + avatarSize.width, y: origin.y)
            position()
        }
        host.onDragEnd = { [weak self] in self?.snapToScreen() }
        host.onZoom = { [weak self] in self?.zoom($0) }
        host.makeMenu = { [weak self] in self?.menu() ?? NSMenu() }
        avatarPanel.contentView = host

        chatPanel.allowsKey = true
        chatPanel.onPaste = { [model] in model.attachFromPasteboard() }
        let chat = NSHostingView(rootView: ChatOverlayContainer(model: model, layout: layout, onClose: { [weak self] in
            self?.closeInput()
        }, onHistory: { [weak self] in
            self?.closeInput()
            self?.windows.showHistory()
        }, onResize: { [weak self] in
            self?.resizeCard($0)
        }))
        chat.sizingOptions = []
        chatPanel.contentView = chat

        captionPanel.allowsKey = true
        // Only selecting text should take the keyboard away from the user's app.
        captionPanel.becomesKeyOnlyIfNeeded = true
        let caption = FirstMouseHostingView(rootView: CaptionOverlay(model: model, layout: captionLayout))
        caption.sizingOptions = []
        captionPanel.contentView = caption

        position()
        avatarPanel.orderFrontRegardless()
    }

    private func position() {
        let scale = model.settings.prefs.scale
        let frame = NSRect(x: anchor.x - avatarSize.width, y: anchor.y,
                           width: avatarSize.width, height: avatarSize.height)
        avatarPanel.setFrame(frame, display: true)

        let screen = (NSScreen.screens.first { $0.frame.contains(NSPoint(x: frame.midX, y: frame.midY)) }
                      ?? NSScreen.main)?.visibleFrame ?? frame
        // The part of the panel that is actually drawn, without shadow and badge margins.
        let margin = WidgetView.margin * scale
        let body = NSRect(x: frame.minX + margin, y: frame.minY + margin,
                          width: frame.width - 2 * margin,
                          height: frame.height - margin - WidgetView.headroom * scale)

        lastBody = body
        lastScreen = screen
        positionInput(beside: body, on: screen, scale: scale)
        positionCaption(over: body, on: screen, scale: scale)
        web.reposition()
    }

    private func positionInput(beside body: NSRect, on screen: NSRect, scale: CGFloat) {
        let padding = ChatOverlay.padding
        if model.inputStyle == .rich {
            return positionRich(scale: scale)
        }
        let gap = 10 * scale
        let width = ChatOverlay.barWidth(scale: scale)
        let size = CGSize(width: width + 2 * padding, height: 200 * scale + ChatOverlay.slashHeight(rows: model.slashRows))
        layout.onRight = body.minX - gap - width < screen.minX
        let x = layout.onRight ? body.maxX + gap - padding : body.minX - gap - width - padding
        // The one-line bar is centred on the character; longer drafts grow upwards.
        let y = body.midY - ChatOverlay.barHeight(scale: scale) / 2 - padding
        chatPanel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    /// The card sits where it was placed when the shortcut was pressed, and stays wherever it is dragged.
    private func positionRich(scale: CGFloat) {
        let padding = ChatOverlay.padding
        let width = (panelExpanded ? expandedCardWidth : cardWidth) + 2 * padding
        let screen = (screen(ofCardAt: richAnchor) ?? NSScreen.main)?.visibleFrame ?? .zero
        let pictures: CGFloat = model.attachments.isEmpty ? 0 : ChatOverlay.attachmentRow
        let menu = ChatOverlay.slashHeight(rows: model.slashRows)
        let wanted = (panelExpanded ? expandedCardHeight : ChatOverlay.collapsedHeight + pictures + menu) + 2 * padding
        let inset: CGFloat = 6
        var y = max(richAnchor.y, screen.minY - padding + inset)
        let height = min(wanted, max(240, screen.maxY - y))
        y = min(y, screen.maxY - height)
        let x = min(max(richAnchor.x - width / 2, screen.minX - padding + inset), screen.maxX - width + padding - inset)
        let frame = NSRect(x: x, y: y, width: width, height: height)
        rememberCard(frame)
        guard chatPanel.frame != frame else { return }
        // Only the user's own dragging should move the point the card grows from.
        settingFrame = true
        chatPanel.setFrame(frame, display: true)
        settingFrame = false
    }

    /// Dragging the card's edges. The sizes are remembered separately for the folded and the open card.
    private func resizeCard(_ event: ChatResize) {
        let padding = ChatOverlay.padding
        switch event {
        case .begin:
            resizeStart = chatPanel.frame
        case .drag(let edge, let dx, let dy):
            guard var frame = resizeStart else { return }
            let screen = (screen(ofCardAt: richAnchor) ?? NSScreen.main)?.visibleFrame ?? .zero
            let widths = (250 + 2 * padding)...(min(900, screen.width) + 2 * padding)
            if edge.across != 0 {
                let width = min(max(frame.width + dx * edge.across, widths.lowerBound), widths.upperBound)
                // The opposite side stays where it is.
                if edge.across < 0 { frame.origin.x += frame.width - width }
                frame.size.width = width
            }
            if edge.up != 0 {
                let room = max(300, edge.up > 0 ? screen.maxY - frame.minY : frame.maxY - screen.minY)
                let height = min(max(frame.height + dy * edge.up, 300 + 2 * padding), room)
                if edge.up < 0 { frame.origin.y += frame.height - height }
                frame.size.height = height
            }
            settingFrame = true
            chatPanel.setFrame(frame, display: true)
            settingFrame = false
            richAnchor = NSPoint(x: frame.midX, y: frame.minY)
            let card = frame.width - 2 * padding
            if model.chatExpanded {
                expandedCardWidth = card
                if edge.across != 0 { expandedWidthChosen = true }
                if edge.up != 0 { expandedCardHeight = frame.height - 2 * padding }
            } else {
                cardWidth = card
                if !expandedWidthChosen { expandedCardWidth = card }
            }
        case .end:
            resizeStart = nil
            rememberCard(chatPanel.frame)
            model.settings.prefs.richWidth = cardWidth
            if expandedWidthChosen { model.settings.prefs.richExpandedWidth = expandedCardWidth }
            model.settings.prefs.richExpandedHeight = expandedCardHeight
        }
    }

    @objc private func chatMoved() {
        // Dragging the card moves the point it grows from, so it stays where it was dropped.
        guard model.inputOpen, model.inputStyle == .rich, !settingFrame else { return }
        richAnchor = NSPoint(x: chatPanel.frame.midX, y: chatPanel.frame.minY)
        rememberCard(chatPanel.frame)
    }

    /// The window grows at once when the conversation opens, and shrinks once it has folded away.
    private func syncExpansion() {
        shrinkTask?.cancel()
        if model.chatExpanded {
            if !panelExpanded {
                panelExpanded = true
                position()
            }
        } else if panelExpanded {
            shrinkTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard let self, !Task.isCancelled else { return }
                panelExpanded = false
                position()
            }
        }
    }

    private func positionCaption(over body: NSRect, on screen: NSRect, scale: CGFloat) {
        let padding = CaptionOverlay.padding
        let width = CaptionOverlay.width(scale: scale)
        let size = CGSize(width: width + 2 * padding, height: CaptionOverlay.height(scale: scale))
        // Clear of the mood badge that floats above the head.
        let gap = 14 * scale
        let x = min(max(body.midX - size.width / 2, screen.minX - padding), screen.maxX - size.width + padding)
        captionLayout.below = body.maxY + gap + 60 * scale > screen.maxY
        captionLayout.anchorX = body.midX - x
        let y = captionLayout.below ? body.minY - gap + padding - size.height : body.maxY + gap - padding
        captionPanel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    private func snapToScreen() {
        guard let screen = avatarPanel.screen?.visibleFrame else { return }
        var frame = avatarPanel.frame
        // Stick to an edge when dropped close to it.
        if abs(screen.maxX - frame.maxX) < 40 { frame.origin.x = screen.maxX - frame.width - 8 }
        if abs(frame.minX - screen.minX) < 40 { frame.origin.x = screen.minX + 8 }
        if abs(frame.minY - screen.minY) < 40 { frame.origin.y = screen.minY + 8 }
        frame.origin.x = min(max(frame.origin.x, screen.minX), screen.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, screen.minY), screen.maxY - frame.height)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            avatarPanel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                self?.anchor = NSPoint(x: frame.maxX, y: frame.minY)
                self?.position()
            }
        })
    }

    @objc private func screensChanged() {
        if !NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(anchor) }),
           let screen = NSScreen.screens.first?.visibleFrame {
            anchor = NSPoint(x: screen.maxX - 8, y: screen.minY + 8)
        }
        position()
    }

    /// Re-applies window state whenever something it depends on changes.
    private func observe() {
        withObservationTracking {
            let prefs = model.settings.prefs
            let level: NSWindow.Level = prefs.alwaysOnTop ? .floating : .normal
            avatarPanel.level = level
            chatPanel.level = level
            captionPanel.level = level
            web.set(level: level)
            wardrobe.set(level: level)
            preview.set(level: level)
            // Over a full-screen app she steps out of sight, when asked to.
            let covered = model.coveredByFullScreen
            avatarPanel.covered = covered
            captionPanel.covered = covered
            web.mini.panel.covered = covered
            chatPanel.covered = covered && model.inputStyle == .simple
            setVisible(chatPanel, model.inputOpen)
            // With the conversation open the words are in it; only what needs attention stays above her head.
            let bubble = model.bubble
            let inChat = model.inputOpen && model.chatExpanded && bubble?.approval == nil && bubble?.isError != true
            // Overdue reminders are asked about as soon as there is nothing else to show.
            setVisible(captionPanel, bubble != nil ? !inChat : !model.scheduler.overdue.isEmpty)
            _ = model.hiddenByUser
            syncExpansion()
            _ = prefs.scale
            _ = model.inputStyle
            // The card makes room for the pictures waiting to be sent.
            _ = model.attachments.isEmpty
            _ = model.slashRows
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observe()
                self?.position()
            }
        }
    }

    /// Noomi is never the frontmost app, so ⌘, ⌘+ ⌘- ⌘0 would never reach it. While the pointer
    /// rests on the character or its bubble they are claimed system-wide, and let go again after.
    private func registerPointerKeys() {
        let steps: [(Int, Int, () -> Void)] = [
            (kVK_ANSI_Comma, cmdKey, { [weak self] in self?.windows.showSettings() }),
            (kVK_ANSI_Equal, cmdKey, { [weak self] in self?.zoomKey(0.1) }),
            (kVK_ANSI_Equal, cmdKey | shiftKey, { [weak self] in self?.zoomKey(0.1) }),
            (kVK_ANSI_KeypadPlus, cmdKey, { [weak self] in self?.zoomKey(0.1) }),
            (kVK_ANSI_Minus, cmdKey, { [weak self] in self?.zoomKey(-0.1) }),
            (kVK_ANSI_KeypadMinus, cmdKey, { [weak self] in self?.zoomKey(-0.1) }),
            (kVK_ANSI_0, cmdKey, { [weak self] in self?.zoomKey(nil) }),
        ]
        pointerKeys = steps.map { hotKeys.add(keyCode: $0.0, modifiers: $0.1, action: $0.2) }
        trackPointer()
    }

    private func trackPointer() {
        withObservationTracking {
            hotKeys.setEnabled(hover.isHovering || model.isHoveringBubble, pointerKeys)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.trackPointer() }
        }
    }

    private func setVisible(_ panel: NSPanel, _ visible: Bool) {
        let id = ObjectIdentifier(panel)
        if visible {
            hiding.removeValue(forKey: id)?.cancel()
            if !panel.isVisible, avatarPanel.isVisible { panel.orderFrontRegardless() }
        } else if panel.isVisible, hiding[id] == nil {
            // Let the closing animation finish first.
            hiding[id] = Task {
                try? await Task.sleep(for: .milliseconds(400))
                if Task.isCancelled { return }
                panel.orderOut(nil)
                hiding[id] = nil
            }
        }
    }

    /// The background pages, from a right click on their badge.
    private func pageMenu() -> NSMenu {
        let menu = NSMenu()
        let pages = model.backgroundPages.compactMap { web.entry($0) }
        for entry in pages {
            menu.addItem(ActionMenuItem(entry.title, on: web.openEntryID == entry.id) { [weak self] in
                self?.web.open(entry.id)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("全部暂停") { [weak self] in self?.web.pauseAll() })
        for entry in pages {
            menu.addItem(ActionMenuItem("关闭 \(entry.title)") { [weak self] in self?.web.quit(entry.id) })
        }
        return menu
    }

    // MARK: Actions

    /// Clicking her gives the slim bar; the shortcut gives the card, placed as the settings say.
    func toggleWebPanel(_ id: UUID) {
        if !avatarPanel.isVisible, !model.hiddenByUser { avatarPanel.orderFrontRegardless() }
        web.toggle(id)
    }

    func toggleWardrobe() {
        wardrobe.toggle()
    }

    func toggleInput(rich: Bool = false) {
        model.inputOpen ? closeInput() : openInput(rich: rich)
    }

    func openInput(rich: Bool = false, expanded: Bool = false) {
        if !avatarPanel.isVisible, !model.hiddenByUser { avatarPanel.orderFrontRegardless() }
        model.inputStyle = rich ? .rich : .simple
        if rich { richAnchor = cardAnchor(expanded: expanded || model.chatExpanded) }
        position()
        chatPanel.orderFrontRegardless()
        model.inputOpen = true
        chatPanel.makeKey()
    }

    private func cardAnchor(expanded: Bool) -> NSPoint {
        let placement = model.settings.prefs.cardPosition
        // With nothing remembered, or its screen unplugged, the last position falls back to the centre.
        if placement == .last,
           let saved = UserDefaults.standard.string(forKey: Self.cardAnchorKey).map(NSPointFromString),
           screen(ofCardAt: saved) != nil {
            return saved
        }
        var point = NSEvent.mouseLocation
        var height = ChatOverlay.foldedCardHeight
        if placement != .pointer,
           // The centre of whichever screen the pointer is on.
           let screen = NSScreen.screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? NSScreen.main {
            point = NSPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.midY)
            if expanded { height = expandedCardHeight }
        }
        return NSPoint(x: point.x, y: point.y - height / 2 - ChatOverlay.padding)
    }

    /// The window's shadow margin may hang below the screen, so the card's own bottom edge is looked up.
    private func screen(ofCardAt anchor: NSPoint) -> NSScreen? {
        let bottom = NSPoint(x: anchor.x, y: anchor.y + ChatOverlay.padding)
        return NSScreen.screens.first { $0.frame.contains(bottom) }
    }

    private func rememberCard(_ frame: NSRect) {
        UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: frame.midX, y: frame.minY)), forKey: Self.cardAnchorKey)
    }

    /// The card with the conversation already showing; pressed again, it goes away.
    func toggleConversation() {
        if model.inputOpen, model.inputStyle == .rich, model.chatExpanded { return closeInput() }
        openInput(rich: true, expanded: true)
        model.chatExpanded = true
    }

    private func closeInput() {
        model.inputOpen = false
    }

    @objc private func chatResignedKey() {
        // Keep the expanded conversation visible when another window takes focus.
        guard !model.chatExpanded else { return }
        if model.draft.isEmpty { closeInput() }
    }

    func toggleVisibility() {
        if avatarPanel.isVisible {
            model.hiddenByUser = true
            web.close(allowingMini: false)
            web.mini.dismiss()
            closeInput()
            avatarPanel.orderOut(nil)
            chatPanel.orderOut(nil)
            captionPanel.orderOut(nil)
        } else {
            model.hiddenByUser = false
            avatarPanel.orderFrontRegardless()
        }
    }

    private func zoom(_ step: Double) {
        model.settings.setScale(model.settings.prefs.scale + step)
    }

    /// ⌘+ ⌘- ⌘0 (`nil`): for the picture in the large preview while that is open, else for the widget.
    private func zoomKey(_ step: Double?) {
        if preview.isOpen {
            preview.zoom(step)
        } else if let step {
            zoom(step)
        } else {
            model.settings.setScale(1)
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        // Esc folds the input away wherever the keyboard focus is inside it.
        if event.window === chatPanel, event.keyCode == 53 {
            // While an input method is composing, Esc belongs to it.
            if (chatPanel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
            closeInput()
            return true
        }
        // Control-Q closes the page that is open, like the cross in its title bar. Not Command-Q, which quits the app.
        if event.window === web.panel, event.keyCode == 12,
           event.modifierFlags.intersection([.control, .command, .option, .shift]) == .control {
            web.quitCurrent()
            return true
        }
        // Any window of ours: the panels, and the settings and history windows.
        guard event.window != nil, event.modifierFlags.contains(.command) else { return false }
        switch event.charactersIgnoringModifiers {
        case "=", "+": zoomKey(0.1)
        case "-": zoomKey(-0.1)
        case "0": zoomKey(nil)
        case ",": windows.showSettings()
        default: return false
        }
        return true
    }

    // MARK: Menu

    func menu() -> NSMenu {
        let menu = NSMenu()
        let prefs = model.settings.prefs
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.submenu = NSMenu()
            items.forEach { item.submenu?.addItem($0) }
            menu.addItem(item)
        }

        menu.addItem(ActionMenuItem("和 \(prefs.name) 聊天") { [weak self] in self?.openInput() })
        menu.addItem(ActionMenuItem("新会话") { [model] in model.newSession() })
        menu.addItem(ActionMenuItem("聊天记录…") { [windows] in windows.showHistory() })
        menu.addItem(ActionMenuItem("戳一戳") { [model] in model.poke() })
        let clock = model.pomodoro
        if let phase = clock.phase {
            let state = clock.paused ? "已暂停 " : ""
            submenu("\(phase.emoji) \(phase.title) \(state)\(Pomodoro.clock(clock.remaining))", [
                clock.paused
                    ? ActionMenuItem("继续") { clock.resume() }
                    : ActionMenuItem("暂停") { clock.pause() },
                ActionMenuItem(phase.isBreak ? "跳过休息，开始专注" : "提前休息") { clock.skip() },
                ActionMenuItem("停止番茄钟") { clock.stop() },
            ])
        } else {
            submenu("🍅 番茄钟", [
                ActionMenuItem("开始专注 \(Int(prefs.pomodoroFocus)) 分钟") { clock.start() },
                ActionMenuItem("开始休息 \(Int(prefs.pomodoroShort)) 分钟") { clock.startBreak(long: false) },
            ] + (clock.upNext.map { next in
                [ActionMenuItem(next == .focus ? "开始下一个番茄" : "开始休息") { clock.startNext() }]
            } ?? []))
        }
        menu.addItem(ActionMenuItem("让 \(prefs.name) 来找我") { [model] in
            model.proactive.trigger(NudgeKind.visits.randomElement()!)
        })
        if model.isGenerating || model.tts.isSpeaking {
            menu.addItem(ActionMenuItem("停止回复和朗读") { [model] in model.stop() })
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("在全屏应用上显示（\(prefs.fullScreenKeyLabel)）", on: prefs.fullScreenVisible) { [model] in
            model.toggleFullScreenVisible()
        })
        menu.addItem(ActionMenuItem("自动朗读回复", on: prefs.autoSpeak) { [model] in
            model.settings.prefs.autoSpeak.toggle()
            if !model.settings.prefs.autoSpeak { model.tts.stop() }
        })
        submenu("形态", WidgetStyle.allCases.map { style in
            ActionMenuItem(style.title, on: prefs.style == style) { [model] in model.settings.prefs.style = style }
        })
        menu.addItem(ActionMenuItem("快速换装") { [weak self] in self?.wardrobe.open() })
        menu.addItem(ActionMenuItem("表情预览") { [weak self] in self?.preview.open() })
        if model.avatars.outfits.count > 1 {
            submenu("本地形象", model.avatars.outfits.map { outfit in
                ActionMenuItem(outfit.name, on: prefs.outfitID == outfit.id) { [model] in
                    model.settings.prefs.outfitID = outfit.id
                }
            })
        }
        menu.addItem(ActionMenuItem("换装设置…") { [windows] in windows.showWardrobe() })
        for entry in BuiltinSites.entries + model.settings.webPanels {
            menu.addItem(ActionMenuItem(entry.title) { [weak self] in self?.toggleWebPanel(entry.id) })
        }
        submenu("大小（\(Int((prefs.scale * 100).rounded()))%）", [
            ActionMenuItem("放大", key: "+") { [weak self] in self?.zoom(0.1) },
            ActionMenuItem("缩小", key: "-") { [weak self] in self?.zoom(-0.1) },
            ActionMenuItem("实际大小", key: "0") { [model] in model.settings.setScale(1) },
        ])
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("设置…", key: ",") { [windows] in windows.showSettings() })
        menu.addItem(ActionMenuItem(avatarPanel.isVisible ? "隐藏挂件（\(prefs.hideKeyLabel)）" : "显示挂件（\(prefs.hideKeyLabel)）") { [weak self] in
            self?.toggleVisibility()
        })
        menu.addItem(ActionMenuItem("退出 Noomi", key: "q") { NSApp.terminate(nil) })
        return menu
    }
}

/// Feeds the live screen-edge layout into the overlay.
private struct ChatOverlayContainer: View {
    let model: AppModel
    let layout: OverlayLayout
    var onClose: () -> Void
    var onHistory: () -> Void
    var onResize: (ChatResize) -> Void

    var body: some View {
        ChatOverlay(model: model, onRight: layout.onRight, onClose: onClose, onHistory: onHistory,
                    onResize: onResize)
    }
}

/// Buttons on a panel that is not key should react to the first click.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
