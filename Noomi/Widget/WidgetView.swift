import SwiftUI

@Observable
final class HoverState {
    var isHovering = false
    var isPressed = false
    /// Where the preview icon is, in the view's own top-left coordinates; empty while it is not shown.
    var mediaFrame = CGRect.zero
    /// The same for the badge of the background pages.
    var pageFrame = CGRect.zero
}

/// The character on the desktop. Mouse handling lives in the hosting AppKit view.
struct WidgetView: View {
    let model: AppModel
    let hover: HoverState

    static let margin: CGFloat = 16
    static let headroom: CGFloat = 26

    private var prefs: Preferences { model.settings.prefs }
    private var scale: CGFloat { prefs.scale }

    var body: some View {
        Group {
            switch prefs.style {
            case .capsule: capsule
            case .circle: circle
            }
        }
        .scaleEffect(hover.isPressed ? 0.96 : hover.isHovering ? 1.04 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hover.isHovering)
        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: hover.isPressed)
        .padding(.horizontal, Self.margin * scale)
        .padding(.bottom, Self.margin * scale)
        .padding(.top, Self.headroom * scale)
        .fixedSize()
    }

    private var capsule: some View {
        HStack(spacing: 12 * scale) {
            avatar(size: 52)
            VStack(alignment: .leading, spacing: 1) {
                Text(prefs.name)
                    .font(.system(size: 19 * scale, weight: .medium, design: .rounded))
                    .foregroundStyle(.white)
                Text(model.mood.caption)
                    .font(.system(size: 10 * scale))
                    .foregroundStyle(.white.opacity(0.6))
                    .contentTransition(.opacity)
            }
            .lineLimit(1)
        }
        .padding(.leading, 6 * scale)
        .padding(.trailing, 22 * scale)
        .frame(height: 64 * scale)
        .background(.black.opacity(prefs.glassTint), in: .capsule)
        .glassEffect(.regular, in: .capsule)
        .environment(\.colorScheme, .dark)
    }

    private var circle: some View {
        avatar(size: 80)
            .padding(6 * scale)
            .background(.white.opacity(min(1, prefs.glassTint + 0.25)), in: .circle)
            .glassEffect(.regular, in: .circle)
            .environment(\.colorScheme, .light)
    }

    private func avatar(size: CGFloat) -> some View {
        let side = size * scale
        // The countdown or the call takes the top of her head; the corner badges then hug the rim of the
        // avatar at the upper left and right, level with the ends of it. Page and media badges take the left rim, the mood emoji the right one.
        let topBusy = model.pomodoro.isShowing || model.call.isActive
        let badge: CGFloat = 26
        let radius = size / 2
        let centerY: CGFloat = 27   // Just below the countdown, which reaches 13 down from the top.
        let rimInset = radius - (radius * radius - (centerY - radius) * (centerY - radius)).squareRoot()
        let leftX = rimInset - 3 - badge / 2
        let pageX: CGFloat = topBusy ? leftX : -9
        let pageY: CGFloat = topBusy ? centerY - badge / 2 : -16
        let mediaY: CGFloat = topBusy ? centerY - badge / 2 + (model.backgroundPages.isEmpty ? 0 : 26)
            : (model.backgroundPages.isEmpty ? -16 : 12)
        // Further down the rim the circle bends in, so the second badge follows it.
        let mediaDrop = min(centerY + (model.backgroundPages.isEmpty ? 0 : 26) - radius, radius * 0.95)
        let mediaInset = radius - (radius * radius - mediaDrop * mediaDrop).squareRoot()
        let mediaX: CGFloat = topBusy ? mediaInset - 3 - badge / 2 : -9
        let media = model.avatarMedia
        return AvatarView(url: media.url, framing: media.framing, headers: media.headers, isVideo: media.isVideo)
            .frame(width: side, height: side)
            .background(.white)
            .clipShape(.circle)
            .overlay {
                if model.mood == .speaking {
                    SpeakingRing().padding(-3 * scale)
                }
            }
            .overlay {
                if model.pomodoro.isActive {
                    PomodoroRing(clock: model.pomodoro, lineWidth: 3.2 * scale).padding(-3.5 * scale)
                }
            }
            .overlay(alignment: .topLeading) {
                MediaBadge(items: model.mediaBadge, size: 26 * scale) { hover.mediaFrame = $0 }
                    // Below the badge of the background pages when both are there.
                    .offset(x: mediaX * scale, y: mediaY * scale)
            }
            .overlay(alignment: .topLeading) {
                if !model.backgroundPages.isEmpty {
                    PageBadge(music: model.backgroundPages.contains(BuiltinSites.musicID),
                              count: model.backgroundPages.count, size: 26 * scale) { hover.pageFrame = $0 }
                        .offset(x: pageX * scale, y: pageY * scale)
                        .onDisappear { hover.pageFrame = .zero }
                }
            }
            // On a call the phone takes the top of her head; with a countdown there too, it moves below.
            .overlay(alignment: model.pomodoro.isShowing ? .bottom : .top) {
                if model.call.isActive {
                    CallBadge(startedAt: model.call.startedAt, scale: scale)
                        .offset(y: (model.pomodoro.isShowing ? 9 : -13) * scale)
                }
            }
            // The countdown sits on top of her head, in the middle, where nothing can cut it off.
            .overlay(alignment: .top) {
                if model.pomodoro.isShowing {
                    ClockBadge(clock: model.pomodoro, scale: scale)
                        .offset(y: -13 * scale)
                }
            }
            .overlay(alignment: .topTrailing) {
                if prefs.showMoodBadge {
                    // Over a busy top the emoji moves to the right rim, level with the page badge.
                    let moodSize = 24 * 1.3
                    MoodBadge(emoji: model.mood.emoji, size: 24 * scale)
                        .offset(x: (topBusy ? 3 - rimInset + moodSize / 2 : 9) * scale,
                                y: (topBusy ? centerY - moodSize / 2 : -18) * scale)
                }
            }
            // Keeps the badge above its siblings.
            .zIndex(1)
    }
}

/// On a call, and for how long.
private struct CallBadge: View {
    let startedAt: Date?
    var scale: CGFloat

    var body: some View {
        TimelineView(.periodic(from: startedAt ?? .now, by: 1)) { timeline in
            HStack(spacing: 3 * scale) {
                Image(systemName: "phone.fill")
                    .font(.system(size: 10 * scale, weight: .bold))
                    .foregroundStyle(.green)
                if let startedAt {
                    Text(Self.duration(timeline.date.timeIntervalSince(startedAt)))
                        .font(.system(size: 13 * scale, weight: .bold, design: .rounded))
                        .monospacedDigit()
                } else {
                    Text("接通中")
                        .font(.system(size: 11 * scale, weight: .bold, design: .rounded))
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8 * scale)
        .padding(.vertical, 3.5 * scale)
        .background(.black.opacity(0.78), in: .capsule)
        .overlay(Capsule().strokeBorder(.green.opacity(0.85), lineWidth: 1.5 * scale))
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        .fixedSize()
        .allowsHitTesting(false)
    }

    /// "03:07", and "1:02:09" once past the hour.
    private static func duration(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}

/// Pages are running; a click shows or puts away the latest. Clicks are taken by the hosting view.
private struct PageBadge: View {
    var music: Bool
    var count: Int
    var size: CGFloat
    var onFrame: (CGRect) -> Void

    var body: some View {
        Image(systemName: music ? "music.note" : "play.rectangle.fill")
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Color.red.gradient, in: .circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text("\(count)")
                        .font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, size * 0.18)
                        .background(.black.opacity(0.75), in: .capsule)
                        .offset(x: size * 0.18, y: -size * 0.12)
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
    }
}

/// "She sent something": stays on her until it has been looked at. Clicks are taken by the hosting view.
private struct MediaBadge: View {
    let items: [MediaItem]
    var size: CGFloat
    var onFrame: (CGRect) -> Void
    @State private var bob = false

    var body: some View {
        ZStack {
            if let first = items.first {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: items.allSatisfy { $0.kind == first.kind } ? first.symbol : "photo.on.rectangle.fill")
                        .font(.system(size: size * 0.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: size, height: size)
                        .background(Color.pink.gradient, in: .circle)
                        .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    if items.count > 1 {
                        Text("\(items.count)")
                            .font(.system(size: size * 0.4, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, size * 0.18)
                            .background(.black.opacity(0.75), in: .capsule)
                            .offset(x: size * 0.18, y: -size * 0.12)
                    }
                }
                .offset(y: bob ? -2 : 1)
                .transition(.scale(scale: 0.2).combined(with: .opacity))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
                .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever()) { bob = true } }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.55), value: items.isEmpty)
        .onChange(of: items.isEmpty) { _, empty in if empty { onFrame(.zero) } }
    }
}

private struct SpeakingRing: View {
    @State private var pulse = false

    var body: some View {
        Circle()
            .stroke(.pink.gradient, lineWidth: 2)
            .scaleEffect(pulse ? 1.08 : 1)
            .opacity(pulse ? 0.35 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.55).repeatForever()) { pulse = true }
            }
    }
}

struct MoodBadge: View {
    var emoji: String?
    var size: CGFloat

    var body: some View {
        ZStack {
            if let emoji {
                FloatingEmoji(emoji: emoji, size: size)
                    .id(emoji)
                    .transition(.scale(scale: 0.2, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        .frame(width: size * 1.3, height: size * 1.3)
        .animation(.spring(response: 0.35, dampingFraction: 0.55), value: emoji)
    }
}

private struct FloatingEmoji: View {
    var emoji: String
    var size: CGFloat
    @State private var up = false

    var body: some View {
        Text(emoji)
            .font(.system(size: size * 0.82))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .offset(y: up ? -3 : 1)
            .rotationEffect(.degrees(up ? 6 : -4))
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever()) { up = true }
            }
    }
}

/// The time left in the running pomodoro as a ring that empties clockwise from the top.
struct PomodoroRing: View {
    let clock: Pomodoro
    var lineWidth: CGFloat

    var body: some View {
        let focus = clock.phase == .focus
        let color = focus ? Color(red: 1, green: 0.27, blue: 0.23) : Color(red: 0.25, green: 0.8, blue: 0.5)
        ZStack {
            Circle().stroke(.black.opacity(0.18), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.004, 1 - clock.progress))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(0.55), radius: lineWidth * 0.8)
                .animation(.linear(duration: 1), value: clock.remaining)
        }
        .opacity(clock.paused ? 0.45 : 1)
        .allowsHitTesting(false)
        .accessibilityLabel("番茄钟剩余 \(Pomodoro.spoken(clock.remaining))")
    }
}

/// The time left, on the avatar's shoulder, for as long as a round runs.
private struct ClockBadge: View {
    let clock: Pomodoro
    var scale: CGFloat

    var body: some View {
        let focus = (clock.phase ?? clock.upNext) == .focus
        HStack(spacing: 3 * scale) {
            Text(clock.phase?.emoji ?? (clock.upNext == .focus ? "🍅" : "☕️"))
                .font(.system(size: 11 * scale))
            if clock.isActive {
                Text(Pomodoro.clock(clock.remaining))
                    .font(.system(size: 13 * scale, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            } else {
                Text(clock.upNext == .focus ? "待专注" : "待休息")
                    .font(.system(size: 11 * scale, weight: .bold, design: .rounded))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8 * scale)
        .padding(.vertical, 3.5 * scale)
        .background(.black.opacity(0.78), in: .capsule)
        .overlay(Capsule().strokeBorder((focus ? Color.red : Color.green).opacity(0.85), lineWidth: 1.5 * scale))
        .opacity(clock.paused ? 0.6 : 1)
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        .animation(.default, value: clock.remaining)
        .allowsHitTesting(false)
    }
}
