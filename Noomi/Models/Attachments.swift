import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Pictures the user puts into a message: pasted, dropped or picked. They are shrunk and kept as
/// JPEG files, so the conversation can show them again and the model can be sent a small copy.
enum Attachments {
    static let limit = 4
    private static let longestSide: CGFloat = 1600

    static let directory: URL = {
        let url = AppPaths.support.appendingPathComponent("attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Stores a picture and describes it as a message attachment.
    static func store(_ image: CGImage) -> MediaItem? {
        let scaled = scale(image)
        let rep = NSBitmapImageRep(cgImage: scaled)
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
        let file = directory.appendingPathComponent("\(UUID().uuidString).jpg")
        do { try jpeg.write(to: file) } catch { return nil }
        return MediaItem(kind: .image, source: file.path)
    }

    static func store(data: Data) -> MediaItem? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return store(image)
    }

    static func store(fileURL: URL) -> MediaItem? {
        guard let type = UTType(filenameExtension: fileURL.pathExtension), type.conforms(to: .image),
              let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return store(image)
    }

    /// Pictures on the pasteboard: copied image files first, then raw image data.
    /// Text wins when it is there, so pasting words still pastes words.
    static func items(from pasteboard: NSPasteboard) -> [MediaItem] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let files = urls.compactMap(store(fileURL:))
        if !files.isEmpty { return files }
        if pasteboard.string(forType: .string)?.isEmpty == false { return [] }
        for type in [NSPasteboard.PasteboardType.png, .tiff, NSPasteboard.PasteboardType("public.jpeg")] {
            if let data = pasteboard.data(forType: type), let item = store(data: data) { return [item] }
        }
        return []
    }

    static func hasImage(_ pasteboard: NSPasteboard) -> Bool {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.contains(where: { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }) { return true }
        if pasteboard.string(forType: .string)?.isEmpty == false { return false }
        return pasteboard.canReadObject(forClasses: [NSImage.self], options: nil)
    }

    /// The picture as a data URL, for the model.
    static func dataURL(_ item: MediaItem) -> String? {
        guard item.kind == .image, !item.isRemote, let data = FileManager.default.contents(atPath: item.source) else { return nil }
        let type = item.source.lowercased().hasSuffix(".png") ? "image/png" : "image/jpeg"
        return "data:\(type);base64,\(data.base64EncodedString())"
    }

    private static func scale(_ image: CGImage) -> CGImage {
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let factor = min(1, longestSide / max(width, height))
        let size = CGSize(width: max(1, (width * factor).rounded()), height: max(1, (height * factor).rounded()))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return image }
        // JPEG has no transparency: a transparent screenshot would go black.
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context.makeImage() ?? image
    }
}
