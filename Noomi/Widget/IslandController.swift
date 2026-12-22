import AppKit
import SwiftUI

/// Window that may sit over the menu bar, where the camera housing is.
private final class IslandPanel: FloatingPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Puts the island at the top of the main screen and animates it between its sizes.
final class IslandController: NSObject {
    private let model: AppModel
    private let panel = IslandPanel()
    private let state = IslandState()
    private let openInput: () -> Void
    private var visible = false
    private var lingerTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    private var lastSize = CGSize.zero
    private var baseHeight: CGFloat = 36

    private static let side: CGFloat = 58
    /// Added to each side while the pomodoro countdown is showing.
    private static let clockExtra: CGFloat = 30

    init(model: AppModel, openInput: @escaping () -> Void) {
        self.model = model
        self.openInput = openInput
        super.init()
        panel.level = .statusBar
        panel.extraBehavior = [.ignoresCycle]
        panel.refreshBehavior()
        let host = FirstMouseHostingView(rootView: IslandView(model: model, state: state) { [weak self] in
            self?.openInput()
        })
        host.sizingOptions = []
        panel.contentView = host
        measureScreen()
        observe()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: Geometry

    /// The menu bar screen, where the camera housing is.
    private var screen: NSScreen? { NSScreen.screens.first }

    private func measureScreen() {
        guard let screen else { return }
        let inset = screen.safeAreaInsets.top
        if inset > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            state.notchWidth = screen.frame.width - left.width - right.width
            baseHeight = inset
        } else {
            state.notchWidth = 0
            baseHeight = 36
        }
        applyHeight()
    }

    private func applyHeight() {
        state.barHeight = max(24, baseHeight + model.settings.prefs.islandExtraHeight)
    }

    @objc private func screensChanged() {
        measureScreen()
        if visible { apply(animated: false) }
    }

    private var compactWidth: CGFloat {
        // The countdown needs room beside the camera housing, or its digits slip under it.
        let clockRoom: CGFloat = showsClock && model.proactive.current == nil ? 2 * Self.clockExtra : 0
        let base = state.hasNotch ? state.notchWidth + 2 * Self.side + clockRoom : 210 + clockRoom
        let width = max(state.notchWidth + 60, base + model.settings.prefs.islandExtraWidth)
        // A call needs room for its line of captions.
        return model.call.isActive ? max(width, 360) : width
    }

    private var targetSize: CGSize {
        CGSize(width: compactWidth, height: state.barHeight + (model.call.isActive ? IslandView.captionHeight : 0))
    }

    private func frame(for size: CGSize) -> NSRect {
        guard let screen else { return .zero }
        // On a screen without a camera housing the island floats just under the top edge.
        let drop: CGFloat = state.hasNotch ? 0 : 6
        return NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height - drop,
                      width: size.width, height: size.height)
    }

    // MARK: Showing and hiding

    private var wanted: Bool { model.proactive.current != nil || state.live != nil || showsClock }

    /// The pomodoro countdown keeps the island up for as long as it runs.
    private var showsClock: Bool { model.pomodoro.isShowing && model.settings.prefs.pomodoroIsland }

    private func observe() {
        withObservationTracking {
            let live = model.islandLive
            let nudge = model.proactive.current
            panel.covered = model.islandCovered
            let clock = showsClock
            applyHeight()
            followLive(live)
            if nudge != nil || state.live != nil || clock { show() } else { hide() }
            if visible { apply(animated: true) }
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.observe() }
        }
    }

    /// The conversation's activity stays a moment after it ends, and changes are not flickery.
    private func followLive(_ live: IslandLive?) {
        if let live {
            lingerTask?.cancel()
            lingerTask = nil
            if state.live != live { state.live = live }
        } else if state.live != nil, lingerTask == nil {
            let finished = state.live == .cheer
            lingerTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(finished ? 2.2 : 1.2))
                guard let self, !Task.isCancelled else { return }
                state.live = nil
                lingerTask = nil
            }
        }
    }

    private func show() {
        // Called while it was on its way out: that is over, it has to come in again from the start.
        // Cancelling alone would leave it half-way, collapsed and see-through.
        if hideTask != nil { visible = false }
        hideTask?.cancel()
        hideTask = nil
        guard !visible else { return }
        visible = true
        guard screen != nil else { return }
        measureScreen()
        // It starts as narrow as the camera housing, so it seems to grow out of it.
        let start = state.hasNotch
            ? CGSize(width: state.notchWidth, height: state.barHeight)
            : CGSize(width: compactWidth * 0.5, height: state.barHeight * 0.6)
        var from = frame(for: start)
        if !state.hasNotch { from.origin.y = (screen?.frame.maxY ?? 0) }
        state.shown = false
        panel.setFrame(from, display: true)
        panel.orderFrontRegardless()
        lastSize = start
        DispatchQueue.main.async { [self] in
            animate(to: frame(for: targetSize), duration: 0.55, curve: Self.bounce)
            state.shown = true
            lastSize = targetSize
            knockIfNeeded()
        }
    }

    private func hide() {
        guard visible, hideTask == nil else { return }
        state.shown = false
        hideTask = Task { [weak self] in
            guard let self else { return }
            let size = state.hasNotch
                ? CGSize(width: state.notchWidth, height: state.barHeight)
                : CGSize(width: compactWidth * 0.5, height: state.barHeight * 0.6)
            var away = frame(for: size)
            if !state.hasNotch { away.origin.y = screen?.frame.maxY ?? 0 }
            animate(to: away, duration: 0.35, curve: Self.settle)
            try? await Task.sleep(for: .milliseconds(380))
            if Task.isCancelled { return }
            panel.orderOut(nil)
            visible = false
            hideTask = nil
        }
    }

    private func apply(animated: Bool) {
        let size = targetSize
        guard size != lastSize || !animated else { return }
        let growing = size.width * size.height > lastSize.width * lastSize.height
        lastSize = size
        if animated {
            animate(to: frame(for: size), duration: growing ? 0.5 : 0.3, curve: growing ? Self.bounce : Self.settle)
        } else {
            panel.setFrame(frame(for: size), display: true)
        }
    }

    /// A short pop sideways, like a knock on the glass, when she arrives with something to say.
    private func knockIfNeeded() {
        guard model.proactive.current != nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard let self, visible, model.proactive.current != nil, !model.proactive.reading else { return }
            let base = frame(for: targetSize)
            for grow in [14.0, 0.0, 10.0, 0.0] {
                var pop = base
                pop.size.width += grow
                pop.origin.x -= grow / 2
                animate(to: pop, duration: 0.14, curve: Self.settle)
                try? await Task.sleep(for: .milliseconds(150))
                if !visible || model.proactive.reading { return }
            }
        }
    }

    private static let bounce = CAMediaTimingFunction(controlPoints: 0.25, 1.35, 0.45, 1)
    private static let settle = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)

    private func animate(to frame: NSRect, duration: Double, curve: CAMediaTimingFunction) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = curve
            panel.animator().setFrame(frame, display: true)
        }
    }
}
