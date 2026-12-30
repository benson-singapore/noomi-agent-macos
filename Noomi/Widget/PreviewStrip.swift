import AppKit
import Observation
import SwiftUI

@Observable
final class PreviewStripState {
    var shown = false
    /// How far the row is moved to the left, and how much of it is visible.
    private(set) var offset: CGFloat = 0
    private(set) var width: CGFloat = 0
    private(set) var count = 0

    static let cell = CGSize(width: 84, height: 112)
    static let gap: CGFloat = 10
    static let inset: CGFloat = 12
    static let title: CGFloat = 18
    static let height = cell.height + title + 2 * inset
    private static let pitch = cell.width + gap

    static func length(_ count: Int) -> CGFloat { CGFloat(max(count, 1)) * pitch - gap + 2 * inset }

    static func left(of index: Int) -> CGFloat { inset + CGFloat(index) * pitch }

    private var furthest: CGFloat { max(0, Self.length(count) - width) }

    func fit(width: CGFloat, count: Int) {
        guard width != self.width || count != self.count else { return }
        self.width = width
        self.count = count
        scroll(by: 0)
    }

    func scroll(by distance: CGFloat) { offset = min(max(offset + distance, 0), furthest) }

    func center(on index: Int) { scroll(by: Self.left(of: index) + Self.cell.width / 2 - width / 2 - offset) }

    /// Which clip is at this distance from the strip's left edge.
    func index(at x: CGFloat) -> Int? {
        let along = x + offset - Self.inset
        guard along >= 0 else { return nil }
        let index = Int(along / Self.pitch)
        return index < count && along - CGFloat(index) * Self.pitch <= Self.cell.width ? index : nil
    }

    /// Only these play: the ones in sight, and a few beside them so that they are there when they come in.
    var playing: Range<Int> {
        let first = max(0, min(count, Int((offset - Self.inset) / Self.pitch) - 2))
        return first..<max(first, min(count, Int((offset + width) / Self.pitch) + 3))
    }
}

/// The row of moving pictures under the preview circle, for picking an action by its looks.
final class PreviewStripController {
    let panel = FloatingPanel()
    private let model: AppModel
    private let selection: PreviewState
    private let state: PreviewStripState
    private var hideTask: Task<Void, Never>?

    init(model: AppModel, selection: PreviewState) {
        self.model = model
        self.selection = selection
        state = selection.strip
        let container = PreviewStripHostView()
        let host = FirstMouseHostingView(rootView: PreviewStripView(model: model, selection: selection))
        host.sizingOptions = []
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        container.onScroll = { [state] in state.scroll(by: $0) }
        container.onPick = { [weak self] in self?.pick(at: $0) }
        panel.contentView = container
    }

    var isOpen: Bool { state.shown }

    /// `circle` is the circle itself, without its shadow.
    func open(under circle: NSRect, of parent: NSWindow) {
        hideTask?.cancel()
        hideTask = nil
        state.shown = true
        panel.level = parent.level
        place(under: circle, on: parent.screen)
        if let index = selectedIndex { state.center(on: index) }
        // In front of the circle where there is no room below it.
        parent.addChildWindow(panel, ordered: .above)
        panel.alphaValue = 0
        fade(to: 1)
    }

    func close() {
        guard state.shown else { return }
        state.shown = false
        fade(to: 0)
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard let self, !Task.isCancelled else { return }
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            hideTask = nil
        }
    }

    func place(under circle: NSRect, on screen: NSScreen?) {
        guard state.shown, let area = (screen ?? NSScreen.main)?.visibleFrame else { return }
        let count = model.previewClips.count
        let width = min(PreviewStripState.length(count), max(circle.width, 660), area.width - 32).rounded()
        let height = PreviewStripState.height
        let x = min(max(circle.midX - width / 2, area.minX + 16), area.maxX - 16 - width)
        let below = circle.minY - 10 - height
        // Without room below, it goes right above the bar, which has to stay within reach.
        let y = below >= area.minY + 8 ? below
            : max(circle.minY + PreviewRoot.barInset(circle.width) + PreviewRoot.barHeight + PreviewRoot.gap, area.minY + 8)
        panel.setFrame(NSRect(x: x.rounded(), y: y.rounded(), width: width, height: height), display: true)
        state.fit(width: width, count: count)
    }

    /// Brings the chosen clip into the middle, after the arrow keys for instance.
    func follow() {
        guard state.shown, let index = selectedIndex else { return }
        withAnimation(.easeOut(duration: 0.22)) { state.center(on: index) }
    }

    private var selectedIndex: Int? { model.previewClips.firstIndex { $0.id == selection.selected } }

    private func pick(at x: CGFloat) {
        let clips = model.previewClips
        guard let index = state.index(at: x), clips.indices.contains(index) else { return }
        selection.selected = clips[index].id
        follow()
    }

    private func fade(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.16
            panel.animator().alphaValue = alpha
        }
    }
}

/// Takes the mouse for the strip: dragging and scrolling move the row, a click picks.
final class PreviewStripHostView: NSView {
    var onScroll: (CGFloat) -> Void = { _ in }
    var onPick: (CGFloat) -> Void = { _ in }
    private var start: CGFloat = 0
    private var last: CGFloat = 0
    private var dragged = false

    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func x(_ event: NSEvent) -> CGFloat { convert(event.locationInWindow, from: nil).x }

    override func mouseDown(with event: NSEvent) {
        start = x(event)
        last = start
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        let now = x(event)
        // A click may tremble a little.
        if !dragged, abs(now - start) < 4 { return }
        dragged = true
        onScroll(last - now)
        last = now
    }

    override func mouseUp(with event: NSEvent) {
        if !dragged { onPick(x(event)) }
    }

    /// An ordinary wheel only turns up and down, so that moves the row as well.
    override func scrollWheel(with event: NSEvent) {
        let sideways = event.scrollingDeltaX, upright = event.scrollingDeltaY
        let points = abs(sideways) >= abs(upright) ? sideways : upright
        onScroll(-points * (event.hasPreciseScrollingDeltas ? 1 : 12))
    }
}

private struct PreviewStripView: View {
    let model: AppModel
    let selection: PreviewState
    private var state: PreviewStripState { selection.strip }

    var body: some View {
        let clips = model.previewClips
        ZStack(alignment: .topLeading) {
            Color.white.opacity(0.92)
            if state.shown {
                ForEach(Array(clips.enumerated()).filter { state.playing.contains($0.offset) }, id: \.element.id) { index, clip in
                    cell(clip)
                        .offset(x: PreviewStripState.left(of: index) - state.offset, y: PreviewStripState.inset)
                }
            }
        }
        .clipShape(.rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.black.opacity(0.12)) }
        .environment(\.colorScheme, .light)
    }

    private func cell(_ clip: PreviewClip) -> some View {
        let chosen = clip.id == selection.selected
        let size = PreviewStripState.cell
        return VStack(spacing: 0) {
            // As much of the figure as fits, from the top: the action is what matters here.
            AvatarView(url: clip.url, framing: .init(focus: CGPoint(x: 0.5, y: 0)), headers: clip.headers, isVideo: clip.isVideo)
                .frame(width: size.width, height: size.height)
                .background(.black.opacity(0.05))
                .clipShape(.rect(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(chosen ? Color.accentColor : .black.opacity(0.1), lineWidth: chosen ? 3 : 1)
                }
            Text(clip.title)
                .font(.system(size: 10, weight: chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? Color.accentColor : .black.opacity(0.75))
                .lineLimit(1)
                .frame(width: size.width, height: PreviewStripState.title, alignment: .bottom)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(clip.title)
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { selection.selected = clip.id }
    }
}
