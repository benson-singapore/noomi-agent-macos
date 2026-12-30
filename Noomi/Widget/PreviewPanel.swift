import AppKit
import Observation
import SwiftUI

/// One action of the worn outfit, as the preview lists it.
struct PreviewClip: Identifiable, Equatable {
    var id: String
    var title: String
    var url: URL
    var framing: AvatarView.Framing
    var headers: [String: String] = [:]
    /// Unset, the file's name tells.
    var isVideo: Bool?
}

@Observable
final class PreviewState {
    var shown = false
    /// 0 → 1 while the circle pops in.
    var amount = 0.0
    var selected: String?
    /// Whether the sliders are open.
    var adjusting = false
    /// The row of moving pictures under the circle.
    let strip = PreviewStripState()

    private let model: AppModel
    /// Of the worn outfit: the desktop shows her the same way at once.
    var scale: Double { model.pictureFit.scale }
    var lift: Double { model.pictureFit.lift }
    var isAdjusted: Bool { model.pictureFit != PictureFit() }

    init(model: AppModel) { self.model = model }

    func adjust(scale: Double? = nil, lift: Double? = nil) {
        model.pictureFit = PictureFit(scale: scale ?? self.scale, lift: lift ?? self.lift)
    }

    func zoom(by step: Double) { adjust(scale: ((scale + step) * 100).rounded() / 100) }

    /// By a share of the circle's height, however far the picture is magnified.
    func raise(by share: Double) { adjust(lift: lift + share / scale) }
}

/// A large circle in the middle of the screen, for looking through the worn outfit's actions:
/// ← and → change them, ↑ ↓ + − place the picture in it, the rim resizes the circle, clicking
/// elsewhere puts it away.
final class PreviewPanelController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let panel = FloatingPanel()
    private let state: PreviewState
    private let container = PreviewHostView()
    private let strip: PreviewStripController
    private var clickMonitors: [Any] = []
    private var keyMonitor: Any?
    private var hideTask: Task<Void, Never>?
    private(set) var isOpen = false

    private static let sizeKey = "previewDiameter"
    private static let smallest: CGFloat = 280
    /// Room around the circle for its shadow.
    static let margin: CGFloat = 24

    init(model: AppModel) {
        self.model = model
        model.adoptOldFit()
        state = PreviewState(model: model)
        strip = PreviewStripController(model: model, selection: state)
        super.init()
        panel.allowsKey = true
        panel.delegate = self
        let host = FirstMouseHostingView(rootView: PreviewRoot(model: model, state: state) { [weak self] in
            self?.step($0)
        } pick: { [weak self] in
            self?.toggleStrip()
        } listChanged: { [weak self] in
            self?.placeStrip()
        })
        host.sizingOptions = []
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        container.onResize = { [weak self] in self?.resize(to: $0) }
        container.onResizeEnd = { [weak self] in
            guard let self else { return }
            UserDefaults.standard.set(Double(diameter), forKey: Self.sizeKey)
        }
        container.onOutside = { [weak self] in self?.close() }
        container.onMagnify = { [state] in state.adjust(scale: state.scale * (1 + $0)) }
        container.onRaise = { [state] in state.raise(by: $0) }
        container.isAdjusting = { [state] in state.adjusting }
        panel.contentView = container
    }

    func set(level: NSWindow.Level) {
        panel.level = level
        strip.panel.level = level
    }

    func toggle() { isOpen ? close() : open() }

    func open() {
        guard !isOpen else { return }
        hideTask?.cancel()
        hideTask = nil
        isOpen = true
        // Begin with what she is doing right now.
        let clips = model.previewClips
        let playing = model.avatarMedia.url
        state.selected = (clips.first { $0.url == playing } ?? clips.first)?.id
        state.amount = 0
        state.adjusting = false
        state.shown = true
        center()
        panel.orderFrontRegardless()
        panel.makeKey()
        watch()
        DispatchQueue.main.async { [state] in
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { state.amount = 1 }
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        unwatch()
        strip.close()
        withAnimation(.easeIn(duration: 0.16)) { state.amount = 0 }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, !Task.isCancelled else { return }
            panel.orderOut(nil)
            // Lets go of the video.
            state.shown = false
            hideTask = nil
        }
    }

    /// Larger or smaller by the sign; `nil` goes back to normal.
    func zoom(_ direction: Double?) {
        guard let direction else { return state.adjust(scale: 1, lift: 0) }
        state.zoom(by: direction > 0 ? 0.05 : -0.05)
    }

    private func step(_ by: Int) {
        let clips = model.previewClips
        guard !clips.isEmpty else { return }
        let index = clips.firstIndex { $0.id == state.selected } ?? 0
        state.selected = clips[(index + by + clips.count) % clips.count].id
        strip.follow()
    }

    private func toggleStrip() {
        if strip.isOpen { return strip.close() }
        // Both may need the place above the bar.
        state.adjusting = false
        strip.open(under: circle, of: panel)
    }

    private func placeStrip() { strip.place(under: circle, on: panel.screen) }

    func windowDidMove(_ notification: Notification) { placeStrip() }
    func windowDidResize(_ notification: Notification) { placeStrip() }

    /// Another window took the keyboard, so the arrow keys would no longer work.
    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: Size and place

    private var diameter: CGFloat { panel.frame.width - 2 * Self.margin }

    private var circle: NSRect { panel.frame.insetBy(dx: Self.margin, dy: Self.margin) }

    private func largest(on screen: NSScreen?) -> CGFloat {
        guard let area = screen?.visibleFrame else { return 600 }
        return max(Self.smallest, min(area.width, area.height) - 2 * Self.margin)
    }

    /// Always comes up in the middle of the screen the pointer is on, as large as it was left.
    private func center() {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let saved = UserDefaults.standard.double(forKey: Self.sizeKey)
        let wanted = saved > 0 ? saved : min(area.width, area.height) * 0.5
        place(min(max(wanted, Self.smallest), largest(on: screen)), around: NSPoint(x: area.midX, y: area.midY))
    }

    private func resize(to diameter: CGFloat) {
        place(min(max(diameter, Self.smallest), largest(on: panel.screen)),
              around: NSPoint(x: panel.frame.midX, y: panel.frame.midY))
    }

    private func place(_ diameter: CGFloat, around center: NSPoint) {
        // Even, so that the centre does not creep while resizing.
        let half = ((diameter + 2 * Self.margin) / 2).rounded()
        panel.setFrame(NSRect(x: center.x - half, y: center.y - half, width: 2 * half, height: 2 * half), display: true)
    }

    // MARK: Keys and clicking away

    private func watch() {
        unwatch()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let check: () -> Void = { [weak self] in
            guard let self else { return }
            let point = NSEvent.mouseLocation
            // The window's corners are see-through: a click there is beside the circle too.
            guard hypot(point.x - panel.frame.midX, point.y - panel.frame.midY) > diameter / 2 else { return }
            close()
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { _ in MainActor.assumeIsolated(check) }) {
            clickMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if event.window !== self?.panel, event.window !== self?.strip.panel { MainActor.assumeIsolated(check) }
            return event
        }) { clickMonitors.append(local) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, isOpen, event.window === panel else { return event }
            switch event.keyCode {
            case 123: step(-1)
            case 124: step(1)
            case 126: state.raise(by: 0.02)
            case 125: state.raise(by: -0.02)
            // + and −, with or without ⌘, also on the number pad; 0 goes back to normal.
            case 24, 69: zoom(1)
            case 27, 78: zoom(-1)
            case 29, 82: zoom(nil)
            case 53: strip.isOpen ? strip.close() : close()
            default: return event
            }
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

/// Takes the mouse for the circle: its rim resizes, the rest of it moves the window.
final class PreviewHostView: NSView {
    var onResize: (CGFloat) -> Void = { _ in }
    var onResizeEnd: () -> Void = {}
    var onOutside: () -> Void = {}
    var onMagnify: (Double) -> Void = { _ in }
    /// Upwards, as a share of the circle's height.
    var onRaise: (Double) -> Void = { _ in }
    var isAdjusting: () -> Bool = { false }
    private enum Drag { case move(NSPoint), resize(CGFloat) }
    private var drag: Drag?
    /// How far inwards from the edge the rim can be grabbed.
    private static let rim: CGFloat = 22

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    private var radius: CGFloat { bounds.width / 2 - PreviewPanelController.margin }

    /// From the middle of the circle.
    private func offset(_ event: NSEvent) -> CGVector {
        let point = convert(event.locationInWindow, from: nil)
        return CGVector(dx: point.x - bounds.midX, dy: point.y - bounds.midY)
    }

    private func distance(_ event: NSEvent) -> CGFloat {
        let offset = offset(event)
        return hypot(offset.dx, offset.dy)
    }

    /// Only the bar with the arrows, and the sliders over it, are SwiftUI's to handle.
    private var bar: NSRect {
        NSRect(x: bounds.midX - PreviewRoot.barWidth / 2, y: PreviewPanelController.margin + PreviewRoot.barInset(2 * radius),
               width: PreviewRoot.barWidth,
               height: PreviewRoot.barHeight + (isAdjusting() ? PreviewRoot.gap + PreviewRoot.slidersHeight : 0))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let inside = convert(point, from: superview)
        guard bounds.contains(inside) else { return nil }
        return bar.contains(inside) ? super.hitTest(point) : self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let distance = distance(event)
        if distance > radius + 4 { return onOutside() }
        if distance > radius - Self.rim {
            // Keeps the rim where it was taken hold of.
            drag = .resize(radius - distance)
        } else {
            let mouse = NSEvent.mouseLocation, origin = window?.frame.origin ?? .zero
            drag = .move(NSPoint(x: origin.x - mouse.x, y: origin.y - mouse.y))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        switch drag {
        case .move(let grip):
            window.setFrameOrigin(NSPoint(x: mouse.x + grip.x, y: mouse.y + grip.y))
        case .resize(let slack):
            onResize(2 * (hypot(mouse.x - window.frame.midX, mouse.y - window.frame.midY) + slack))
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        if case .resize = drag { onResizeEnd() }
        drag = nil
    }

    /// Two fingers or the wheel move the picture up and down; with ⌘ held they magnify it.
    override func scrollWheel(with event: NSEvent) {
        let points = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 10)
        guard points != 0, radius > 0 else { return }
        if event.modifierFlags.contains(.command) {
            onMagnify(points / 300)
        } else {
            onRaise(-points / (2 * radius))
        }
    }

    override func magnify(with event: NSEvent) { onMagnify(event.magnification) }

    override func mouseMoved(with event: NSEvent) {
        let distance = distance(event), offset = offset(event)
        guard distance <= radius + 4, distance > radius - Self.rim else { return NSCursor.arrow.set() }
        let position: NSCursor.FrameResizePosition
        if abs(offset.dx) > 2.4 * abs(offset.dy) {
            position = offset.dx > 0 ? .right : .left
        } else if abs(offset.dy) > 2.4 * abs(offset.dx) {
            position = offset.dy > 0 ? .top : .bottom
        } else if offset.dy > 0 {
            position = offset.dx > 0 ? .topRight : .topLeft
        } else {
            position = offset.dx > 0 ? .bottomRight : .bottomLeft
        }
        NSCursor.frameResize(position: position, directions: .all).set()
    }

    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }
}

struct PreviewRoot: View {
    let model: AppModel
    let state: PreviewState
    let step: (Int) -> Void
    /// Opens or closes the row of moving pictures.
    let pick: () -> Void
    let listChanged: () -> Void

    static let barWidth: CGFloat = 200
    static let barHeight: CGFloat = 34
    static let slidersHeight: CGFloat = 86
    static let gap: CGFloat = 6
    /// Between the bar and the bottom of the circle, where that is still wide enough for it.
    static func barInset(_ diameter: CGFloat) -> CGFloat { max(34, diameter * 0.07) }

    var body: some View {
        GeometryReader { space in
            let diameter = max(0, space.size.width - 2 * PreviewPanelController.margin)
            if state.shown {
                let clips = model.previewClips
                let index = clips.firstIndex { $0.id == state.selected } ?? 0
                ZStack(alignment: .bottom) {
                    if clips.indices.contains(index) {
                        let clip = clips[index]
                        AvatarView(url: clip.url, framing: clip.framing, headers: clip.headers, isVideo: clip.isVideo)
                        VStack(spacing: Self.gap) {
                            if state.adjusting { sliders }
                            bar(clip.title, index: index, count: clips.count)
                        }
                        .padding(.bottom, Self.barInset(diameter))
                    } else {
                        Text("当前形象没有可预览的动作").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(width: diameter, height: diameter)
                .background(.white)
                .clipShape(.circle)
                .overlay { Circle().strokeBorder(.white.opacity(0.85), lineWidth: 4) }
                .shadow(color: .black.opacity(0.28), radius: 12, y: 4)
                .scaleEffect(0.86 + 0.14 * state.amount)
                .opacity(min(1, state.amount * 1.6))
                .padding(PreviewPanelController.margin)
                .environment(\.colorScheme, .light)
                .onChange(of: clips.count) { listChanged() }
            }
        }
    }

    private func bar(_ title: String, index: Int, count: Int) -> some View {
        HStack(spacing: 4) {
            arrow("chevron.left", "上一个动作（←）", by: -1)
            Button(action: pick) {
                VStack(spacing: 0) {
                    Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        .foregroundStyle(state.strip.shown ? Color.accentColor : .black.opacity(0.85))
                    Text("\(index + 1) / \(count)").font(.system(size: 9)).monospacedDigit()
                        .foregroundStyle(.black.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("\(title)（点击从动态画面里选择）")
            button("slider.horizontal.3", "调整画面大小和上下位置") {
                if state.strip.shown { pick() }
                state.adjusting.toggle()
            }
                .foregroundStyle(state.adjusting ? Color.accentColor : .black.opacity(0.85))
            arrow("chevron.right", "下一个动作（→）", by: 1)
        }
        .padding(.horizontal, 4)
        .frame(width: Self.barWidth, height: Self.barHeight)
        // Plain colours: over a material the text may turn white in dark mode.
        .foregroundStyle(.black.opacity(0.85))
        .background(.white.opacity(0.85), in: .capsule)
    }

    private var sliders: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                button("minus", "缩小画面（⌘-）") { state.zoom(by: -0.05) }
                Slider(value: Binding(get: { state.scale }, set: { state.adjust(scale: $0) }), in: PictureFit.scales)
                    .accessibilityLabel("画面大小")
                button("plus", "放大画面（⌘+）") { state.zoom(by: 0.05) }
            }
            HStack(spacing: 0) {
                button("arrow.down", "画面下移（↓）") { state.raise(by: -0.02) }
                Slider(value: Binding(get: { state.lift }, set: { state.adjust(lift: $0) }), in: PictureFit.lifts)
                    .accessibilityLabel("画面上下位置")
                button("arrow.up", "画面上移（↑）") { state.raise(by: 0.02) }
            }
            HStack {
                Text("大小 \(Int((state.scale * 100).rounded()))%").monospacedDigit()
                Spacer()
                Button("恢复默认") { state.adjust(scale: 1, lift: 0) }
                    .buttonStyle(.plain)
                    .disabled(!state.isAdjusted)
                    .help("恢复默认（⌘0）")
            }
            .font(.system(size: 10))
            .padding(.horizontal, 10)
            .frame(height: 22)
        }
        .controlSize(.small)
        .padding(4)
        .frame(width: Self.barWidth, height: Self.slidersHeight)
        .foregroundStyle(.black.opacity(0.85))
        .background(.white.opacity(0.85), in: .rect(cornerRadius: 16))
    }

    private func arrow(_ symbol: String, _ help: String, by: Int) -> some View {
        button(symbol, help) { step(by) }
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 28)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
