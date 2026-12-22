import SwiftUI

/// Shared between the island window and the view inside it.
@Observable
final class IslandState {
    /// Width of the camera housing, 0 on screens without one.
    var notchWidth: CGFloat = 0
    var barHeight: CGFloat = 36
    /// What the conversation shows, held a moment after it ends so the island can say goodbye.
    var live: IslandLive?
    /// Content fades in once the island has grown out of the notch.
    var shown = false

    var hasNotch: Bool { notchWidth > 0 }
}

/// The black pill at the top of the screen: Noomi on the left, what she is up to on the right.
struct IslandView: View {
    static let captionHeight: CGFloat = 30

    let model: AppModel
    let state: IslandState
    var onReply: () -> Void

    private var nudge: Nudge? { model.proactive.current }

    var body: some View {
        GeometryReader { geo in
            let radius = min(28, geo.size.height / 2)
            VStack(spacing: 0) {
                topRow
                    .frame(height: state.barHeight)
                if model.call.isActive { callRow }
                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .background(.black)
            .overlay(alignment: .bottom) { countdown }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: state.hasNotch ? 0 : radius,
                                              bottomLeadingRadius: radius, bottomTrailingRadius: radius,
                                              topTrailingRadius: state.hasNotch ? 0 : radius,
                                              style: .continuous))
        }
        .opacity(state.shown ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: state.shown)
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        .onTapGesture { tapped() }
        .onHover { inside in
            if nudge != nil { model.proactive.isHovering = inside }
        }
    }

    private func tapped() {
        if nudge != nil {
            model.proactive.tap()
        } else if model.call.isActive {
            model.call.interrupt()
        } else if state.live != nil {
            onReply()
        }
    }

    // MARK: Pieces

    private var topRow: some View {
        HStack(spacing: 0) {
            avatar
            if state.hasNotch {
                Spacer(minLength: state.notchWidth)
            } else {
                Text(centreLabel)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .contentTransition(.opacity)
            }
            rightIcon
                .frame(minWidth: 30)
        }
        .padding(.horizontal, 14)
    }

    private var clock: Pomodoro? {
        model.pomodoro.isShowing && model.settings.prefs.pomodoroIsland ? model.pomodoro : nil
    }

    private var centreLabel: String {
        if let nudge { return "\(nudge.kind.title)" }
        if state.live == nil, let clock {
            guard let phase = clock.phase else {
                return clock.upNext == .focus ? "休息结束，该专注了" : "专注完成，该休息了"
            }
            return "\(phase.emoji) \(phase.title)" + (clock.paused ? " · 已暂停" : "中")
        }
        return model.mood.caption
    }

    private var avatar: some View {
        let media = model.avatarMedia
        let side = state.barHeight - 12
        return AvatarView(url: media.url, framing: media.framing, headers: media.headers, isVideo: media.isVideo)
            .frame(width: side, height: side)
            .background(.white)
            .clipShape(.circle)
            .overlay(alignment: .bottomTrailing) {
                if let nudge {
                    Text(nudge.kind.emoji)
                        .font(.system(size: 11))
                        .offset(x: 6, y: 5)
                        .transition(.scale)
                }
            }
            .padding(2.5)
            .overlay { clockRing }
            .modifier(Bobbing(active: nudge != nil && !model.proactive.reading))
    }

    @ViewBuilder
    private var rightIcon: some View {
        if nudge != nil {
            if model.proactive.reading {
                if model.tts.isSpeaking {
                    WaveBars(color: .pink)
                } else if model.tts.isBusy {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "checkmark").foregroundStyle(.green)
                }
            } else {
                RingingBell()
                    .accessibilityLabel("有新消息，点一下听")
            }
        } else if state.live == nil, let clock {
            clockControl(clock)
        } else if let live = state.live {
            switch live {
            case .listening:
                Image(systemName: "mic.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.green)
                    .symbolEffect(.pulse, options: .repeating)
                    .accessibilityLabel("在听")
            case .thinking: ThinkingDots()
            case .speaking: WaveBars(color: .pink)
            case .working(let emoji): Text(emoji).font(.system(size: 16)).modifier(Wiggle())
            case .cheer: Cheer()
            case .poked(let emoji): Text(emoji).font(.system(size: 17)).modifier(Wiggle(fast: true))
            case .confused: Text("😵‍💫").font(.system(size: 17)).modifier(Wiggle())
            }
        }
    }

    /// What the call is doing or hearing, and the button that hangs up.
    private var callRow: some View {
        HStack(spacing: 8) {
            Text(callCaption)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                // The newest words matter most while someone is talking.
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.call.end()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 22)
                    .background(.red, in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .help("挂断")
            .accessibilityLabel("挂断")
        }
        .padding(.horizontal, 16)
        .frame(height: Self.captionHeight, alignment: .top)
    }

    private var callCaption: String {
        switch model.call.phase {
        case .preparing: "正在准备语音识别…"
        case .listening: model.call.heard.isEmpty ? "在听，说吧" : model.call.heard
        case .thinking: model.call.heard
        case .speaking: "直接开口就能打断"
        case nil: ""
        }
    }

    /// The progress of the running phase, drawn around her face.
    @ViewBuilder
    private var clockRing: some View {
        if nudge == nil, let clock, clock.isActive {
            PomodoroRing(clock: clock, lineWidth: 2)
        }
    }

    /// Pause and resume while it runs; once a round is over, the button that starts the next one.
    @ViewBuilder
    private func clockControl(_ clock: Pomodoro) -> some View {
        if let phase = clock.phase {
            Button {
                clock.paused ? clock.resume() : clock.pause()
            } label: {
                Image(systemName: clock.paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(.white.opacity(0.18), in: .circle)
                    .contentShape(.circle)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .help(clock.paused ? "继续" : "暂停")
            .accessibilityLabel(clock.paused ? "继续\(phase.title)" : "暂停\(phase.title)")
        } else if let next = clock.upNext {
            let focus = next == .focus
            Button {
                clock.startNext()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "play.fill").font(.system(size: 9, weight: .bold))
                    Text(focus ? "专注" : "休息").font(.system(size: 12, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(focus ? Color(red: 1, green: 0.32, blue: 0.27) : Color(red: 0.2, green: 0.72, blue: 0.45), in: .capsule)
                .contentShape(.capsule)
                .fixedSize()
            }
            .buttonStyle(.plain)
            .help(focus ? "开始下一个专注" : "开始休息")
            .accessibilityLabel(focus ? "开始专注" : "开始休息")
        }
    }

    /// A hairline that runs out as the card is about to leave.
    @ViewBuilder
    private var countdown: some View {
        if nudge != nil, !model.proactive.reading {
            GeometryReader { geo in
                Capsule()
                    .fill(.white.opacity(0.3))
                    .frame(width: max(0, geo.size.width * 0.5 * Double(model.proactive.secondsLeft) / Double(Proactive.stay)),
                           height: 2)
                    .frame(maxWidth: .infinity)
                    .animation(.linear(duration: 1), value: model.proactive.secondsLeft)
            }
            .frame(height: 2)
            .padding(.bottom, 3)
        }
    }
}

// MARK: Small animations

private struct Bobbing: ViewModifier {
    var active: Bool
    @State private var up = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(active && up ? 1.1 : 1)
            .onChange(of: active, initial: true) { _, on in
                if on {
                    withAnimation(.easeInOut(duration: 0.7).repeatForever()) { up = true }
                } else {
                    withAnimation(.default) { up = false }
                }
            }
    }
}

private struct Wiggle: ViewModifier {
    var fast = false
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(on ? 12 : -12))
            .onAppear {
                withAnimation(.easeInOut(duration: fast ? 0.12 : 0.35).repeatForever()) { on = true }
            }
    }
}

/// A bell that rings for a moment and rests, for something waiting to be heard.
private struct RingingBell: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.2)
            // Swings that die down over the first second, then stillness.
            let ring = t < 1.1 ? sin(t * 26) * 22 * (1 - t / 1.1) : 0
            Image(systemName: "bell.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.yellow)
                .rotationEffect(.degrees(ring), anchor: .top)
                .overlay(alignment: .topTrailing) {
                    Circle().fill(.red).frame(width: 7, height: 7).offset(x: 2, y: -1)
                }
        }
    }
}

struct WaveBars: View {
    var color: Color

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { index in
                    let phase = t * (5 + Double(index) * 1.3) + Double(index) * 1.7
                    Capsule()
                        .fill(color.gradient)
                        .frame(width: 3, height: 5 + 13 * abs(sin(phase)))
                }
            }
            .frame(height: 20)
        }
    }
}

private struct ThinkingDots: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(.white)
                        .frame(width: 5.5, height: 5.5)
                        .offset(y: -4 * max(0, sin(t * 6 - Double(index) * 0.8)))
                        .opacity(0.5 + 0.5 * max(0, sin(t * 6 - Double(index) * 0.8)))
                }
            }
        }
    }
}

/// A little firework after a finished answer.
private struct Cheer: View {
    @State private var burst = false

    var body: some View {
        ZStack {
            ForEach(0..<8, id: \.self) { index in
                let angle = Double(index) / 8 * 2 * .pi
                Text(index.isMultiple(of: 2) ? "✨" : "⭐️")
                    .font(.system(size: 8))
                    .offset(x: burst ? cos(angle) * 22 : 0, y: burst ? sin(angle) * 14 : 0)
                    .opacity(burst ? 0 : 1)
                    .scaleEffect(burst ? 1.2 : 0.3)
            }
            Text("🎉")
                .font(.system(size: 17))
                .scaleEffect(burst ? 1 : 0.2)
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.5)) { burst = true }
        }
    }
}
