import AVFoundation

/// Plays a sound beside her voice: up front for a moment, then low underneath, then faded out.
/// Apart from the speech players, so it goes with every kind of voice.
final class SoundPlayer {
    /// How long a sound is heard by itself before she speaks.
    private static let lead: TimeInterval = 0.8
    /// A sound no longer than this is heard to its end first.
    private static let brief: TimeInterval = 1.6

    /// The recordings are about equally loud, so one set of levels, in decibels, does for all.
    private struct Mix {
        let front: Float, under: Float
        let fadeIn: TimeInterval, settle: TimeInterval, fadeOut: TimeInterval

        static func of(_ kind: SoundEffect.Kind) -> Mix {
            switch kind {
            case .action: Mix(front: -4, under: -12, fadeIn: 0.1, settle: 0.3, fadeOut: 0.5)
            case .ambience: Mix(front: -8, under: -16, fadeIn: 0.4, settle: 0.5, fadeOut: 1)
            }
        }
    }

    private var current: (player: AVAudioPlayer, mix: Mix, volume: Float)?
    /// On their way out, but still to be silenced at once when she is cut off.
    private var leaving: [AVAudioPlayer] = []

    /// Starts a sound in place of the one before. Returns how long to wait before speaking.
    func start(_ sound: SoundEffect, volume: Double) -> TimeInterval {
        finish()
        guard let url = sound.url, let player = try? AVAudioPlayer(contentsOf: url) else { return 0 }
        let mix = Mix.of(sound.kind)
        player.currentTime = min(sound.start ?? 0, player.duration)
        let remaining = player.duration - player.currentTime
        if sound.kind == .ambience { player.numberOfLoops = -1 }
        player.volume = 0
        guard player.play() else { return 0 }
        player.setVolume(Self.gain(mix.front, volume), fadeDuration: mix.fadeIn)
        current = (player, mix, Float(volume))
        return sound.kind == .action && remaining <= Self.brief ? remaining : Self.lead
    }

    /// Makes room for her voice.
    func settle() {
        guard let current else { return }
        current.player.setVolume(Self.gain(current.mix.under, Double(current.volume)), fadeDuration: current.mix.settle)
    }

    /// Fades the sound out.
    func finish() {
        guard let (player, mix, _) = current else { return }
        current = nil
        guard player.isPlaying else { return }
        leaving.append(player)
        player.setVolume(0, fadeDuration: mix.fadeOut)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(mix.fadeOut))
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
