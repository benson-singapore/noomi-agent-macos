import AVFoundation

/// Plays a sound low beside her voice, starting with it so that she is not kept waiting, then fades it out.
/// Apart from the speech players, so it goes with every kind of voice.
final class SoundPlayer {
    /// An action no longer than this is left to end by itself, however short the sentence.
    private static let brief: TimeInterval = 1.6

    /// The recordings are about equally loud, so one set of levels, in decibels, does for all.
    private struct Mix {
        let level: Float
        let fadeIn: TimeInterval, fadeOut: TimeInterval

        static func of(_ kind: SoundEffect.Kind) -> Mix {
            switch kind {
            case .action: Mix(level: -9, fadeIn: 0.1, fadeOut: 0.5)
            case .ambience: Mix(level: -14, fadeIn: 0.4, fadeOut: 1)
            }
        }
    }

    private var current: (player: AVAudioPlayer, mix: Mix, brief: Bool)?
    /// On their way out, but still to be silenced at once when she is cut off.
    private var leaving: [AVAudioPlayer] = []

    /// Where she is: plays under everything else, from one reply to the next.
    private var bed: SoundBed?
    var scene: String? { bed?.scene.name }

    /// The same place again goes on undisturbed; another one fades in as the old one fades out.
    func enter(_ scene: SoundLibrary.Scene, volume: Double) {
        guard bed?.scene.name != scene.name else { return }
        leave()
        bed = SoundBed(scene, volume: volume)
    }

    func leave() {
        bed?.end(fade: 1)
        bed = nil
    }

    /// Lower while she speaks.
    func duck(_ speaking: Bool) { bed?.duck(speaking) }

    /// Starts a sound in place of the one before. The bed goes on underneath.
    func start(_ sound: SoundEffect, volume: Double) {
        finish()
        guard let url = sound.url, let player = try? AVAudioPlayer(contentsOf: url) else { return }
        let mix = Mix.of(sound.kind)
        player.currentTime = min(sound.start ?? 0, player.duration)
        let brief = sound.kind == .action && player.duration - player.currentTime <= Self.brief
        if sound.kind == .ambience { player.numberOfLoops = -1 }
        player.volume = 0
        guard player.play() else { return }
        player.setVolume(Self.gain(mix.level, volume), fadeDuration: mix.fadeIn)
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
        bed?.end(fade: 0.2)
        bed = nil
    }

    fileprivate static func gain(_ decibels: Float, _ volume: Double) -> Float {
        min(1, pow(10, decibels / 20) * Float(volume))
    }
}

/// The surroundings of one scene. Each recording starts somewhere in its middle and is crossfaded
/// into itself, so that neither the beginning nor the seam is heard again and again.
private final class SoundBed {
    private static let crossfade: TimeInterval = 1.5

    let scene: SoundLibrary.Scene
    private let volume: Double
    private var speaking = true
    private var loops: [Task<Void, Never>] = []
    private var playing: [(player: AVAudioPlayer, layer: Int)] = []

    init(_ scene: SoundLibrary.Scene, volume: Double) {
        self.scene = scene
        self.volume = volume
        loops = scene.layers.enumerated().map { layer, sound in
            Task { [weak self] in
                var first = true
                while !Task.isCancelled {
                    guard let wait = self?.play(sound, layer: layer, first: first) else { return }
                    first = false
                    try? await Task.sleep(for: .seconds(wait))
                }
            }
        }
    }

    func duck(_ speaking: Bool) {
        guard speaking != self.speaking else { return }
        self.speaking = speaking
        for (player, layer) in playing { player.setVolume(level(layer), fadeDuration: 0.6) }
    }

    func end(fade: TimeInterval) {
        loops.forEach { $0.cancel() }
        playing.forEach { Self.fadeOut($0.player, fade) }
        playing = []
    }

    /// Starts one round in place of the last, and says how long until the next is due.
    private func play(_ sound: SoundEffect, layer: Int, first: Bool) -> TimeInterval? {
        guard let url = sound.url, let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        let start = min(sound.start ?? 0, player.duration)
        let last = player.duration - 3 * Self.crossfade
        player.currentTime = first && last > start ? .random(in: start...last) : start
        player.volume = 0
        guard player.play() else { return nil }
        player.setVolume(level(layer), fadeDuration: first ? 0.8 : Self.crossfade)
        playing.filter { $0.layer == layer }.forEach { Self.fadeOut($0.player, Self.crossfade) }
        playing.removeAll { $0.layer == layer }
        playing.append((player, layer))
        return max(1, player.duration - player.currentTime - Self.crossfade)
    }

    /// The first layer is the place itself, the second a detail in it.
    private func level(_ layer: Int) -> Float {
        SoundPlayer.gain((speaking ? -18 : -15) - (layer == 0 ? 0 : 5), volume)
    }

    private static func fadeOut(_ player: AVAudioPlayer, _ fade: TimeInterval) {
        player.setVolume(0, fadeDuration: fade)
        Task {
            try? await Task.sleep(for: .seconds(fade))
            player.stop()
        }
    }
}
