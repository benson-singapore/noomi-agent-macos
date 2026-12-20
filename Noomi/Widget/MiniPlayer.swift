import AppKit
import WebKit

/// A small window beside the character showing only the video of a page that was put away.
/// It borrows the page's own web view, so nothing is loaded again and playing never stops. The page is
/// left exactly as it was; the window is only aimed at the part of it where the video is.
final class MiniPlayer {
    /// Marks the view that has a page on loan, so that the card does not take it back.
    static let loan = NSUserInterfaceItemIdentifier("noomi.mini")

    let panel = FloatingPanel()
    private(set) var id: UUID?
    private(set) weak var webView: WKWebView?
    private let container = NSView()
    private let controls = MiniControls()
    /// Holds the whole page; its bounds are the video's rectangle, which scales that part to the window.
    private let crop = NSView()
    private var refresh: Task<Void, Never>?
    private var size = CGSize(width: 320, height: 180)
    private var ratio = 16.0 / 9
    /// The longer side, as last dragged to.
    private var side = UserDefaults.standard.object(forKey: "miniPlayerSide") as? Double ?? 320
    /// Where it was dragged to; beside the character until then. Bottom-left corner.
    private var origin = UserDefaults.standard.string(forKey: "miniPlayerOrigin").map(NSPointFromString)
    var anchor: () -> (body: NSRect, screen: NSRect) = { (.zero, .zero) }
    var onExpand: (UUID) -> Void = { _ in }
    var onClose: () -> Void = {}

    init() {
        container.wantsLayer = true
        container.layer?.cornerRadius = 14
        container.layer?.masksToBounds = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        crop.wantsLayer = true
        crop.identifier = Self.loan
        controls.autoresizingMask = [.width, .height]
        container.addSubview(crop)
        container.addSubview(controls)
        panel.contentView = container
        controls.onExpand = { [weak self] in if let id = self?.id { self?.onExpand(id) } }
        controls.onClose = { [weak self] in
            self?.dismiss()
            self?.onClose()
        }
        controls.onPlayPause = { [weak self] in
            self?.webView?.evaluateJavaScript(
                "(function () { var v = document.querySelector('video[data-noomi-mini]'); if (v) v.paused ? v.play() : v.pause(); })();",
                completionHandler: nil)
        }
        controls.onMove = { [weak self] in
            self?.origin = $0
            self?.panel.setFrameOrigin($0)
        }
        controls.onMoveEnded = { [weak self] in self?.save() }
        controls.onResize = { [weak self] in self?.resize(from: $0, corner: $1, by: $2) }
    }

    /// `ratio` is the video's width over its height.
    func show(_ id: UUID, webView: WKWebView, ratio: Double) {
        dismiss()
        self.id = id
        self.webView = webView
        self.ratio = ratio
        size = fitted(side)
        // The page keeps the size it had, so its layout does not change.
        let page = webView.frame.width > 0 ? webView.frame.size : CGSize(width: 1080, height: 720)
        webView.removeFromSuperview()
        webView.autoresizingMask = []
        webView.frame = NSRect(origin: .zero, size: page)
        crop.addSubview(webView)
        reposition()
        aim(at: NSRect(origin: .zero, size: page))
        panel.orderFrontRegardless()
        // Again and again: the site may swap in another video or move its player.
        refresh = Task { [weak self] in
            while !Task.isCancelled {
                self?.follow()
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// Lets the web view go. It goes on playing.
    func dismiss() {
        refresh?.cancel()
        refresh = nil
        if let webView, webView.superview === crop { webView.removeFromSuperview() }
        webView = nil
        id = nil
        panel.orderOut(nil)
    }

    func reposition() {
        guard id != nil else { return }
        let (body, screen) = anchor()
        guard screen != .zero else { return }
        var point = origin ?? NSPoint(x: body.minX - 10 - size.width, y: body.minY)
        if origin == nil, point.x < screen.minX { point.x = body.maxX + 10 }
        let area = NSScreen.screens.first { $0.frame.contains(NSPoint(x: point.x + 20, y: point.y + 20)) }?.visibleFrame ?? screen
        point.x = min(max(point.x, area.minX + 4), area.maxX - size.width - 4)
        point.y = min(max(point.y, area.minY + 4), area.maxY - size.height - 4)
        panel.setFrame(NSRect(origin: point, size: size), display: true)
        crop.frame = NSRect(origin: .zero, size: size)
    }

    private func follow() {
        webView?.evaluateJavaScript(Self.videoRect) { [weak self] value, _ in
            MainActor.assumeIsolated {
                guard let self, let webView = self.webView, webView.superview === self.crop,
                      let r = value as? [Double], r.count == 4, r[2] > 1, r[3] > 1 else { return }
                if abs(r[2] / r[3] - self.ratio) > 0.02 {
                    self.ratio = r[2] / r[3]
                    self.size = self.fitted(self.side)
                    self.reposition()
                }
                // The page measures from the top; the view that holds it, from the bottom.
                let picture = NSRect(x: r[0], y: webView.frame.height - r[1] - r[3], width: r[2], height: r[3])
                // Trimmed a little, or rounding lets a sliver of the white page show along an edge.
                self.aim(at: picture.insetBy(dx: 2 * max(1, r[2] / r[3]), dy: 2 * max(1, r[3] / r[2])))
            }
        }
    }

    private func aim(at rect: NSRect) {
        crop.frame = NSRect(origin: .zero, size: size)
        crop.bounds = rect
    }

    private func fitted(_ side: Double) -> CGSize {
        ratio >= 1 ? CGSize(width: side, height: side / ratio) : CGSize(width: side * ratio, height: side)
    }

    /// A corner is dragged: the opposite one stays, and the video keeps its shape.
    private func resize(from start: NSRect, corner: NSPoint, by delta: NSPoint) {
        let width = start.width + delta.x * corner.x
        let height = start.height + delta.y * corner.y
        let longer = ratio >= 1 ? max(width, height * ratio) : max(height, width / ratio)
        side = min(max(longer, 200), 960)
        size = fitted(side)
        let point = NSPoint(x: corner.x > 0 ? start.minX : start.maxX - size.width,
                            y: corner.y > 0 ? start.minY : start.maxY - size.height)
        origin = point
        let bounds = crop.bounds
        panel.setFrame(NSRect(origin: point, size: size), display: true)
        aim(at: bounds)
    }

    private func save() {
        UserDefaults.standard.set(side, forKey: "miniPlayerSide")
        if let origin { UserDefaults.standard.set(NSStringFromPoint(origin), forKey: "miniPlayerOrigin") }
    }

    /// The playing video's shape, or 0 when none is playing.
    static let playingRatio = """
    (function () {
      var v = Array.from(document.querySelectorAll('video')).find(function (v) { return !v.paused && v.videoWidth > 0; });
      return v ? v.videoWidth / v.videoHeight : 0;
    })();
    """

    /// Where the picture itself is on the page: left, top, width, height.
    private static let videoRect = """
    (function () {
      var all = Array.from(document.querySelectorAll('video'));
      var v = all.find(function (v) { return !v.paused && v.videoWidth > 0; })
        || document.querySelector('video[data-noomi-mini]')
        || all.find(function (v) { return v.videoWidth > 0; });
      if (!v || !v.videoWidth) return null;
      all.forEach(function (other) { other.removeAttribute('data-noomi-mini'); });
      v.setAttribute('data-noomi-mini', '');
      var r = v.getBoundingClientRect();
      if (r.top < 0 || r.bottom > window.innerHeight) {
        v.scrollIntoView({ block: 'center' });
        r = v.getBoundingClientRect();
      }
      var scale = Math.min(r.width / v.videoWidth, r.height / v.videoHeight);
      var w = v.videoWidth * scale, h = v.videoHeight * scale;
      return [r.left + (r.width - w) / 2, r.top + (r.height - h) / 2, w, h];
    })();
    """
}

/// Lies over the video: a click enlarges, a drag moves, a drag on a corner resizes.
private final class MiniControls: NSView {
    var onExpand: () -> Void = {}
    var onClose: () -> Void = {}
    var onPlayPause: () -> Void = {}
    var onMove: (NSPoint) -> Void = { _ in }
    var onMoveEnded: () -> Void = {}
    /// The window as it was, which corner (-1 or 1 across and up), and how far the pointer has gone.
    var onResize: (NSRect, NSPoint, NSPoint) -> Void = { _, _, _ in }
    private var start = NSPoint.zero
    private var startFrame = NSRect.zero
    private var corner: NSPoint?
    private var dragged = false
    private let closeButton = MiniButton(symbol: "xmark", tip: "关闭画中画（声音继续）。在页面顶部可以重新开启")
    private let playButton = MiniButton(symbol: "playpause.fill", tip: "播放 / 暂停")
    private static let grip: CGFloat = 20

    override init(frame: NSRect) {
        super.init(frame: frame)
        closeButton.onPress = { [weak self] in self?.onClose() }
        playButton.onPress = { [weak self] in self?.onPlayPause() }
        for button in [closeButton, playButton] {
            button.alphaValue = 0.7
            addSubview(button)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
        toolTip = "点一下放大，拖角调整大小"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        // Clear of the corners, which are for resizing.
        closeButton.frame = NSRect(x: bounds.width - 40, y: bounds.height - 40, width: 26, height: 26)
        playButton.frame = NSRect(x: 14, y: bounds.height - 40, width: 26, height: 26)
    }

    override func resetCursorRects() {
        let g = Self.grip
        let corners: [(NSRect, NSCursor.FrameResizePosition)] = [
            (NSRect(x: 0, y: 0, width: g, height: g), .bottomLeft),
            (NSRect(x: bounds.width - g, y: 0, width: g, height: g), .bottomRight),
            (NSRect(x: 0, y: bounds.height - g, width: g, height: g), .topLeft),
            (NSRect(x: bounds.width - g, y: bounds.height - g, width: g, height: g), .topRight),
        ]
        for (rect, position) in corners {
            addCursorRect(rect, cursor: .frameResize(position: position, directions: .all))
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { setButtons(alpha: 1) }
    override func mouseExited(with event: NSEvent) { setButtons(alpha: 0.7) }

    private func setButtons(alpha: CGFloat) {
        closeButton.alphaValue = alpha
        playButton.alphaValue = alpha
    }

    override func mouseDown(with event: NSEvent) {
        start = NSEvent.mouseLocation
        startFrame = window?.frame ?? .zero
        dragged = false
        let point = convert(event.locationInWindow, from: nil)
        let g = Self.grip
        let across: CGFloat = point.x < g ? -1 : point.x > bounds.width - g ? 1 : 0
        let up: CGFloat = point.y < g ? -1 : point.y > bounds.height - g ? 1 : 0
        corner = across != 0 && up != 0 ? NSPoint(x: across, y: up) : nil
    }

    override func mouseDragged(with event: NSEvent) {
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        if !dragged, hypot(dx, dy) < 4 { return }
        dragged = true
        if let corner {
            onResize(startFrame, corner, NSPoint(x: dx, y: dy))
        } else {
            onMove(NSPoint(x: startFrame.minX + dx, y: startFrame.minY + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if dragged { onMoveEnded() } else if corner == nil { onExpand() }
    }
}

private final class MiniButton: NSButton {
    var onPress: () -> Void = {}

    convenience init(symbol: String, tip: String) {
        self.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        isBordered = false
        contentTintColor = .white
        toolTip = tip
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        layer?.cornerRadius = 13
        target = self
        action = #selector(press)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    @objc private func press() { onPress() }
}
