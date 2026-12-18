import AVFoundation
import AppKit
import SwiftUI
import WebKit

/// Shows what she sent in an ordinary window, the way a browser would: pictures can be
/// enlarged with a click, clips and sounds have their usual controls.
@MainActor
final class MediaViewer {
    private let model: AppModel
    private var window: NSWindow?
    private var webView: WKWebView?
    private var generation = 0

    init(model: AppModel) {
        self.model = model
    }

    func show(_ items: [MediaItem], at index: Int) {
        generation += 1
        let mine = generation
        let window = window ?? makeWindow()
        self.window = window
        window.title = title(for: items)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        webView?.loadHTMLString(Self.page("<div class=wait>正在打开…</div>"), baseURL: nil)

        Task {
            var blocks: [String] = []
            for item in items {
                switch await model.resolve(item) {
                case .ready(let url): blocks.append(Self.block(for: item, url: url))
                case .unavailable(let reason): blocks.append(Self.missing(item, reason: reason))
                }
            }
            // Another picture was opened in the meantime.
            guard mine == generation, let webView else { return }
            let file = MediaStore.directory.appendingPathComponent("viewer.html")
            let page = Self.page(blocks.joined(), focus: min(max(index, 0), items.count - 1))
            guard (try? page.write(to: file, atomically: true, encoding: .utf8)) != nil else { return }
            webView.loadFileURL(file, allowingReadAccessTo: MediaStore.directory)
        }
    }

    private func title(for items: [MediaItem]) -> String {
        if items.count > 1 { return "Noomi 发来的 \(items.count) 个文件" }
        switch items.first?.kind {
        case .video: return "Noomi 发来的视频"
        case .audio: return "Noomi 发来的声音"
        default: return "Noomi 发来的图片"
        }
    }

    private func makeWindow() -> NSWindow {
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.setValue(false, forKey: "drawsBackground")
        webView = web
        let controller = NSViewController()
        controller.view = web
        let window = NSWindow(contentViewController: controller)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setContentSize(NSSize(width: 860, height: 640))
        window.minSize = NSSize(width: 360, height: 280)
        window.backgroundColor = NSColor(white: 0.11, alpha: 1)
        window.center()
        // Whatever is playing stops with the window.
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.generation += 1
                self?.webView?.loadHTMLString("", baseURL: nil)
            }
        }
        return window
    }

    // MARK: Page

    private static func block(for item: MediaItem, url: URL) -> String {
        // Pages are read from the media folder, so a file from elsewhere is copied in first.
        var url = url
        if url.isFileURL, !url.path.hasPrefix(MediaStore.directory.path) {
            let copy = MediaStore.directory.appendingPathComponent("v-\(UUID().uuidString.prefix(8))-\(item.name)")
            if (try? FileManager.default.copyItem(at: url, to: copy)) != nil { url = copy }
        }
        let src = escape(url.absoluteString)
        switch item.kind {
        case .image:
            return "<section><img src=\"\(src)\" onclick=\"this.classList.toggle('full')\" alt=\"\"></section>"
        case .video:
            return "<section><video src=\"\(src)\" controls autoplay loop playsinline></video></section>"
        case .audio:
            return "<section><div class=card><div class=icon>🎵</div><div>\(escape(item.name))</div>"
                + "<audio src=\"\(src)\" controls autoplay></audio></div></section>"
        }
    }

    private static func missing(_ item: MediaItem, reason: String) -> String {
        "<section><div class=card><div class=icon>🫥</div><div>\(escape(item.name))</div>"
            + "<p>\(escape(reason))</p></div></section>"
    }

    private static func page(_ body: String, focus: Int = 0) -> String {
        """
        <!doctype html><meta charset="utf-8">
        <style>
        html, body { margin: 0; background: #1c1c1e; color: #d8d8dc; font: 14px -apple-system, sans-serif; }
        section { min-height: 100vh; box-sizing: border-box; padding: 14px; display: flex; }
        img, video { margin: auto; max-width: 100%; max-height: calc(100vh - 28px); object-fit: contain;
                     border-radius: 10px; box-shadow: 0 6px 28px rgba(0,0,0,.45); cursor: zoom-in; }
        video { cursor: default; background: #000; }
        img.full { max-width: none; max-height: none; cursor: zoom-out; }
        .card { margin: auto; max-width: 420px; text-align: center; line-height: 1.6; }
        .card .icon { font-size: 44px; } .card p { color: #9a9aa0; word-break: break-all; }
        .wait { margin: auto; padding-top: 40vh; text-align: center; color: #8e8e93; }
        </style>
        <body>\(body)
        <script>
          var s = document.querySelectorAll('section')[\(focus)];
          if (s) s.scrollIntoView();
        </script>
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: Thumbnails in the conversation

/// A row of small previews under a message; a click opens the viewer.
struct MediaStrip: View {
    let model: AppModel
    let items: [MediaItem]
    var side: CGFloat = 110

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Thumb(model: model, item: item, side: side)
                    .onTapGesture { model.openMedia(items, at: index) }
            }
        }
    }
}

private struct Thumb: View {
    let model: AppModel
    let item: MediaItem
    let side: CGFloat
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.28))
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
            } else if failed {
                VStack(spacing: 3) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 16))
                    Text("打不开").font(.system(size: 10))
                }
                .foregroundStyle(.white.opacity(0.7))
            } else {
                ProgressView().controlSize(.small)
            }
            if item.kind != .image, !failed {
                Image(systemName: item.kind == .video ? "play.circle.fill" : "waveform.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(radius: 3)
            }
        }
        .frame(width: side, height: side * 0.78)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .contentShape(.rect(cornerRadius: 12))
        .help(item.name)
        .task(id: item.id) { await load() }
    }

    private func load() async {
        guard case .ready(let url) = await model.resolve(item) else { failed = true; return }
        switch item.kind {
        case .image:
            if url.isFileURL {
                image = NSImage(contentsOf: url)
            } else if let (data, _) = try? await URLSession.shared.data(from: url) {
                image = NSImage(data: data)
            }
            failed = image == nil
        case .video:
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: side * 3, height: side * 3)
            if let cg = try? await generator.image(at: .init(seconds: 0.5, preferredTimescale: 600)).image {
                image = NSImage(cgImage: cg, size: .zero)
            }
        case .audio:
            break
        }
    }
}
