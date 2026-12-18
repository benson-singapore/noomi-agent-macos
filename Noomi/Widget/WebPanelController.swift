import AppKit
import SwiftUI
import WebKit

/// One loaded page. It is kept after the panel closes, so opening it again is instant.
@Observable
final class WebSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private(set) var url: URL
    private(set) var title = ""
    private(set) var progress = 0.0
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var error: String?
    private(set) var loadedAt = Date.distantPast
    private(set) var transparent: Bool
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []

    init(url: URL, transparent: Bool) {
        self.url = url
        self.transparent = transparent
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { error = nil }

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
    /// 0 when tucked into the character, 1 when fully out; a springy animation overshoots it.
    var amount = 0.0
}

/// The phone-sized window beside the character that shows one of the configured pages.
final class WebPanelController: NSObject {
    private let model: AppModel
    let panel = FloatingPanel()
    private let state = WebPanelState()
    private var sessions: [UUID: WebSession] = [:]
    private var hideTask: Task<Void, Never>?
    private var clickMonitors: [Any] = []
    private var resizeStart: NSRect?
    /// Size while an edge is being dragged; saved to the entry when it is let go.
    private var liveSize: CGSize?
    /// The character's body and the screen it is on, supplied by the widget.
    var anchor: () -> (body: NSRect, screen: NSRect) = { (.zero, .zero) }

    /// The window is exactly the card: any margin would show the glass's soft outer edge as a frame.
    static let padding: CGFloat = 0

    init(model: AppModel) {
        self.model = model
        super.init()
        panel.allowsKey = true
        let root = WebPanelRoot(model: model, state: state, onClose: { [weak self] in self?.close() },
                                onResize: { [weak self] in self?.resize($0) })
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []
        // Not the window's own content view: that ties the page's layout to the window's constraint
        // passes, and a window that is resized while a page loads can end up in an endless loop.
        let container = NSView()
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
    }

    var isOpen: Bool { state.visible }
    var openEntryID: UUID? { state.visible ? state.entry?.id : nil }

    func set(level: NSWindow.Level) { panel.level = level }

    // MARK: Opening and closing

    func toggle(_ id: UUID) {
        if openEntryID == id { close() } else { open(id) }
    }

    func open(_ id: UUID) {
        guard let entry = model.settings.webPanels.first(where: { $0.id == id }) else { return }
        guard let url = entry.resolvedURL else {
            model.say("“\(entry.name)”的地址还没填好，去设置里看看吧。")
            return
        }
        hideTask?.cancel()
        hideTask = nil
        let session = sessions[id] ?? WebSession(url: url, transparent: entry.useGlass)
        sessions[id] = session
        session.setTransparent(entry.useGlass)
        if session.url != url { session.load(url) } else { session.refreshIfStale() }
        state.entry = entry
        state.session = session
        liveSize = nil
        state.amount = 0
        state.visible = true
        reposition()
        panel.orderFrontRegardless()
        panel.makeKey()
        watchClicks()
        // It stretches out of the character and settles with a wobble.
        DispatchQueue.main.async { [state] in
            withAnimation(.spring(response: 0.55, dampingFraction: 0.5)) { state.amount = 1 }
        }
    }

    func close() {
        guard state.visible else { return }
        state.visible = false
        stopWatchingClicks()
        withAnimation(.easeIn(duration: 0.28)) { state.amount = 0 }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, !Task.isCancelled else { return }
            panel.orderOut(nil)
            hideTask = nil
        }
    }

    /// A click anywhere outside puts the panel away, unless it was pinned. Clicks, not focus, because
    /// pages can take the keyboard focus on their own.
    private func watchClicks() {
        stopWatchingClicks()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let check: () -> Void = { [weak self] in
            guard let self, state.visible,
                  !panel.frame.insetBy(dx: Self.padding, dy: Self.padding).contains(NSEvent.mouseLocation)
            else { return }
            close()
        }
        // Other apps' windows.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in
            MainActor.assumeIsolated(check)
        }) { clickMonitors.append(global) }
        // This app's other windows: the character, the input, the settings.
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if event.window !== self?.panel { MainActor.assumeIsolated(check) }
            return event
        }) { clickMonitors.append(local) }
    }

    private func stopWatchingClicks() {
        clickMonitors.forEach(NSEvent.removeMonitor)
        clickMonitors = []
    }

    // MARK: Placement

    /// Sits against the character's side, bottom edges lined up, and grows upwards.
    func reposition() {
        guard let entry = currentEntry else { return }
        let (body, screen) = anchor()
        guard screen != .zero else { return }
        let pad = Self.padding
        let gap: CGFloat = 8
        let stored = liveSize ?? CGSize(width: entry.width, height: entry.height)
        // However it was set, never bigger than a sensible window.
        let size = CGSize(width: min(max(stored.width, 280), 900), height: min(max(stored.height, 360), 1200))
        let width = min(size.width, screen.width - 2 * gap)
        let onRight = body.minX - gap - width < screen.minX
        state.onRight = onRight
        let y = max(body.minY - pad, screen.minY - pad + 4)
        let height = min(size.height + 2 * pad, screen.maxY - y)
        var x = onRight ? body.maxX + gap - pad : body.minX - gap - width - pad
        x = min(max(x, screen.minX - pad + 4), screen.maxX - width - pad - 4)
        let frame = NSRect(x: x, y: y, width: width + 2 * pad, height: height)
        guard abs(panel.frame.minX - frame.minX) > 0.5 || abs(panel.frame.minY - frame.minY) > 0.5
            || abs(panel.frame.width - frame.width) > 0.5 || abs(panel.frame.height - frame.height) > 0.5
        else { return }
        panel.setFrame(frame, display: true)
    }

    private var currentEntry: WebPanelEntry? {
        guard let id = state.entry?.id else { return nil }
        // Follows edits made in the settings while it is open.
        let latest = model.settings.webPanels.first { $0.id == id }
        if let latest, latest != state.entry {
            DispatchQueue.main.async { [state] in if state.entry?.id == latest.id { state.entry = latest } }
        }
        return latest ?? state.entry
    }

    // MARK: Resizing

    private func resize(_ event: ChatResize) {
        guard let entry = currentEntry else { return }
        let pad = Self.padding
        let screen = anchor().screen
        switch event {
        case .begin:
            resizeStart = panel.frame
        case .drag(let edge, let dx, let dy):
            guard let start = resizeStart else { return }
            var width = start.width - 2 * pad
            var height = start.height - 2 * pad
            switch edge {
            case .left: width -= dx
            case .right: width += dx
            case .top: height += dy
            }
            width = min(max(width, 280), min(900, screen.width - 16))
            height = min(max(height, 360), screen.maxY - start.minY - 2 * pad)
            liveSize = CGSize(width: width, height: height)
            reposition()
        case .end:
            resizeStart = nil
            if let size = liveSize,
               let index = model.settings.webPanels.firstIndex(where: { $0.id == entry.id }) {
                model.settings.webPanels[index].width = size.width.rounded()
                model.settings.webPanels[index].height = size.height.rounded()
            }
            liveSize = nil
            reposition()
        }
    }
}

// MARK: View

private struct WebPanelRoot: View {
    let model: AppModel
    let state: WebPanelState
    var onClose: () -> Void
    var onResize: (ChatResize) -> Void

    var body: some View {
        if let entry = state.entry, let session = state.session {
            Panel(model: model, state: state, entry: entry, session: session, onClose: onClose,
                  onResize: onResize)
        }
    }
}

private struct Panel: View {
    let model: AppModel
    @Bindable var state: WebPanelState
    let entry: WebPanelEntry
    let session: WebSession
    var onClose: () -> Void
    var onResize: (ChatResize) -> Void
    @State private var hovering = false

    private var amount: Double { state.amount }
    private var cardRadius: CGFloat { 26 }

    var body: some View {
        card
            .padding(WebPanelController.padding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var card: some View {
        ZStack(alignment: .topTrailing) {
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
            HStack(spacing: 8) {
                button("arrow.clockwise", help: "刷新") { session.reload() }
                button("xmark", help: "关闭", action: onClose)
            }
            .padding(10)
            .opacity(hovering ? 1 : 0.55)
            .animation(.easeOut(duration: 0.2), value: hovering)
        }
        .clipShape(.rect(cornerRadius: cardRadius, style: .continuous))
        // Frosted glass behind the page; pages with transparent backgrounds let it show through.
        .background { Color.clear.glassEffect(.regular, in: .rect(cornerRadius: cardRadius)) }
        .overlay(alignment: state.onRight ? .trailing : .leading) {
            ResizeHandle(edge: state.onRight ? .right : .left, onResize: onResize).frame(width: 8)
        }
        .overlay(alignment: .top) {
            ResizeHandle(edge: .top, onResize: onResize).frame(height: 6)
        }
        .onHover { hovering = $0 }
        // It pops out of the character: small and stuck to it at first, overshooting, then settling.
        .scaleEffect(0.15 + 0.85 * max(0, amount), anchor: state.onRight ? .bottomLeading : .bottomTrailing)
        .opacity(min(1, max(0, amount) * 2.5))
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
        view.subviews.filter { $0 !== webView }.forEach { $0.removeFromSuperview() }
        if webView.superview !== view {
            webView.removeFromSuperview()
            webView.frame = view.bounds
            view.addSubview(webView)
        }
    }
}
