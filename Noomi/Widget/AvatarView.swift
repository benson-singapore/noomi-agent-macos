import AVFoundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Shows a looping, muted video or a (possibly animated) image, filling its frame.
struct AvatarView: NSViewRepresentable {
    var url: URL?
    var framing = Framing()
    /// Sent along when the video is streamed from a server that wants a key.
    var headers: [String: String] = [:]
    /// Whether the address is a video, when its name does not say (a streamed one has no extension).
    var isVideo: Bool?

    /// Magnification, and which part of the picture stays in view (0,0 is top left).
    struct Framing: Equatable {
        var zoom: CGFloat = 1
        var focus = CGPoint(x: 0.5, y: 0.5)
        /// Shows the whole picture, with margins where it does not fit, instead of filling the frame.
        var whole = false
        /// On top of the above: magnifies around the middle of the frame, below 1 with margins, after
        /// moving the picture up by this share of the frame's height.
        var scale: CGFloat = 1
        var lift: CGFloat = 0
    }

    func makeNSView(context: Context) -> AvatarMediaView { AvatarMediaView() }

    func updateNSView(_ view: AvatarMediaView, context: Context) {
        view.show(url, framing: framing, headers: headers, isVideo: isVideo)
    }
}

/// The worn outfit's clips, opened ahead of time so that a change of expression need not wait for them.
enum ClipCache {
    private static var assets: [URL: AVURLAsset] = [:]
    private static var sizes: [URL: CGSize] = [:]

    /// Opens these clips and lets go of all others. Only files: streamed clips are not fetched here.
    static func keep(_ urls: [URL]) {
        let wanted = Set(urls.filter { $0.isFileURL && isMovie($0) })
        guard wanted != Set(assets.keys) else { return }
        assets = assets.filter { wanted.contains($0.key) }
        sizes = sizes.filter { wanted.contains($0.key) }
        for url in wanted where assets[url] == nil {
            let asset = AVURLAsset(url: url)
            assets[url] = asset
            Task {
                _ = try? await asset.load(.isPlayable, .duration)
                let size = await naturalSize(of: asset)
                if assets[url] === asset { sizes[url] = size }
            }
        }
    }

    static func asset(for url: URL) -> AVURLAsset? { assets[url] }
    static func size(for url: URL) -> CGSize? { sizes[url] }

    static func isMovie(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
    }

    static func naturalSize(of asset: AVURLAsset) async -> CGSize? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let size = try? await track.load(.naturalSize),
              let transform = try? await track.load(.preferredTransform) else { return nil }
        let shown = size.applying(transform)
        return CGSize(width: abs(shown.width), height: abs(shown.height))
    }
}

final class AvatarMediaView: NSView {
    /// One picture or clip, with everything that keeps it on screen. The looper belongs here: letting
    /// go of it empties the player's queue, and the picture disappears at once.
    private final class Stage {
        let url: URL
        let layer: CALayer
        var framing: AvatarView.Framing
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
        var naturalSize: CGSize?
        var sizeKnown = false
        var observers: [NSKeyValueObservation] = []

        init(url: URL, layer: CALayer, framing: AvatarView.Framing) {
            self.url = url
            self.layer = layer
            self.framing = framing
        }

        func close() {
            observers = []
            player?.pause()
            looper?.disableLooping()
            layer.removeFromSuperlayer()
        }
    }

    private var url: URL?
    /// What is on screen, and what will replace it as soon as it has a frame to show.
    private var current: Stage?
    private var pending: Stage?
    private var fallback: Task<Void, Never>?
    private var framing = AvatarView.Framing()
    private var headers: [String: String] = [:]
    private var isVideo: Bool?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        // The system drops a video's picture while the Mac sleeps or is locked.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.addObserver(self, selector: #selector(rebuild), name: name, object: nil)
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(rebuild), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
    }

    /// Loads the same picture or clip again from the start.
    @objc private func rebuild() {
        guard let url else { return }
        load(url)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ newURL: URL?, framing newFraming: AvatarView.Framing, headers: [String: String] = [:],
              isVideo: Bool? = nil) {
        guard newURL != url else {
            // Same clip, framed differently: no need to load it again.
            if newFraming != framing {
                framing = newFraming
                (pending ?? current)?.framing = newFraming
                needsLayout = true
            }
            return
        }
        url = newURL
        framing = newFraming
        self.headers = headers
        self.isVideo = isVideo
        guard let newURL else {
            cancelPending()
            current?.close()
            current = nil
            return
        }
        if let current, current.url == newURL {
            // Back to what is still on screen, before its replacement was ready.
            cancelPending()
            current.framing = newFraming
            needsLayout = true
            return
        }
        load(newURL)
    }

    private func cancelPending() {
        fallback?.cancel()
        pending?.close()
        pending = nil
    }

    /// The old picture stays until the new one has a frame to show.
    private func load(_ url: URL) {
        cancelPending()
        if isVideo ?? ClipCache.isMovie(url) {
            showVideo(url, file: url, headers: headers)
        } else {
            showImage(url)
        }
    }

    /// Swaps the new picture in once it is ready and its proportions are known, so it does not jump.
    private func reveal(_ stage: Stage) {
        guard stage === pending, stage.sizeKnown,
              (stage.layer as? AVPlayerLayer)?.isReadyForDisplay != false else { return }
        let old = current
        current = stage
        pending = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(stage)
        stage.layer.opacity = 1
        old?.close()
        CATransaction.commit()
    }

    /// `file` is where `url` is really played from: a temporary copy, when it cannot be streamed.
    private func showVideo(_ url: URL, file: URL, headers: [String: String]) {
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        // A streamed clip is fetched once and then looped from memory.
        let asset = ClipCache.asset(for: file) ?? (headers.isEmpty
            ? AVURLAsset(url: file)
            : AVURLAsset(url: file, options: ["AVURLAssetHTTPHeaderFieldsKey": headers]))
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        let videoLayer = AVPlayerLayer(player: player)
        videoLayer.opacity = 0
        let stage = Stage(url: url, layer: videoLayer, framing: framing)
        stage.player = player
        stage.looper = looper
        pending = stage
        layer?.addSublayer(videoLayer)
        place(stage)
        if !file.isFileURL {
            // Servers that cannot serve byte ranges cannot be streamed from; play a temporary copy then.
            stage.observers.append(looper.observe(\.status, options: [.new]) { [weak self, weak stage] looper, _ in
                guard looper.status == .failed else { return }
                Task { @MainActor in
                    guard let self, let stage, stage === self.pending else { return }
                    self.playTemporaryCopy(of: url, headers: headers)
                }
            })
        }
        // The picture's own proportions decide what is cut off, so they are needed for framing it.
        if let size = ClipCache.size(for: file) {
            stage.naturalSize = size
            stage.sizeKnown = true
        } else {
            Task { [weak self, weak stage] in
                let size = await ClipCache.naturalSize(of: asset)
                guard let self, let stage else { return }
                stage.naturalSize = size
                stage.sizeKnown = true
                reveal(stage)
            }
        }
        stage.observers.append(videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self, weak stage] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in
                if let self, let stage { self.reveal(stage) }
            }
        })
        player.play()
    }

    private static let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("noomi-clips", isDirectory: true)
    private static var cleaned = false

    /// A short-lived copy in the temporary folder, emptied on every launch and kept small.
    private func playTemporaryCopy(of url: URL, headers: [String: String]) {
        fallback?.cancel()
        fallback = Task { [weak self] in
            let manager = FileManager.default
            if !Self.cleaned {
                Self.cleaned = true
                try? manager.removeItem(at: Self.scratch)
            }
            try? manager.createDirectory(at: Self.scratch, withIntermediateDirectories: true)
            let file = Self.scratch.appendingPathComponent("\(abs(url.absoluteString.hashValue)).mp4")
            if !manager.fileExists(atPath: file.path) {
                var request = URLRequest(url: url)
                request.timeoutInterval = 60
                headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
                guard let (temporary, response) = try? await URLSession.shared.download(for: request),
                      (response as? HTTPURLResponse)?.statusCode == 200 else { return }
                try? manager.moveItem(at: temporary, to: file)
                // Only the most recent few are kept.
                let files = (try? manager.contentsOfDirectory(at: Self.scratch, includingPropertiesForKeys: [.creationDateKey])) ?? []
                let oldest = files.sorted {
                    ((try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
                        < ((try? $1.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast)
                }
                for old in oldest.dropLast(8) where old != file { try? manager.removeItem(at: old) }
            }
            guard !Task.isCancelled, let self else { return }
            pending?.close()
            showVideo(url, file: file, headers: [:])
        }
    }

    /// Where a layer goes so that the focus point decides which part of the *picture* stays in view.
    /// Filling the frame by gravity alone would crop equally from both ends first, and a focus at
    /// the top could never bring back what was cut off there.
    private func framedBounds(for natural: CGSize, _ framing: AvatarView.Framing) -> CGRect {
        let fill = max(bounds.width / natural.width, bounds.height / natural.height) * framing.zoom
        let size = CGSize(width: natural.width * fill, height: natural.height * fill)
        return CGRect(x: (bounds.width - size.width) * framing.focus.x,
                      y: verticalOrigin(for: size.height, framing),
                      width: size.width, height: size.height)
    }

    private func framedBounds(_ framing: AvatarView.Framing) -> CGRect {
        let size = CGSize(width: bounds.width * framing.zoom, height: bounds.height * framing.zoom)
        // Layer coordinates run upwards, so the top of the picture is at the far end.
        return CGRect(x: (bounds.width - size.width) * framing.focus.x,
                      y: verticalOrigin(for: size.height, framing),
                      width: size.width, height: size.height)
    }

    private func verticalOrigin(for height: CGFloat, _ framing: AvatarView.Framing) -> CGFloat {
        let topAligned = bounds.height - height
        let focusY = framing.focus.y
        // A negative focus moves the top edge below the frame's top, even at 1× zoom.
        if focusY < 0 { return topAligned + bounds.height * focusY }
        return topAligned * (1 - focusY)
    }

    private func adjusted(_ frame: CGRect, _ framing: AvatarView.Framing) -> CGRect {
        guard framing.scale != 1 || framing.lift != 0 else { return frame }
        let scale = framing.scale, height = bounds.height * scale
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let y = bounds.midY + (frame.minY - bounds.midY) * scale + framing.lift * height
        // A quarter of the frame always keeps showing the picture, so that it cannot get lost.
        return CGRect(x: bounds.midX + (frame.minX - bounds.midX) * scale,
                      y: min(max(y, bounds.height * 0.25 - size.height), bounds.height * 0.75),
                      width: size.width, height: size.height)
    }

    private func showImage(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return }
        // Downsample so a large photo does not sit in memory at full size.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 600] as CFDictionary
        let count = min(CGImageSourceGetCount(source), 120)
        let frames = (0..<count).compactMap { CGImageSourceCreateThumbnailAtIndex(source, $0, options) }
        guard let first = frames.first else { return }

        let imageLayer = CALayer()
        imageLayer.contentsGravity = .resizeAspectFill
        imageLayer.contents = first
        let stage = Stage(url: url, layer: imageLayer, framing: framing)
        stage.naturalSize = CGSize(width: first.width, height: first.height)
        stage.sizeKnown = true
        pending = stage
        layer?.addSublayer(imageLayer)

        if frames.count > 1 {
            let animation = CAKeyframeAnimation(keyPath: "contents")
            animation.values = frames
            animation.calculationMode = .discrete
            animation.duration = Double(frames.count) * 0.08
            animation.repeatCount = .infinity
            imageLayer.add(animation, forKey: "frames")
        }
        reveal(stage)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for stage in [current, pending] { stage.map(place) }
        CATransaction.commit()
    }

    /// Each picture keeps its own framing, so the old one does not shift while the new one loads.
    private func place(_ stage: Stage) {
        let framing = stage.framing
        let gravity: CALayerContentsGravity
        if !framing.whole, let natural = stage.naturalSize, natural.width > 0, natural.height > 0,
           bounds.width > 0, bounds.height > 0 {
            stage.layer.frame = adjusted(framedBounds(for: natural, framing), framing)
            gravity = .resize
        } else {
            stage.layer.frame = adjusted(framedBounds(framing), framing)
            gravity = framing.whole ? .resizeAspect : .resizeAspectFill
        }
        if let video = stage.layer as? AVPlayerLayer {
            video.videoGravity = switch gravity {
            case .resize: .resize
            case .resizeAspect: .resizeAspect
            default: .resizeAspectFill
            }
        } else {
            stage.layer.contentsGravity = gravity
        }
    }
}
