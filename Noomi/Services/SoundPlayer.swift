import AVFoundation

/// Plays a sound low beside her voice, starting with it so that she is not kept waiting, then fades it out.
/// Apart from the speech players, so it goes with every kind of voice.
final class SoundPlayer {
    /// An action no longer than this is left to end by itself, however short the sentence.
    private static let brief: TimeInterval = 1.6

    /// From 0 to 1. The recordings are about equally loud, so one level does for all.
    /// What is playing follows a change at once.
    var effectVolume = 0.7 {
        didSet {
            guard effectVolume != oldValue else { return }
            current?.player.setVolume(Float(effectVolume), fadeDuration: 0.1)
        }
    }
    var sceneVolume = 0.45 {
        didSet { beds.forEach { $0.volume = sceneVolume } }
    }

    private struct Mix {
        let fadeIn: TimeInterval, fadeOut: TimeInterval

        static func of(_ kind: SoundEffect.Kind) -> Mix {
            switch kind {
            case .action: Mix(fadeIn: 0.1, fadeOut: 0.5)
            case .ambience: Mix(fadeIn: 0.4, fadeOut: 1)
            }
        }
    }

    private var current: (player: AVAudioPlayer, mix: Mix, brief: Bool)?
    /// On their way out, but still to be silenced at once when she is cut off.
    private var leaving: [AVAudioPlayer] = []

    /// Where she is: plays under everything else, from one reply to the next.
    private var beds: [SoundBed] = []
    private(set) var scene: String?

    /// What is heard in both places goes on undisturbed; the rest fades in and out.
    func enter(_ scene: SoundLibrary.Scene) {
        self.scene = scene.name
        let ids = scene.layers.map(\.id)
        beds.filter { !ids.contains($0.sound.id) }.forEach { $0.end(fade: 1) }
        beds = scene.layers.enumerated().map { layer, sound in
            if let bed = beds.first(where: { $0.sound.id == sound.id }) {
                bed.move(to: layer)
                return bed
            }
            return SoundBed(sound, layer: layer, volume: sceneVolume)
        }
    }

    func leave() { endBeds(fade: 1) }

    private func endBeds(fade: TimeInterval) {
        beds.forEach { $0.end(fade: fade) }
        beds = []
        scene = nil
    }

    /// Lower while she speaks.
    func duck(_ speaking: Bool) { beds.forEach { $0.duck(speaking) } }

    /// Starts a sound in place of the one before. The bed goes on underneath.
    func start(_ sound: SoundEffect) {
        finish()
        guard let url = sound.url, let player = try? AVAudioPlayer(contentsOf: url) else { return }
        let mix = Mix.of(sound.kind)
        player.currentTime = min(sound.start ?? 0, player.duration)
        let brief = sound.kind == .action && player.duration - player.currentTime <= Self.brief
        if sound.kind == .ambience { player.numberOfLoops = -1 }
        player.volume = 0
        guard player.play() else { return }
        player.setVolume(Float(effectVolume), fadeDuration: mix.fadeIn)
        current = (player, mix, brief)
    }

    /// Fades the sound out; a brief one is let ring to its end.
    func finish() {
        guard let (player, mix, brief) = current else { return }
        current = nil
        guard player.isPlaying else { return }
        leaving.append(player)
        let wait = brief ? player.duration - player.currentTime : mix.fadeOut
        if !brief { player.setVolume(0, fadeDuration: mix.fadeOut) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            player.stop()
            self?.leaving.removeAll { $0 === player }
        }
    }

    /// Silence, at once.
    func stop() {
        current?.player.stop()
        current = nil
        leaving.forEach { $0.stop() }
        leaving = []
        endBeds(fade: 0.2)
    }
}

/// One recording of her surroundings. It starts somewhere in its middle and is crossfaded
/// into itself, so that neither the beginning nor the seam is heard again and again.
private final class SoundBed {
    private static let crossfade: TimeInterval = 1.5

    let sound: SoundEffect
    /// The first is the place itself, the others are details in it.
    private var layer: Int
    var volume: Double {
        didSet { if volume != oldValue { player?.setVolume(level, fadeDuration: 0.1) } }
    }
    private var speaking = true
    private var loop: Task<Void, Never>?
    private var player: AVAudioPlayer?

    init(_ sound: SoundEffect, layer: Int, volume: Double) {
        self.sound = sound
        self.layer = layer
        self.volume = volume
        loop = Task { [weak self] in
            var first = true
            while !Task.isCancelled {
                guard let wait = self?.play(first: first) else { return }
                first = false
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    func duck(_ speaking: Bool) {
        guard speaking != self.speaking else { return }
        self.speaking = speaking
        player?.setVolume(level, fadeDuration: 0.6)
    }

    func move(to layer: Int) {
        guard layer != self.layer else { return }
        self.layer = layer
        player?.setVolume(level, fadeDuration: 0.6)
    }

    func end(fade: TimeInterval) {
        loop?.cancel()
        if let player { Self.fadeOut(player, fade) }
        player = nil
    }

    /// Starts one round in place of the last, and says how long until the next is due.
    private func play(first: Bool) -> TimeInterval? {
        guard let url = sound.url, let next = try? AVAudioPlayer(contentsOf: url) else { return nil }
        let start = min(sound.start ?? 0, next.duration)
        let last = next.duration - 3 * Self.crossfade
        next.currentTime = first && last > start ? .random(in: start...last) : start
        next.volume = 0
        guard next.play() else { return nil }
        next.setVolume(level, fadeDuration: first ? 0.8 : Self.crossfade)
        if let player { Self.fadeOut(player, Self.crossfade) }
        player = next
        return max(1, next.duration - next.currentTime - Self.crossfade)
    }

    private var level: Float {
        // A little louder in the pauses, and details a little lower than the place itself.
        min(1, Float(volume) * (speaking ? 1 : 1.4) * (layer == 0 ? 1 : 0.7))
    }

    private static func fadeOut(_ player: AVAudioPlayer, _ fade: TimeInterval) {
        player.setVolume(0, fadeDuration: fade)
        Task {
            try? await Task.sleep(for: .seconds(fade))
            player.stop()
        }
    }
}
