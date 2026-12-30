import AppKit
import AVFoundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// One extra action or expression of an outfit: a video, a GIF or a picture.
struct OutfitClip: Codable, Identifiable, Equatable {
    var id: String
    var file: String
    var name: String
    /// `LookSlot` raw values it is played for.
    var scenes: [String]

    var slots: [LookSlot] { scenes.compactMap(LookSlot.init(rawValue:)) }
}

/// One "outfit": a standby picture or clip, an optional speaking one, and any number of actions.
struct Outfit: Codable, Identifiable, Equatable {
    static let builtInID = "builtin"
    static let builtIns = [
        bundled(builtInID, "西服", "default_avatar", actions: [
            ("挥手打招呼", [.idle, .show]), ("双手比心", [.idle, .flirt]),
            ("脸颊比心", [.flirt]), ("双手合十", [.flirt]),
            ("开心比耶", [.idle, .celebrate]), ("飞吻", [.flirt]),
        ]),
        bundled("builtin-yellow-sweater", "奶黄色毛衣", "yellow_sweater_avatar", actions: [
            ("双手捧脸", [.idle, .celebrate]), ("脸颊比心", [.flirt]),
            ("双手比心", [.idle, .flirt]), ("飞吻", [.flirt]),
            ("开心挥手", [.idle, .show, .celebrate]), ("双手合十", [.flirt]),
        ]),
        bundled("builtin-green-sweater", "绿色针织衫", "green_sweater_avatar", actions: [
            ("双手比心", [.idle, .flirt]), ("托腮眨眼", [.idle, .flirt]),
            ("勾手招呼", [.show]), ("飞吻", [.flirt]),
            ("捂嘴偷笑", [.idle, .celebrate, .flirt]), ("张开双臂", [.show, .flirt]),
        ]),
    ]
    /// Stands for the gateway's daily look, which is not in the local library.
    static let dailyID = "daily"
    /// The same for a preset look.
    static let presetID = "preset"
    var id: String
    var name: String
    var idleFile: String?
    var speakingFile: String?
    /// A still taken from the standby media, or one picked by hand.
    var coverFile: String?
    var customCover: Bool?
    var clips: [OutfitClip]?
    /// Chosen by the user for all of the outfit's media. Unset, they are shown as they are.
    var zoom: Double?
    /// Which part of the picture stays in view, from the top (0) to the bottom (1).
    var focusY: Double?

    static let defaultZoom = 1.0
    static let defaultFocusY = 0.5

    var isAdjusted: Bool { zoom != nil || focusY != nil }

    var framing: AvatarView.Framing {
        .init(zoom: CGFloat(zoom ?? Self.defaultZoom), focus: CGPoint(x: 0.5, y: focusY ?? Self.defaultFocusY))
    }

    var isBuiltIn: Bool { Self.builtIns.contains { $0.id == id } }
    var actions: [OutfitClip] { clips ?? [] }

    private static func bundled(_ id: String, _ name: String, _ resource: String,
                                actions: [(name: String, slots: [LookSlot])]) -> Outfit {
        let clips = actions.enumerated().map { index, action in
            let file = index == 0 ? "\(resource).mp4" : "\(resource)-\(index + 1).mp4"
            return OutfitClip(id: file, file: file, name: action.name, scenes: action.slots.map(\.rawValue))
        }
        return Outfit(id: id, name: name, idleFile: clips.first?.file, coverFile: "\(resource).jpg", clips: clips)
    }
}

enum AvatarMediaError: LocalizedError {
    case unsupported(String)
    case unplayable(String)

    var errorDescription: String? {
        switch self {
        case .unsupported(let name): "“\(name)”不是视频或图片"
        case .unplayable(let name): "“\(name)”这种视频格式无法播放，请换成 mp4 / mov"
        }
    }
}

@Observable
final class AvatarLibrary {
    private(set) var outfits: [Outfit]
    /// Which of an outfit's clips comes next in each situation.
    private var rotation: [LookSlot: Int] = Dictionary(uniqueKeysWithValues: LookSlot.allCases.map { ($0, Int.random(in: 0..<100)) })

    private let folder = AppPaths.support.appendingPathComponent("avatars", isDirectory: true)
    private var indexURL: URL { folder.appendingPathComponent("outfits.json") }
    /// What was changed on the bundled outfits, which are not stored with the others.
    private var tweaksURL: URL { folder.appendingPathComponent("builtin-tweaks.json") }

    private struct Tweak: Codable {
        var zoom: Double?
        var focusY: Double?
        /// Clip id to its situations, for the clips that were changed.
        var scenes: [String: [String]]?
    }

    /// What the pickers and drops accept.
    static let acceptedTypes: [UTType] = [.movie, .mpeg4Movie, .quickTimeMovie, .image, .gif]

    init() {
        outfits = Outfit.builtIns
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([Outfit].self, from: data) {
            outfits += saved.filter { !$0.isBuiltIn }
        }
        if let data = try? Data(contentsOf: tweaksURL),
           let tweaks = try? JSONDecoder().decode([String: Tweak].self, from: data) {
            for index in outfits.indices where outfits[index].isBuiltIn {
                guard let tweak = tweaks[outfits[index].id] else { continue }
                outfits[index].zoom = tweak.zoom
                outfits[index].focusY = tweak.focusY
                for (clip, scenes) in tweak.scenes ?? [:] {
                    if let position = outfits[index].actions.firstIndex(where: { $0.id == clip }) {
                        outfits[index].clips?[position].scenes = scenes
                    }
                }
            }
        }
    }

    func outfit(_ id: String) -> Outfit {
        outfits.first { $0.id == id } ?? Outfit.builtIns[0]
    }

    func fileURL(_ name: String) -> URL { folder.appendingPathComponent(name) }

    func coverURL(_ outfit: Outfit) -> URL? {
        outfit.coverFile.flatMap { mediaFileURL($0, for: outfit) }
    }

    func mediaFileURL(_ file: String, for outfit: Outfit) -> URL? {
        if outfit.isBuiltIn { return Bundle.main.url(forResource: file, withExtension: nil) }
        return fileURL(file)
    }

    /// The standby picture or clip.
    func mediaURL(_ outfit: Outfit, speaking: Bool) -> URL? {
        let file = (speaking ? outfit.speakingFile : nil) ?? outfit.idleFile
        return file.flatMap { mediaFileURL($0, for: outfit) }
    }

    /// What to show for a situation: the speaking media while talking, else a clip made for it,
    /// else for the nearest one, else the standby media.
    func media(for outfit: Outfit, slot: LookSlot, speaking: Bool) -> URL? {
        if outfit.actions.isEmpty { return mediaURL(outfit, speaking: speaking) }
        if speaking, let file = outfit.speakingFile { return mediaFileURL(file, for: outfit) }
        var pool = outfit.actions.compactMap { clip in
            mediaFileURL(clip.file, for: outfit).map { (url: $0, slots: clip.slots) }
        }
        if let idle = mediaURL(outfit, speaking: false), !pool.contains(where: { $0.url == idle }) {
            pool.append((idle, [.idle]))
        }
        for candidate in [slot] + slot.fallbacks {
            let fits = pool.filter { $0.slots.contains(candidate) }
            let rotationSlot = outfit.isBuiltIn ? slot : candidate
            if !fits.isEmpty { return fits[(rotation[rotationSlot] ?? 0) % fits.count].url }
        }
        return pool.first?.url ?? coverURL(outfit)
    }

    /// The outfit's standby, speaking and action media, each file once.
    func previewClips(of outfit: Outfit) -> [PreviewClip] {
        var files = outfit.actions.map { (file: $0.file, title: $0.name) }
        func add(_ file: String?, _ title: String, at index: Int) {
            if let file, !files.contains(where: { $0.file == file }) { files.insert((file, title), at: index) }
        }
        add(outfit.speakingFile, "说话", at: 0)
        add(outfit.idleFile, "待机", at: 0)
        return files.compactMap { entry in
            mediaFileURL(entry.file, for: outfit).map {
                PreviewClip(id: entry.file, title: entry.title, url: $0, framing: outfit.framing)
            }
        }
    }

    /// Everything an outfit may play, for opening it ahead of time.
    func mediaURLs(of outfit: Outfit) -> [URL] {
        ([outfit.idleFile, outfit.speakingFile].compactMap { $0 } + outfit.actions.map(\.file))
            .compactMap { mediaFileURL($0, for: outfit) }
    }

    /// A situation is over: next time it comes up, show another clip.
    func advance(_ slot: LookSlot) {
        rotation[slot, default: 0] += 1
    }

    // MARK: Choosing files

    static func pickMedia(multiple: Bool = false, message: String = "选择一段短视频、GIF 或一张图片") -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = acceptedTypes
        panel.allowsMultipleSelection = multiple
        panel.message = message
        NSApp.activate()
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func pickPicture(message: String = "选择一张图片作为封面") -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = message
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Videos must be playable and everything else must be an image.
    private func validate(_ url: URL) async throws {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .movie) == true {
            let playable = (try? await AVURLAsset(url: url).load(.isPlayable)) ?? false
            if !playable { throw AvatarMediaError.unplayable(url.lastPathComponent) }
        } else if type?.conforms(to: .image) != true || CGImageSourceCreateWithURL(url as CFURL, nil) == nil {
            throw AvatarMediaError.unsupported(url.lastPathComponent)
        }
    }

    // MARK: Outfits

    func addOutfit(from url: URL) async throws -> Outfit {
        try await validate(url)
        let outfit = Outfit(id: UUID().uuidString,
                            name: url.deletingPathExtension().lastPathComponent,
                            idleFile: try copy(url))
        outfits.append(outfit)
        save()
        await makeCover(for: outfit.id)
        return outfit
    }

    /// The standby media changes; the cover follows unless it was picked by hand.
    func replaceIdle(_ url: URL, for id: String) async throws {
        try await validate(url)
        guard let index = outfits.firstIndex(where: { $0.id == id }), !outfits[index].isBuiltIn else { return }
        let file = try copy(url)
        remove(outfits[index].idleFile)
        outfits[index].idleFile = file
        if outfits[index].customCover != true {
            remove(outfits[index].coverFile)
            outfits[index].coverFile = nil
        }
        save()
        await makeCover(for: id)
    }

    func setSpeakingMedia(_ url: URL?, for id: String) async throws {
        guard let index = outfits.firstIndex(where: { $0.id == id }), !outfits[index].isBuiltIn else { return }
        if let url { try await validate(url) }
        let file = try url.map(copy)
        remove(outfits[index].speakingFile)
        outfits[index].speakingFile = file
        save()
    }

    func setCover(_ url: URL, for id: String) async throws {
        guard let index = outfits.firstIndex(where: { $0.id == id }), !outfits[index].isBuiltIn else { return }
        guard let image = await Self.firstFrame(of: url), let file = write(image) else {
            throw AvatarMediaError.unsupported(url.lastPathComponent)
        }
        remove(outfits[index].coverFile)
        outfits[index].coverFile = file
        outfits[index].customCover = true
        save()
    }

    /// Takes a still from the standby media when the outfit has no cover yet.
    func makeCover(for id: String) async {
        guard let outfit = outfits.first(where: { $0.id == id }), !outfit.isBuiltIn, outfit.coverFile == nil,
              let idle = outfit.idleFile,
              let image = await Self.firstFrame(of: fileURL(idle)), let file = write(image),
              let index = outfits.firstIndex(where: { $0.id == id })
        else { return }
        outfits[index].coverFile = file
        save()
    }

    /// Adds actions, skipping (and reporting) the ones that cannot be shown.
    @discardableResult
    func addClips(_ urls: [URL], to id: String) async -> [String] {
        var problems: [String] = []
        for url in urls {
            do {
                try await validate(url)
                guard let index = outfits.firstIndex(where: { $0.id == id }), !outfits[index].isBuiltIn else { return problems }
                let name = url.deletingPathExtension().lastPathComponent
                let clip = OutfitClip(id: UUID().uuidString, file: try copy(url), name: name,
                                      scenes: LookSlot.guess(name).map(\.rawValue))
                outfits[index].clips = outfits[index].actions + [clip]
                save()
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        return problems
    }

    func setScenes(_ slots: [LookSlot], of clip: String, in id: String) {
        guard let index = outfits.firstIndex(where: { $0.id == id }),
              let position = outfits[index].actions.firstIndex(where: { $0.id == clip }) else { return }
        outfits[index].clips?[position].scenes = slots.map(\.rawValue)
        save()
    }

    /// Sets how large the outfit's media are and which part is in view. `nil` for both undoes it.
    /// Dragging a slider passes `persist: false`; the value is written when it is let go.
    func setFraming(_ id: String, zoom: Double?, focusY: Double?, persist: Bool = true) {
        guard let index = outfits.firstIndex(where: { $0.id == id }) else { return }
        outfits[index].zoom = zoom
        outfits[index].focusY = focusY
        if persist { save() }
    }

    func persist() { save() }

    func rename(clip: String, in id: String, to name: String) {
        guard let index = outfits.firstIndex(where: { $0.id == id }),
              let position = outfits[index].actions.firstIndex(where: { $0.id == clip }) else { return }
        outfits[index].clips?[position].name = name
        save()
    }

    func removeClip(_ clip: String, from id: String) {
        guard let index = outfits.firstIndex(where: { $0.id == id }),
              let found = outfits[index].actions.first(where: { $0.id == clip }) else { return }
        remove(found.file)
        outfits[index].clips?.removeAll { $0.id == clip }
        save()
    }

    func rename(_ id: String, to name: String) {
        guard let index = outfits.firstIndex(where: { $0.id == id }) else { return }
        outfits[index].name = name
        save()
    }

    func delete(_ id: String) {
        guard let outfit = outfits.first(where: { $0.id == id }), !outfit.isBuiltIn else { return }
        remove(outfit.idleFile)
        remove(outfit.speakingFile)
        remove(outfit.coverFile)
        outfit.actions.forEach { remove($0.file) }
        outfits.removeAll { $0.id == id }
        save()
    }

    // MARK: Files

    private func copy(_ url: URL) throws -> String {
        let name = UUID().uuidString + "." + url.pathExtension.lowercased()
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
        return name
    }

    private func remove(_ file: String?) {
        if let file { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
    }

    private func write(_ image: CGImage) -> String? {
        let name = "cover-" + UUID().uuidString + ".png"
        guard let destination = CGImageDestinationCreateWithURL(fileURL(name) as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? name : nil
    }

    /// The first picture of a video, GIF or image, at a size fit for a card.
    private static func firstFrame(of url: URL) async -> CGImage? {
        if UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 720, height: 720)
            return try? await generator.image(at: CMTime(seconds: 0.2, preferredTimescale: 600)).image
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 720,
        ] as CFDictionary)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(outfits.filter { !$0.isBuiltIn }) {
            try? data.write(to: indexURL, options: .atomic)
        }
        var tweaks: [String: Tweak] = [:]
        for outfit in outfits where outfit.isBuiltIn {
            let original = Outfit.builtIns.first { $0.id == outfit.id }?.actions ?? []
            let changed = outfit.actions.filter { clip in original.first { $0.id == clip.id }?.scenes != clip.scenes }
            guard outfit.isAdjusted || !changed.isEmpty else { continue }
            tweaks[outfit.id] = Tweak(zoom: outfit.zoom, focusY: outfit.focusY,
                                      scenes: changed.isEmpty ? nil : Dictionary(uniqueKeysWithValues: changed.map { ($0.id, $0.scenes) }))
        }
        if let data = try? JSONEncoder().encode(tweaks) { try? data.write(to: tweaksURL, options: .atomic) }
    }
}
