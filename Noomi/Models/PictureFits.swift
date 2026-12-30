import Foundation
import Observation

/// How large and how high the picture of an outfit sits in its circle, set in the large preview.
struct PictureFit: Codable, Equatable {
    var scale = 1.0
    /// Upwards, as a share of the circle's height at normal size.
    var lift = 0.0

    static let scales = 0.4...3.0
    static let lifts = -1.5...1.5

    var clamped: PictureFit {
        PictureFit(scale: min(max(scale, Self.scales.lowerBound), Self.scales.upperBound),
                   lift: min(max(lift, Self.lifts.lowerBound), Self.lifts.upperBound))
    }

    func applied(to base: AvatarView.Framing) -> AvatarView.Framing {
        var framing = base
        framing.scale = scale
        framing.lift = lift
        return framing
    }
}

/// One fit per outfit, on top of what the wardrobe says. The desktop and the preview both use it.
@Observable
final class PictureFits {
    private var fits: [String: PictureFit] = [:]
    @ObservationIgnored private let defaults = UserDefaults.standard
    private static let key = "pictureFits"

    init() {
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([String: PictureFit].self, from: data) { fits = saved }
    }

    subscript(id: String) -> PictureFit {
        get { fits[id] ?? PictureFit() }
        set {
            let fit = newValue.clamped
            guard fit != self[id] else { return }
            fits[id] = fit == PictureFit() ? nil : fit
            if let data = try? JSONEncoder().encode(fits) { defaults.set(data, forKey: Self.key) }
        }
    }

    /// The preview used to have one setting of its own; it goes to the outfit being worn.
    func adoptOldSetting(for id: String) {
        guard let scale = defaults.object(forKey: "previewScale") as? Double else { return }
        let lift = defaults.double(forKey: "previewLift")
        defaults.removeObject(forKey: "previewScale")
        defaults.removeObject(forKey: "previewLift")
        if fits[id] == nil { self[id] = PictureFit(scale: scale, lift: lift) }
    }
}
