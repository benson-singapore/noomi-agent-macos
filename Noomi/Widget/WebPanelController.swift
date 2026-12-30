import AppKit
import SwiftUI
import WebKit

/// One loaded page. It is kept after the panel closes, so opening it again is instant.
@Observable
final class WebSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private(set) var url: URL
    /// The address set for the page; a search moves `url` away from it without making it out of date.
    @ObservationIgnored var home: URL
    private(set) var title = ""
    private(set) var progress = 0.0
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var error: String?
    private(set) var loadedAt = Date.distantPast
    private(set) var transparent: Bool
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []

    /// Run once the next page from the same host has loaded, to start what was asked for.
    @ObservationIgnored var autoplay: String?

    /// `media` pages may start by themselves and keep running while they are out of sight.
    init(url: URL, transparent: Bool, media: Bool = false) {
        self.url = url
        home = url
        self.transparent = transparent
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        // A page put in the background goes on playing.
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.preferences.isElementFullscreenEnabled = true
        if media {
            configuration.mediaTypesRequiringUserActionForPlayback = []
            // Sign-in pages often turn away an embedded view that does not say it is a browser.
            configuration.applicationNameForUserAgent = "Version/18.0 Safari/605.1.15"
        }
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.allowsBackForwardNavigationGestures = true
        // No white or black sheet behind the page, so the glass of the panel shows through.
        webView.underPageBackgroundColor = .clear
        webView.setValue(false, forKey: "drawsBackground")
        applyTransparency(transparent)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        observers = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.title = view.title ?? "" }
            },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.progress = view.estimatedProgress }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.isLoading = view.isLoading }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoBack = view.canGoBack }
            },
        ]
        load(url)
    }

    /// Makes the page's own backdrop see-through, so the panel's frosted glass shows behind its content.
    private func applyTransparency(_ on: Bool) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        guard on else { return }
        let source = """
        (function () {
          var css = 'html, body, #root, #app, #__next { background: transparent !important; background-color: transparent !important; }';
          var style = document.createElement('style');
          style.textContent = css;
          (document.head || document.documentElement).appendChild(style);
        })();
        """
        controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    func setTransparent(_ on: Bool) {
        guard on != transparent else { return }
        transparent = on
        applyTransparency(on)
        reload()
    }

    func load(_ newURL: URL) {
        url = newURL
        error = nil
        loadedAt = Date()
        webView.load(URLRequest(url: newURL))
    }

    func reload() {
        error = nil
        loadedAt = Date()
        if webView.url == nil { webView.load(URLRequest(url: url)) } else { webView.reload() }
    }

    /// A feed should not be minutes out of date when it is opened again.
    func refreshIfStale() {
        if Date().timeIntervalSince(loadedAt) > 120 { reload() }
    }

    func goBack() { webView.goBack() }

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let target = navigationAction.request.url
        // Links to other apps (tg://, mailto:) open there, not in the panel.
        if let target, let scheme = target.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            NSWorkspace.shared.open(target)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        error = nil
        // A consent or sign-in page may come first; wait for the site itself.
        guard let script = autoplay, webView.url?.host() == url.host() else { return }
        autoplay = nil
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        report(error)
    }

    private func report(_ failure: Error) {
        let nsError = failure as NSError
        // A page that was replaced by another one is not a failure.
        guard nsError.code != NSURLErrorCancelled else { return }
        error = nsError.localizedDescription
    }

    /// Pages that ask for a new window stay in this one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "好")
        alert.addButton(withTitle: "取消")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }
}

/// What the panel is showing right now.
@Observable
final class WebPanelState {
    var visible = false
    var entry: WebPanelEntry?
    var session: WebSession?
    var onRight = false
    /// Dragged away from the character: it comes back where it was left.
    var floating = false
    /// The title bar is folded away and its buttons float on the page.
    var barHidden = false
    /// Whether putting a playing video away opens the small window.
    var miniOn = true
    /// 0 when tucked into the character, 1 when fully out; a springy animation overshoots it.
    var amount = 0.0
}

/// What the card's own controls can ask for.
struct WebPanelActions {
    var minimize: () -> Void
    var quit: () -> Void
    var toggleShape: () -> Void
    var snapBack: () -> Void
    var move: (NSPoint) -> Void
    var moveEnded: () -> Void
    var resize: (ChatResize) -> Void
    var toggleBar: () -> Void
    var toggleMini: () -> Void
    var visit: (String) -> Void
}

/// The window beside the character that shows one page at a time; others can stay running behind it.
final class WebPanelController: NSObject {
    private let model: AppModel
    let panel = FloatingPanel()
    private let state = WebPanelState()
    private var sessions: [UUID: WebSession] = [:]
    private var hideTask: Task<Void, Never>?
    private var clickMonitors: [Any] = []
    private var appSwitchObserver: NSObjectProtocol?
    private var resizeStart: NSRect?
    /// Size while an edge is being dragged; saved when it is let go.
    private var liveSize: CGSize?
    /// The character's body and the screen it is on, supplied by the widget.
    var anchor: () -> (body: NSRect, screen: NSRect) = { (.zero, .zero) }
    /// The built-in pages, with the sizes they were last given.
    private var builtins: [WebPanelEntry]
    /// Top-left corners of the pages that were dragged away from the character.
    private var origins: [UUID: NSPoint] = [:]
    /// How loud the pages are, of their own volume, and whether she is talking over them.
    private var volume = 1.0
    private var speaking = false
    private var volumeTask: Task<Void, Never>?
    private var lastShown: UUID?
    /// The small window a playing video moves into when its page is put away.
    let mini = MiniPlayer()
    private static let sizesKey = "builtinSizes"
    private static let originsKey = "panelOrigins"
    private static let barsKey = "panelHiddenBars"

    /// The window is exactly the card: any margin would show the glass's soft outer edge as a frame.
    static let padding: CGFloat = 0

    init(model: AppModel) {
        self.model = model
        let sizes = UserDefaults.standard.dictionary(forKey: Self.sizesKey) as? [String: String] ?? [:]
        builtins = BuiltinSites.entries.map { entry in
            var entry = entry
            if let size = sizes[entry.id.uuidString].map(NSSizeFromString), size.width > 0 {
                entry.width = size.width
                entry.height = size.height
            }
            return entry
        }
        let saved = UserDefaults.standard.dictionary(forKey: Self.originsKey) as? [String: String] ?? [:]
        for (key, value) in saved {
            if let id = UUID(uuidString: key) { origins[id] = NSPointFromString(value) }
        }
        super.init()
        panel.allowsKey = true
        panel.onEscape = { [weak self] in self?.close() }
        let actions = WebPanelActions(
            minimize: { [weak self] in self?.minimize() },
            quit: { [weak self] in if let id = self?.state.entry?.id { self?.quit(id) } },
            toggleShape: { [weak self] in self?.toggleShape() },
            snapBack: { [weak self] in self?.snapBack() },
            move: { [weak self] in self?.move(to: $0) },
            moveEnded: { [weak self] in self?.saveOrigins() },
            resize: { [weak self] in self?.resize($0) },
            toggleBar: { [weak self] in self?.toggleBar() },
            toggleMini: { [weak self] in self?.model.settings.prefs.miniPlayer.toggle() },
            visit: { [weak self] text in
                if let url = WebPanelEntry.address(from: text) { self?.state.session?.load(url) }
            })
        let host = FirstMouseHostingView(rootView: WebPanelRoot(state: state, actions: actions))
        host.sizingOptions = []
        // Not the window's own content view: that ties the page's layout to the window's constraint
        // passes, and a window that is resized while a page loads can end up in an endless loop.
        let container = NSView()
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        mini.anchor = { [weak self] in self?.anchor() ?? (.zero, .zero) }
        mini.onExpand = { [weak self] in self?.open($0) }
        // Closing the small window switches it off until the button on a card switches it on again.
        mini.onClose = { [weak self] in self?.model.settings.prefs.miniPlayer = false }
        observeSpeech()
        observeMiniSetting()
    }

    var openEntryID: UUID? { state.visible ? state.entry?.id : nil }

    func set(level: NSWindow.Level) {
        panel.level = level
        mini.panel.level = level
    }

    func entry(_ id: UUID) -> WebPanelEntry? {
        // The size is remembered here; the address may have been changed since.
        if var builtin = builtins.first(where: { $0.id == id }) {
            if let current = BuiltinSites.entries.first(where: { $0.id == id }) { builtin.url = current.url }
            return builtin
        }
        return model.settings.webPanels.first { $0.id == id }
    }

    // MARK: Opening and closing

    func toggle(_ id: UUID) {
        if openEntryID == id { close() } else { open(id) }
    }

    /// What typing a page's command does: search for the words, or just open it.
    func run(_ id: UUID, query: String) {
        guard let entry = entry(id) else { return }
        if id == BuiltinSites.musicID {
            // With no words, something at random from the front page.
            if !query.isEmpty, entry.searchURL(query) == nil {
                open(id)
                model.say("这个音乐页的地址还不能搜索：在设置里把它换成搜 noomi 得到的结果页地址就行。")
                return
            }
            guard let url = query.isEmpty ? entry.resolvedURL : entry.searchURL(query) else { return }
            open(id, loading: url)
            sessions[id]?.autoplay = BuiltinSites.autoplay(random: query.isEmpty)
        } else if query.isEmpty {
            open(id)
        } else if id == BuiltinSites.openID {
            if let url = WebPanelEntry.address(from: query) {
                open(id, loading: url)
            } else {
                model.say("这个网址打不开，只支持 http 和 https。")
            }
        } else if let url = entry.searchURL(query) {
            open(id, loading: url)
        } else {
            open(id)
            model.say("“\(entry.title)”还不能搜索：在设置里把它的地址换成搜 noomi 得到的结果页就行。")
        }
    }

    func open(_ id: UUID, loading target: URL? = nil) {
        guard let entry = entry(id) else { return }
        guard let home = entry.resolvedURL else {
            model.say("“\(entry.title)”的地址还没填好，去设置里看看吧。")
            return
        }
        // Its web view comes back from the small window.
        if mini.id == id { mini.dismiss() }
        // The page being replaced goes to the background if it is still playing.
        if let current = openEntryID, current != id {
            keepIfPlaying(current)
            offerMini(current)
        }
        lastShown = id
        hideTask?.cancel()
        hideTask = nil
        let isMedia = !entry.commandName.isEmpty
        let session: WebSession
        if let existing = sessions[id] {
            session = existing
            session.setTransparent(entry.useGlass)
            if let target {
                session.load(target)
            } else if session.home != home {
                session.load(home)
            } else if !isMedia, !model.backgroundPages.contains(id) {
                // Reloading would cut off whatever is playing.
                session.refreshIfStale()
            }
        } else {
            session = WebSession(url: target ?? home, transparent: entry.useGlass, media: isMedia)
            sessions[id] = session
        }
        session.home = home
        if BuiltinSites.playsMedia(id) { keep(id) }
        state.entry = entry
        state.session = session
        state.floating = origins[id] != nil
        // Until chosen, the built-in pages have a title bar and your own are all page.
        state.barHidden = hiddenBars[id.uuidString] ?? !BuiltinSites.isBuiltin(id)
        liveSize = nil
        if !state.visible { state.amount = 0 }
        state.visible = true
        reposition()
        panel.orderFrontRegardless()
        panel.makeKey()
        watchClicks()
        // Coming out, it grows from the character and settles with hardly a bounce.
        DispatchQueue.main.async { [state] in
            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { state.amount = 1 }
        }
    }

    /// Puts the card away. What is playing keeps playing.
    func close(allowingMini: Bool = true) {
        guard state.visible else { return }
        if let id = state.entry?.id {
            keepIfPlaying(id)
            if allowingMini { offerMini(id) }
        }
        state.visible = false
        stopWatchingClicks()
        withAnimation(.easeIn(duration: 0.28)) { state.amount = 0 }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled else { return }
            panel.orderOut(nil)
            hideTask = nil
            // A page that was quit must not stay alive inside the hidden panel.
            if let id = state.entry?.id, sessions[id] == nil {
                state.entry = nil
                state.session = nil
            }
        }
    }

    /// Puts it away and leaves it behind the badge, playing or not.
    private func minimize() {
        if let id = state.entry?.id { keep(id) }
        close()
    }

    /// Stops the page and lets it go.
    /// Closes the page on show and stops it, as the cross in its title bar does.
    func quitCurrent() {
        guard state.visible, let id = state.entry?.id else { return }
        quit(id)
    }

    func quit(_ id: UUID) {
        if mini.id == id { mini.dismiss() }
        guard let session = sessions.removeValue(forKey: id) else { return }
        session.webView.pauseAllMediaPlayback(completionHandler: nil)
        model.backgroundPages.removeAll { $0 == id }
        guard state.session === session else { return }
        if state.visible {
            close()
        } else {
            state.entry = nil
            state.session = nil
        }
    }

    /// Lets go of the pages that are no longer in the settings.
    func prune(keeping ids: Set<UUID>) {
        for id in Array(sessions.keys) where !BuiltinSites.isBuiltin(id) && !ids.contains(id) { quit(id) }
    }

    // MARK: Background pages

    private func keep(_ id: UUID) {
        if sessions[id] != nil, !model.backgroundPages.contains(id) { model.backgroundPages.append(id) }
    }

    private func keepIfPlaying(_ id: UUID) {
        sessions[id]?.webView.requestMediaPlaybackState { [weak self] playback in
            MainActor.assumeIsolated {
                if playback == .playing { self?.keep(id) }
            }
        }
    }

    /// Shows the latest background page, or puts away whatever is showing. Nothing without one.
    func toggleBackground() {
        guard let last = model.backgroundPages.last else { return }
        if state.visible {
            close()
        } else if let id = lastShown, model.backgroundPages.contains(id) {
            open(id)
        } else {
            open(last)
        }
    }

    /// Goes to the background page on the left (-1) or right (1) of the last one shown.
    func show(step: Int) {
        let pages = model.backgroundPages
        guard !pages.isEmpty else { return }
        let current = lastShown.flatMap { pages.firstIndex(of: $0) }
        let index = current.map { ($0 + step + pages.count) % pages.count } ?? (step > 0 ? 0 : pages.count - 1)
        open(pages[index])
    }

    /// What the pages that have been opened are playing, asked of the pages themselves.
    func nowPlaying() async -> [NowPlaying] {
        var found: [NowPlaying] = []
        for (id, session) in sessions {
            guard let json = await Self.ask(session.webView, NowPlaying.script),
                  let item = NowPlaying(site: entry(id)?.title ?? session.title, json: json)
            else { continue }
            found.append(item)
        }
        return found
    }

    /// A page that does not answer must not hold up the reply for long.
    private static func ask(_ view: WKWebView, _ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            var finished = false
            func finish(_ value: String?) {
                guard !finished else { return }
                finished = true
                continuation.resume(returning: value)
            }
            view.evaluateJavaScript(script) { value, _ in finish(value as? String) }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                finish(nil)
            }
        }
    }

    func pauseAll() {
        sessions.values.forEach { $0.webView.pauseAllMediaPlayback(completionHandler: nil) }
    }

    /// A click anywhere outside, or a switch to another app, sends the page to the background. Clicks,
    /// not focus, because pages can take the keyboard focus on their own.
    private func watchClicks() {
        stopWatchingClicks()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let check: () -> Void = { [weak self] in
            guard let self, state.visible,
                  !panel.frame.insetBy(dx: Self.padding, dy: Self.padding).contains(NSEvent.mouseLocation)
            else { return }
            minimize()
        }
        // With the keyboard there is no click to see.
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let other = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .processIdentifier != ProcessInfo.processInfo.processIdentifier
            MainActor.assumeIsolated {
                if other, self?.state.visible == true { self?.minimize() }
            }
        }
        // Other apps' windows.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in
            MainActor.assumeIsolated(check)
        }) { clickMonitors.append(global) }
        // This app's other windows: the character, the input, the settings.
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                // The badge opens and closes the panel by itself.
                let onBadge = (event.window?.contentView as? CharacterHostView)?.isOnPageIcon(event) == true
                if event.window !== self?.panel, event.window !== self?.mini.panel, !onBadge { check() }
            }
            return event
        }) { clickMonitors.append(local) }
    }

    private func stopWatchingClicks() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
        if let appSwitchObserver { NSWorkspace.shared.notificationCenter.removeObserver(appSwitchObserver) }
        appSwitchObserver = nil
    }

    // MARK: Placement

    /// Against the character's side, bottom edges lined up, unless it was dragged somewhere else.
    func reposition() {
        mini.reposition()
        guard let entry = currentEntry else { return }
        let (body, screen) = anchor()
        guard screen != .zero else { return }
        let pad = Self.padding
        let gap: CGFloat = 8
        let stored = liveSize ?? CGSize(width: entry.width, height: entry.height)
        // However it was set, never bigger than a sensible window.
        let size = CGSize(width: min(max(stored.width, 280), 1280), height: min(max(stored.height, 360), 1200))
        let frame: NSRect
        if let corner = origins[entry.id] {
            // The screen it was left on, if that is still there.
            let area = NSScreen.screens.first { $0.frame.contains(NSPoint(x: corner.x + 40, y: corner.y - 20)) }?
                .visibleFrame ?? screen
            let width = min(size.width, area.width - 2 * gap)
            let height = min(size.height, area.height - 2 * gap)
            frame = NSRect(x: min(max(corner.x, area.minX), area.maxX - width),
                           y: min(max(corner.y - height, area.minY), area.maxY - height),
                           width: width, height: height)
        } else {
            let width = min(size.width, screen.width - 2 * gap)
            let onRight = body.minX - gap - width < screen.minX
            state.onRight = onRight
            let wanted = min(size.height + 2 * pad, screen.height + 2 * pad - 8)
            var y = max(body.minY - pad, screen.minY - pad + 4)
            if y + wanted > screen.maxY + pad - 4 {
                // No room above: the top stays beside the character and it grows downwards instead.
                let top = min(body.maxY + pad, screen.maxY + pad - 4)
                y = max(top - wanted, screen.minY - pad + 4)
            }
            let height = min(wanted, screen.maxY + pad - 4 - y)
            var x = onRight ? body.maxX + gap - pad : body.minX - gap - width - pad
            x = min(max(x, screen.minX - pad + 4), screen.maxX - width - pad - 4)
            frame = NSRect(x: x, y: y, width: width + 2 * pad, height: height)
        }
        guard abs(panel.frame.minX - frame.minX) > 0.5 || abs(panel.frame.minY - frame.minY) > 0.5
            || abs(panel.frame.width - frame.width) > 0.5 || abs(panel.frame.height - frame.height) > 0.5
        else { return }
        panel.setFrame(frame, display: true)
    }

    private var currentEntry: WebPanelEntry? {
        guard let id = state.entry?.id else { return nil }
        // Follows edits made in the settings while it is open.
        let latest = entry(id)
        if let latest, latest != state.entry {
            DispatchQueue.main.async { [state] in if state.entry?.id == latest.id { state.entry = latest } }
        }
        return latest ?? state.entry
    }

    private func move(to origin: NSPoint) {
        guard let id = state.entry?.id else { return }
        origins[id] = NSPoint(x: origin.x, y: origin.y + panel.frame.height)
        state.floating = true
        panel.setFrameOrigin(origin)
    }

    private func snapBack() {
        guard let id = state.entry?.id else { return }
        origins[id] = nil
        state.floating = false
        saveOrigins()
        reposition()
    }

    private func saveOrigins() {
        let saved = Dictionary(uniqueKeysWithValues: origins.map { ($0.key.uuidString, NSStringFromPoint($0.value)) })
        UserDefaults.standard.set(saved, forKey: Self.originsKey)
    }

    // MARK: Picture in picture

    /// Moves a page that was put away into the small window, if a video is playing on it.
    private func offerMini(_ id: UUID) {
        guard model.settings.prefs.miniPlayer, id != BuiltinSites.musicID, let session = sessions[id] else { return }
        session.webView.evaluateJavaScript(MiniPlayer.playingRatio) { [weak self] value, _ in
            MainActor.assumeIsolated {
                if let ratio = value as? Double, ratio > 0 { self?.moveToMini(id, session: session, ratio: ratio) }
            }
        }
    }

    private func moveToMini(_ id: UUID, session: WebSession, ratio: Double) {
        Task { [weak self] in
            // Once the card has finished leaving.
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, openEntryID != id, sessions[id] === session else { return }
            keep(id)
            if state.session === session {
                state.entry = nil
                state.session = nil
            }
            mini.show(id, webView: session.webView, ratio: ratio)
        }
    }

    private func observeMiniSetting() {
        withObservationTracking {
            state.miniOn = model.settings.prefs.miniPlayer
            if !model.settings.prefs.miniPlayer { mini.dismiss() }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeMiniSetting() }
        }
    }

    // MARK: Making room for her voice

    private func observeSpeech() {
        withObservationTracking {
            duck(model.tts.isSpeaking)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observeSpeech() }
        }
    }

    /// Turns the pages down quickly while she speaks, and back up slowly a moment after she stops.
    private func duck(_ on: Bool) {
        speaking = on
        guard on, volumeTask == nil else { return }
        volumeTask = Task { [weak self] in
            var quiet = 0
            while let self {
                if speaking {
                    quiet = 0
                    volume = max(0.2, volume - 0.1)
                } else {
                    // A short wait, so a pause between two sentences does not swell the music.
                    quiet += 1
                    if quiet > 12 { volume = min(1, volume + 0.035) }
                }
                applyVolume()
                if !speaking, volume >= 1 { break }
                // Kept up while she talks: a new track starts at full volume.
                try? await Task.sleep(for: .milliseconds(60))
            }
            self?.volumeTask = nil
        }
    }

    private func applyVolume() {
        let script = """
        document.querySelectorAll('video, audio').forEach(function (media) {
          var level = \(volume);
          if (media.__noomiFull === undefined) {
            if (level >= 1) return;
            media.__noomiFull = media.volume;
          }
          media.volume = Math.min(1, media.__noomiFull * level);
          if (level >= 1) delete media.__noomiFull;
        });
        """
        for session in sessions.values { session.webView.evaluateJavaScript(script, completionHandler: nil) }
    }

    // MARK: Title bar

    private var hiddenBars: [String: Bool] {
        UserDefaults.standard.dictionary(forKey: Self.barsKey) as? [String: Bool] ?? [:]
    }

    private func toggleBar() {
        guard let id = state.entry?.id else { return }
        state.barHidden.toggle()
        var saved = hiddenBars
        saved[id.uuidString] = state.barHidden
        UserDefaults.standard.set(saved, forKey: Self.barsKey)
    }

    // MARK: Size

    /// Between a phone's 9:16 and a video's 16:9.
    private func toggleShape() {
        guard let entry = currentEntry else { return }
        // The height stays as it is, as shown on screen; only the width follows the new shape.
        let height = panel.isVisible ? panel.frame.height - 2 * Self.padding : entry.height
        let shape = entry.width > entry.height
            ? WebPanelEntry.portrait
            // A page that starts out wide takes its own proportions.
            : BuiltinSites.entries.first { $0.id == entry.id && $0.width > $0.height }
                .map { CGSize(width: $0.width, height: $0.height) } ?? WebPanelEntry.landscape
        save(CGSize(width: height * shape.width / shape.height, height: height), for: entry.id)
        // A new shape goes back beside the character, its near edge and bottom lined up with them.
        snapBack()
    }

    private func save(_ size: CGSize, for id: UUID) {
        let width = size.width.rounded(), height = size.height.rounded()
        if let index = builtins.firstIndex(where: { $0.id == id }) {
            builtins[index].width = width
            builtins[index].height = height
            let sizes = Dictionary(uniqueKeysWithValues: builtins.map {
                ($0.id.uuidString, NSStringFromSize(NSSize(width: $0.width, height: $0.height)))
            })
            UserDefaults.standard.set(sizes, forKey: Self.sizesKey)
        } else if let index = model.settings.webPanels.firstIndex(where: { $0.id == id }) {
            model.settings.webPanels[index].width = width
            model.settings.webPanels[index].height = height
        }
    }

    private func resize(_ event: ChatResize) {
        guard let entry = currentEntry else { return }
        let pad = Self.padding
        let screen = panel.screen?.visibleFrame ?? anchor().screen
        switch event {
        case .begin:
            resizeStart = panel.frame
        case .drag(let edge, let dx, let dy):
            guard let start = resizeStart else { return }
            var width = start.width - 2 * pad
            var height = start.height - 2 * pad
            width += dx * edge.across
            height += dy * edge.up
            width = min(max(width, 280), min(1280, screen.width - 16))
            // Pulled from the bottom the top stays put, otherwise the bottom does.
            let room = edge.up < 0 ? start.maxY - screen.minY : screen.maxY - start.minY
            height = min(max(height, 360), room - 2 * pad)
            liveSize = CGSize(width: width, height: height)
            // A floating card keeps the edge opposite the one being dragged where it is.
            if origins[entry.id] != nil {
                origins[entry.id] = NSPoint(x: edge.across < 0 ? start.maxX - width : start.minX,
                                            y: edge.up < 0 ? start.maxY : start.minY + height)
            }
            reposition()
        case .end:
            resizeStart = nil
            if let size = liveSize { save(size, for: entry.id) }
            saveOrigins()
            liveSize = nil
            reposition()
        }
    }
}

// MARK: View

private struct WebPanelRoot: View {
    let state: WebPanelState
    let actions: WebPanelActions

    var body: some View {
        if let entry = state.entry, let session = state.session {
            Panel(state: state, entry: entry, session: session, actions: actions)
        }
    }
}

private struct Panel: View {
    let state: WebPanelState
    let entry: WebPanelEntry
    let session: WebSession
    let actions: WebPanelActions
    @State private var hovering = false
    @State private var editing = false
    @State private var typed = ""
    @FocusState private var addressFocused: Bool

    private var amount: Double { state.amount }
    private var cardRadius: CGFloat { 26 }

    var body: some View {
        card
            .padding(WebPanelController.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Buttons at both ends; the rest of the row moves the card.
    private var titleBar: some View {
        ZStack {
            DragBar(onMove: actions.move, onEnd: actions.moveEnded)
            controls
        }
        .frame(height: Self.barHeight)
        .background(.black.opacity(0.35))
    }

    private var controls: some View {
        HStack(spacing: 8) {
            button("minus", help: "缩小到后台", action: actions.minimize)
            button("xmark", help: "关闭，停止播放", action: actions.quit)
            button("link", help: "查看和修改网址") {
                typed = session.webView.url?.absoluteString ?? session.url.absoluteString
                editing.toggle()
            }
            if editing {
                addressField
            } else {
                Spacer().allowsHitTesting(false)
            }
            // Music has no picture to show.
            if entry.id != BuiltinSites.musicID {
                button(state.miniOn ? "pip.fill" : "pip",
                       help: state.miniOn ? "画中画已开启：收起时小窗播放。点一下关闭" : "画中画已关闭。点一下开启",
                       action: actions.toggleMini)
                    .background(state.miniOn ? AnyShapeStyle(.pink) : AnyShapeStyle(.clear), in: .circle)
            }
            button(entry.width > entry.height ? "rectangle.portrait" : "rectangle",
                   help: entry.width > entry.height ? "切到 9:16" : "切到 16:9", action: actions.toggleShape)
            if state.floating {
                button("arrow.down.right.and.arrow.up.left", help: "吸附回头像旁", action: actions.snapBack)
            }
            button("arrow.clockwise", help: "刷新") { session.reload() }
        }
        .padding(.horizontal, 10)
    }

    /// Return goes there, Esc gives up.
    private var addressField: some View {
        TextField("网址或要搜索的内容", text: $typed)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .foregroundStyle(.white)
            .autocorrectionDisabled()
            .focused($addressFocused)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .background(.black.opacity(0.65), in: .capsule)
            .onSubmit {
                actions.visit(typed)
                editing = false
            }
            .onExitCommand { editing = false }
            .onAppear { DispatchQueue.main.async { addressFocused = true } }
    }

    /// The line in the middle: a click folds the title bar away or brings it back, a drag moves the card.
    private var grabber: some View {
        let hidden = state.barHidden
        return DragBar(onMove: actions.move, onEnd: actions.moveEnded, onClick: actions.toggleBar,
                       tip: hidden ? "点一下显示标题栏" : "点一下隐藏标题栏")
            .frame(width: 80, height: hidden ? 16 : 22)
            .overlay(alignment: hidden ? .top : .center) {
                Capsule().fill(.white.opacity(0.8)).frame(width: 40, height: 5)
                    .shadow(color: .black.opacity(0.5), radius: 2)
                    .padding(.top, hidden ? 4 : 0)
                    .opacity(hovering ? 1 : 0.5)
                    .allowsHitTesting(false)
            }
            .padding(.top, hidden ? 0 : (Self.barHeight - 22) / 2)
    }

    private var page: some View {
        ZStack {
            // A different page is a different view, so the old one never stays underneath.
            WebHost(webView: session.webView)
                .id(ObjectIdentifier(session))
            if let error = session.error { failure(error) }
            if session.isLoading {
                // Drawn by hand: a system progress bar keeps asking its window for new constraints.
                GeometryReader { geometry in
                    Capsule().fill(.pink)
                        .frame(width: geometry.size.width * max(0.04, session.progress), height: 2)
                }
                .frame(height: 2)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
            }
        }
    }

    private static var barHeight: CGFloat { 44 }

    private var card: some View {
        // The controls have a row of their own, so they never cover the page.
        VStack(spacing: 0) {
            if !state.barHidden { titleBar }
            page.overlay(alignment: .top) {
                if state.barHidden {
                    controls
                        .padding(.top, 10)
                        .opacity(hovering ? 1 : 0.55)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: hovering)
        .clipShape(.rect(cornerRadius: cardRadius, style: .continuous))
        // Frosted glass behind the page; pages with transparent backgrounds let it show through.
        .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: cardRadius)) }
        // Beside the character only the far side can be pulled; a floating card has both.
        .overlay(alignment: .leading) {
            if state.floating || !state.onRight {
                ResizeHandle(edge: .left, onResize: actions.resize).frame(width: 8)
            }
        }
        .overlay(alignment: .trailing) {
            if state.floating || state.onRight {
                ResizeHandle(edge: .right, onResize: actions.resize).frame(width: 8)
            }
        }
        .overlay(alignment: .top) {
            ResizeHandle(edge: .top, onResize: actions.resize).frame(height: 6)
        }
        // Corners, above the buttons. Beside the character the bottom is lined up with it,
        // so only the far top corner moves; a floating card has all four.
        .overlay {
            ForEach(corners, id: \.self) { CornerHandle(edge: $0, onResize: actions.resize) }
        }
        .overlay(alignment: .top) { if !editing { grabber } }
        .onChange(of: entry.id) { editing = false }
        .onHover { hovering = $0 }
        // It comes out of the character: small and stuck to it at first.
        .scaleEffect(0.7 + 0.3 * max(0, amount), anchor: state.onRight ? .bottomLeading : .bottomTrailing)
        .opacity(min(1, max(0, amount) * 2.5))
    }

    private var corners: [ChatResize.Edge] {
        if state.floating { return [.topLeft, .topRight, .bottomLeft, .bottomRight] }
        return [state.onRight ? .topRight : .topLeft]
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(.black.opacity(0.28), in: .circle)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 26))
            Text("打不开这个页面").font(.system(size: 14, weight: .medium))
            Text(message).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("重试") { session.reload() }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }
}

/// Puts a page's web view into the layout.
private struct WebHost: NSViewRepresentable {
    let webView: WKWebView

    func makeNSView(context: Context) -> NSView {
        let container = NSView()
        webView.removeFromSuperview()
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        container.addSubview(webView)
        return container
    }

    func updateNSView(_ view: NSView, context: Context) {
        // SwiftUI may update the card after its page has gone to the small window.
        if webView.superview?.identifier == MiniPlayer.loan { return }
        view.subviews.filter { $0 !== webView }.forEach { $0.removeFromSuperview() }
        if webView.superview !== view {
            webView.removeFromSuperview()
            webView.frame = view.bounds
            webView.autoresizingMask = [.width, .height]
            view.addSubview(webView)
        }
    }
}

/// The strip at the top that the card is moved by.
private struct DragBar: NSViewRepresentable {
    let onMove: (NSPoint) -> Void
    let onEnd: () -> Void
    var onClick: () -> Void = {}
    var tip: String?

    final class BarView: NSView {
        var onMove: (NSPoint) -> Void = { _ in }
        var onEnd: () -> Void = {}
        var onClick: () -> Void = {}
        private var start = NSPoint.zero
        private var startOrigin = NSPoint.zero
        private var dragged = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func mouseDown(with event: NSEvent) {
            start = NSEvent.mouseLocation
            startOrigin = window?.frame.origin ?? .zero
            dragged = false
        }

        override func mouseDragged(with event: NSEvent) {
            let now = NSEvent.mouseLocation
            let dx = now.x - start.x, dy = now.y - start.y
            // A click on the bar must not count as taking the card away.
            if !dragged, hypot(dx, dy) < 4 { return }
            dragged = true
            onMove(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
        }

        override func mouseUp(with event: NSEvent) {
            if dragged { onEnd() } else { onClick() }
        }
    }

    func makeNSView(context: Context) -> BarView { BarView() }

    func updateNSView(_ view: BarView, context: Context) {
        view.onMove = onMove
        view.onEnd = onEnd
        view.onClick = onClick
        view.toolTip = tip
    }
}
