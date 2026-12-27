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

    /// Starts a sound in place of the one before.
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
    }

    private static func gain(_ decibels: Float, _ volume: Double) -> Float {
        min(1, pow(10, decibels / 20) * Float(volume))
    }
}
