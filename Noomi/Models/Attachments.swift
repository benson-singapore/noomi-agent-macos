import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Pictures the user puts into a message: pasted, dropped or picked. They are shrunk and kept as
/// JPEG files, so the conversation can show them again and the model can be sent a small copy.
enum Attachments {
    static let limit = 4
    private static let longestSide = 1600

    static let directory: URL = {
        let url = AppPaths.support.appendingPathComponent("attachments", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Downsample during decoding and apply the camera's orientation before writing the JPEG.
    private static func store(_ source: CGImageSource) -> MediaItem? {
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide
        ] as CFDictionary) else { return nil }
        let rep = NSBitmapImageRep(cgImage: flatten(image))
        guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
        let file = directory.appendingPathComponent("\(UUID().uuidString).jpg")
        do { try jpeg.write(to: file) } catch { return nil }
        return MediaItem(kind: .image, source: file.path)
    }

    static func store(data: Data) -> MediaItem? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return store(source)
    }

    /// Only successful imports consume a slot. Never write files the draft cannot use.
    static func store(fileURLs: [URL], remaining: Int) -> [MediaItem] {
        var items: [MediaItem] = []
        for url in fileURLs {
            guard items.count < remaining else { break }
            guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension),
                  type.conforms(to: .image), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let item = store(source) else { continue }
            items.append(item)
        }
        return items
    }

    /// Pictures on the pasteboard: copied image files first, then raw image data.
    /// Text wins when it is there, so pasting words still pastes words.
    static func items(from pasteboard: NSPasteboard, remaining: Int) -> [MediaItem] {
        guard remaining > 0 else { return [] }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let files = store(fileURLs: urls, remaining: remaining)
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

    private static func flatten(_ image: CGImage) -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return image }
        // JPEG has no transparency: a transparent screenshot would go black.
        let rect = CGRect(x: 0, y: 0, width: CGFloat(image.width), height: CGFloat(image.height))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }
}
