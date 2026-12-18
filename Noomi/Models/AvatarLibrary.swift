import AppKit
import Observation
import UniformTypeIdentifiers

/// One "outfit": a look made of an idle clip/image and an optional speaking one.
struct Outfit: Codable, Identifiable, Equatable {
    static let builtInID = "builtin"
    /// Stands for the gateway's daily look, which is not in the local library.
    static let dailyID = "daily"
    var id: String
    var name: String
    var idleFile: String?
    var speakingFile: String?

    var isBuiltIn: Bool { id == Self.builtInID }
}

@Observable
final class AvatarLibrary {
    private(set) var outfits: [Outfit]

    private let folder = AppPaths.support.appendingPathComponent("avatars", isDirectory: true)
    private var indexURL: URL { folder.appendingPathComponent("outfits.json") }
    private static let builtIn = Outfit(id: Outfit.builtInID, name: "默认形象")

    init() {
        outfits = [Self.builtIn]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let saved = try? JSONDecoder().decode([Outfit].self, from: data) {
            outfits += saved.filter { !$0.isBuiltIn }
        }
    }

    func outfit(_ id: String) -> Outfit {
        outfits.first { $0.id == id } ?? Self.builtIn
    }

    func mediaURL(_ outfit: Outfit, speaking: Bool) -> URL? {
        if outfit.isBuiltIn {
            return Bundle.main.url(forResource: "default_avatar", withExtension: "mp4")
        }
        let file = (speaking ? outfit.speakingFile : nil) ?? outfit.idleFile
        return file.map { folder.appendingPathComponent($0) }
    }

    static func pickMedia() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .image]
        panel.message = "选择一段短视频或一张图片"
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

    func addOutfit(from url: URL) throws -> Outfit {
        let file = try copy(url)
        let outfit = Outfit(id: UUID().uuidString,
                            name: url.deletingPathExtension().lastPathComponent,
                            idleFile: file)
        outfits.append(outfit)
        save()
        return outfit
    }

    func setSpeakingMedia(_ url: URL?, for id: String) throws {
        guard let index = outfits.firstIndex(where: { $0.id == id }), !outfits[index].isBuiltIn else { return }
        let file = try url.map(copy)
        remove(outfits[index].speakingFile)
        outfits[index].speakingFile = file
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
        outfits.removeAll { $0.id == id }
        save()
    }

    private func copy(_ url: URL) throws -> String {
        let name = UUID().uuidString + "." + url.pathExtension.lowercased()
        try FileManager.default.copyItem(at: url, to: folder.appendingPathComponent(name))
        return name
    }

    private func remove(_ file: String?) {
        if let file { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(outfits.filter { !$0.isBuiltIn }) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}
