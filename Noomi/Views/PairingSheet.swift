import CoreImage.CIFilterBuiltins
import SwiftUI

/// The QR code the phone app scans to take over the chat, voice and daily-look settings.
enum Pairing {
    /// What the phone reads, and nothing else: a code that is too full cannot be scanned.
    private struct Payload: Encodable {
        var version = 1
        var prefs: [String: AnyEncodable]
        var llmAPIKey: String
        var ttsAPIKey: String
        var looksAPIKey: String
    }

    struct AnyEncodable: Encodable {
        let value: any Encodable
        func encode(to encoder: any Encoder) throws { try value.encode(to: encoder) }
    }

    /// nil when the settings do not fit into one code. The format is read by the phone's `MacConfig.scanned`.
    static func code(for settings: AppSettings, persona: Bool) -> NSImage? {
        let p = settings.prefs
        var prefs: [String: any Encodable] = [
            "llmKind": p.llmKind.rawValue, "ttsKind": p.ttsKind.rawValue,
            "speechRate": p.speechRate, "voiceBoost": p.voiceBoost,
        ]
        // The chat's key stays here when the phone cannot use this kind of chat anyway.
        let remote = p.llmKind.localAgent == nil
        if remote {
            prefs["llmBaseURL"] = p.llmBaseURL
            prefs["llmProvider"] = p.llmProvider
            prefs["llmModel"] = p.llmModel
            prefs["mediaBaseURL"] = p.mediaBaseURL
        }
        switch p.ttsKind {
        case .openAI:
            prefs["openAITTSURL"] = p.openAITTSURL
            prefs["openAITTSModel"] = p.openAITTSModel
            prefs["openAITTSVoice"] = p.openAITTSVoice
        case .voiceAPI:
            prefs["voiceAPIURL"] = p.voiceAPIURL
            prefs["voiceAPISpeaker"] = p.voiceAPISpeaker
        case .system: break
        }
        if p.usesDailyLooks {
            prefs["dailyLooksEnabled"] = true
            prefs["looksURL"] = p.looksURL
        }
        if persona { prefs["persona"] = p.persona }
        let payload = Payload(prefs: prefs.mapValues { AnyEncodable(value: $0) },
                              llmAPIKey: remote ? settings.llmAPIKey : "",
                              ttsAPIKey: p.ttsKind == .system ? "" : settings.ttsAPIKey,
                              looksAPIKey: p.usesDailyLooks ? settings.looksAPIKey : "")
        guard let plain = try? JSONEncoder().encode(payload),
              let packed = try? (plain as NSData).compressed(using: .zlib) as Data else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(("noomi-pair:1:" + packed.base64EncodedString()).utf8)
        filter.correctionLevel = "L"
        // Past about version 30 the modules get too fine to scan off a screen.
        guard let output = filter.outputImage, output.extent.width <= 141 else { return nil }
        let large = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let image = CIContext().createCGImage(large, from: large.extent) else { return nil }
        return NSImage(cgImage: image, size: large.extent.size)
    }
}

struct PairingSheet: View {
    @Environment(\.dismiss) private var dismiss
    let settings: AppSettings
    @State private var image: NSImage?
    @State private var note = ""
    @State private var left = 60

    var body: some View {
        VStack(spacing: 14) {
            Text("手机扫码同步").font(.headline)
            if let image {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 340, height: 340).padding(16).background(.white, in: .rect(cornerRadius: 12))
                    .accessibilityLabel("配置二维码")
                Text("iPhone 版 Noomi → 设置 → 连接 →「扫描 Mac 上的二维码」")
                Text("二维码里是未加密的密钥，别让旁人拍到。\(left) 秒后自动关闭。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !note.isEmpty {
                Text(note).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center)
            }
            Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(width: 420)
        .task {
            make()
            while left > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                left -= 1
            }
            dismiss()
        }
    }

    private func make() {
        var notes: [String] = []
        image = Pairing.code(for: settings, persona: true)
        if image == nil {
            image = Pairing.code(for: settings, persona: false)
            notes.append(image == nil ? "设置内容太多，放不进二维码，请改用「导出配置」。" : "人设太长，没有放进二维码。")
        }
        if settings.prefs.llmKind.localAgent != nil {
            notes.append("当前对话用的是本机 Claude Code / Codex，手机用不了，需要在手机上另填。")
        }
        note = notes.joined(separator: "\n")
    }
}
