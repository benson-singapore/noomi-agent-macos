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
    }

    func makeNSView(context: Context) -> AvatarMediaView { AvatarMediaView() }

    func updateNSView(_ view: AvatarMediaView, context: Context) {
        view.show(url, framing: framing, headers: headers, isVideo: isVideo)
    }
}

final class AvatarMediaView: NSView {
    private var url: URL?
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var readiness: NSKeyValueObservation?
    private var failure: NSKeyValueObservation?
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
        guard let current = url else { return }
        url = nil
        show(current, framing: framing, headers: headers, isVideo: isVideo)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ newURL: URL?, framing newFraming: AvatarView.Framing, headers: [String: String] = [:],
              isVideo: Bool? = nil) {
        guard newURL != url else {
            // Same clip, framed differently: no need to load it again.
            if newFraming != framing {
                framing = newFraming
                needsLayout = true
            }
            return
        }
        url = newURL
        framing = newFraming
        self.headers = headers
        self.isVideo = isVideo
        readiness = nil
        failure = nil
        fallback?.cancel()
        let previous = player
        player = nil
        looper = nil
        let old = layer?.sublayers ?? []

        guard let newURL else {
            previous?.pause()
            old.forEach { $0.removeFromSuperlayer() }
            return
        }
        let discard = {
            previous?.pause()
            old.forEach { $0.removeFromSuperlayer() }
        }
        let video = isVideo ?? (UTType(filenameExtension: newURL.pathExtension)?.conforms(to: .movie) == true)
        if video {
            showVideo(newURL, headers: headers, then: discard)
        } else {
            showImage(newURL)
            discard()
        }
        needsLayout = true
    }

    /// The old picture stays underneath until the new clip has a frame to show.
    private func showVideo(_ url: URL, headers: [String: String], then discard: @escaping () -> Void) {
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        // A streamed clip is fetched once and then looped from memory.
        let asset = headers.isEmpty
            ? AVURLAsset(url: url)
            : AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(asset: asset))
        self.looper = looper
        if !url.isFileURL {
            // Servers that cannot serve byte ranges cannot be streamed from; play a temporary copy then.
            failure = looper.observe(\.status, options: [.new]) { [weak self] looper, _ in
                guard looper.status == .failed else { return }
                Task { @MainActor in self?.playTemporaryCopy(of: url, headers: headers, then: discard) }
            }
        }
        let videoLayer = AVPlayerLayer(player: player)
        videoLayer.videoGravity = .resizeAspectFill
        videoLayer.frame = framedBounds
        layer?.addSublayer(videoLayer)
        // The picture's own proportions decide what is cut off, so they are needed for framing it.
        Task { [weak self, weak videoLayer] in
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let size = try? await track.load(.naturalSize),
                  let transform = try? await track.load(.preferredTransform) else { return }
            let shown = size.applying(transform)
            guard let self, let videoLayer else { return }
            naturalSizes[ObjectIdentifier(videoLayer)] = CGSize(width: abs(shown.width), height: abs(shown.height))
            needsLayout = true
        }
        player.play()
        self.player = player
        readiness = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor in discard() }
        }
    }

    private static let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("noomi-clips", isDirectory: true)
    private static var cleaned = false

    /// A short-lived copy in the temporary folder, emptied on every launch and kept small.
    private func playTemporaryCopy(of url: URL, headers: [String: String], then discard: @escaping () -> Void) {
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
            failure = nil
            showVideo(file, headers: [:], then: discard)
        }
    }

    /// Proportions of what each layer shows, once known.
    private var naturalSizes: [ObjectIdentifier: CGSize] = [:]

    /// Where a layer goes so that the focus point decides which part of the *picture* stays in view.
    /// Filling the frame by gravity alone would crop equally from both ends first, and a focus at
    /// the top could never bring back what was cut off there.
    private func framedBounds(for natural: CGSize) -> CGRect {
        let fill = max(bounds.width / natural.width, bounds.height / natural.height) * framing.zoom
        let size = CGSize(width: natural.width * fill, height: natural.height * fill)
        return CGRect(x: (bounds.width - size.width) * framing.focus.x,
                      y: verticalOrigin(for: size.height),
                      width: size.width, height: size.height)
    }

    private var framedBounds: CGRect {
        let size = CGSize(width: bounds.width * framing.zoom, height: bounds.height * framing.zoom)
        // Layer coordinates run upwards, so the top of the picture is at the far end.
        return CGRect(x: (bounds.width - size.width) * framing.focus.x,
                      y: verticalOrigin(for: size.height),
                      width: size.width, height: size.height)
    }

    private func verticalOrigin(for height: CGFloat) -> CGFloat {
        let topAligned = bounds.height - height
        let focusY = framing.focus.y
        // A negative focus moves the top edge below the frame's top, even at 1× zoom.
        if focusY < 0 { return topAligned + bounds.height * focusY }
        return topAligned * (1 - focusY)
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
        layer?.addSublayer(imageLayer)
        naturalSizes[ObjectIdentifier(imageLayer)] = CGSize(width: first.width, height: first.height)

        if frames.count > 1 {
            let animation = CAKeyframeAnimation(keyPath: "contents")
            animation.values = frames
            animation.calculationMode = .discrete
            animation.duration = Double(frames.count) * 0.08
            animation.repeatCount = .infinity
            imageLayer.add(animation, forKey: "frames")
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let layers = layer?.sublayers ?? []
        naturalSizes = naturalSizes.filter { entry in layers.contains { ObjectIdentifier($0) == entry.key } }
        for sub in layers {
            let natural = naturalSizes[ObjectIdentifier(sub)]
            let exact = !framing.whole && natural.map { $0.width > 0 && $0.height > 0 } == true
                && bounds.width > 0 && bounds.height > 0
            sub.frame = exact ? framedBounds(for: natural!) : framedBounds
            let gravity: CALayerContentsGravity = exact ? .resize : (framing.whole ? .resizeAspect : .resizeAspectFill)
            if let player = sub as? AVPlayerLayer {
                player.videoGravity = exact ? .resize : (framing.whole ? .resizeAspect : .resizeAspectFill)
            } else {
                sub.contentsGravity = gravity
            }
        }
        CATransaction.commit()
    }
}
