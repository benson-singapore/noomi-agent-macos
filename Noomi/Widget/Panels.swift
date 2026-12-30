import AppKit
import SwiftUI

/// Borderless, transparent panel that floats without stealing app focus.
class FloatingPanel: NSPanel {
    var allowsKey = false
    /// Called for ⌘V; return true when the pasteboard was taken (a picture) and the field should not see it.
    var onPaste: (() -> Bool)?
    /// Called for Esc when nothing inside had a use for it: a web page, a text field and an input
    /// method that is still composing all come first.
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        refreshBehavior()
    }

    /// Added to the usual behaviour by panels that need more.
    var extraBehavior: NSWindow.CollectionBehavior = []

    func refreshBehavior() {
        let base: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        collectionBehavior = base.union(extraBehavior)
    }

    /// Hidden but still in place: see-through and letting clicks pass. Panels like this show up in
    /// full-screen Spaces whatever their behaviour says, so they have to be made invisible instead.
    var covered = false {
        didSet {
            guard oldValue != covered else { return }
            alphaValue = covered ? 0 : 1
            ignoresMouseEvents = covered
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let onEscape { return onEscape() }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onEscape?() }

    // The app is rarely "active", so make sure editing shortcuts still reach the field.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let commandOnly = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
        // Before the text field gets it: a picture is not something it can paste.
        if commandOnly, event.charactersIgnoringModifiers == "v", onPaste?() == true { return true }
        if super.performKeyEquivalent(with: event) { return true }
        guard commandOnly else { return false }
        let actions: [String: Selector] = [
            "x": #selector(NSText.cut(_:)), "c": #selector(NSText.copy(_:)),
            "v": #selector(NSText.paste(_:)), "a": #selector(NSText.selectAll(_:)),
            "z": Selector(("undo:")),
        ]
        guard let action = actions[event.charactersIgnoringModifiers ?? ""] else { return false }
        return NSApp.sendAction(action, to: nil, from: self)
    }
}

/// Hosts the character and turns raw mouse events into click, drag and menu.
final class CharacterHostView: NSView {
    var onClick: () -> Void = {}
    var onDrag: (NSPoint) -> Void = { _ in }
    var onDragEnd: () -> Void = {}
    var onZoom: (CGFloat) -> Void = { _ in }
    var onMedia: () -> Void = {}
    var onPages: () -> Void = {}
    var makePageMenu: () -> NSMenu = { NSMenu() }
    var makeMenu: () -> NSMenu = { NSMenu() }
    private let hover: HoverState
    private var start = NSPoint.zero
    private var startOrigin = NSPoint.zero
    private var dragged = false
    private var pressedMedia = false
    private var pressedPages = false
    private var scrollSum: CGFloat = 0

    init(content: NSView, hover: HoverState) {
        self.hover = hover
        super.init(frame: .zero)
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hover.isHovering = true }
    override func mouseExited(with event: NSEvent) { hover.isHovering = false }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { return rightMouseDown(with: event) }
        start = NSEvent.mouseLocation
        startOrigin = window?.frame.origin ?? .zero
        dragged = false
        pressedMedia = isOnMediaIcon(event)
        pressedPages = isOnPageIcon(event)
        hover.isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard hover.isPressed else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        if !dragged, hypot(dx, dy) < 4 { return }
        dragged = true
        onDrag(NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy))
    }

    override func mouseUp(with event: NSEvent) {
        guard hover.isPressed else { return }
        hover.isPressed = false
        if dragged {
            onDragEnd()
        } else if pressedPages {
            if isOnPageIcon(event) { onPages() }
        } else if pressedMedia {
            if isOnMediaIcon(event) { onMedia() }
        } else if event.clickCount == 1 {
            // A double-click must not open the input and immediately close it.
            onClick()
        }
        pressedMedia = false
        pressedPages = false
    }

    private func isOnMediaIcon(_ event: NSEvent) -> Bool {
        isInside(hover.mediaFrame, event)
    }

    func isOnPageIcon(_ event: NSEvent) -> Bool {
        isInside(hover.pageFrame, event)
    }

    private func isInside(_ frame: CGRect, _ event: NSEvent) -> Bool {
        guard !frame.isEmpty else { return false }
        let point = convert(event.locationInWindow, from: nil)
        // The frame comes from SwiftUI, measured from the top.
        let flipped = CGPoint(x: point.x, y: bounds.height - point.y)
        return frame.insetBy(dx: -5, dy: -5).contains(flipped)
    }

    override func rightMouseDown(with event: NSEvent) {
        NSMenu.popUpContextMenu(isOnPageIcon(event) ? makePageMenu() : makeMenu(), with: event, for: self)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.modifierFlags.contains(.command) else { return }
        scrollSum += event.scrollingDeltaY
        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 20 : 0.5
        if abs(scrollSum) >= threshold {
            onZoom(scrollSum > 0 ? 0.1 : -0.1)
            scrollSum = 0
        }
    }
}

final class ActionMenuItem: NSMenuItem {
    private var handler: () -> Void = {}

    convenience init(_ title: String, key: String = "", on: Bool = false, handler: @escaping () -> Void) {
        self.init(title: title, action: #selector(run), keyEquivalent: key)
        self.handler = handler
        target = self
        state = on ? .on : .off
    }

    @objc private func run() { handler() }
}
