import AppKit
import SwiftUI

/// Version information: this app's version and build, and the macOS it is running on.
struct AboutSettings: View {
    let updates: ReleaseUpdates
    let checkForUpdates: () -> Void
    private let info = Bundle.main.infoDictionary ?? [:]
    private let credits = SoundLibrary.all.filter(\.needsCredit)
    private var version: String { ReleaseUpdates.currentVersion ?? "—" }
    private var build: String { info["CFBundleVersion"] as? String ?? "—" }
    private var minimumSystem: String { info["LSMinimumSystemVersion"] as? String ?? "—" }

    private var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    private var architecture: String {
        #if arch(arm64)
        "Apple Silicon (arm64)"
        #else
        "Intel (x86_64)"
        #endif
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Noomi").font(.title2.weight(.semibold))
                        Text("版本 \(version)（\(build)）").foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 5) {
                        HStack(spacing: 8) {
                            Button("检查版本", action: checkForUpdates)
                                .disabled(updates.status == .checking)
                            Button("下载应用") {
                                NSWorkspace.shared.open(updates.availableRelease?.page ?? ReleaseUpdates.releasesPage)
                            }
                        }
                        updateStatus
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("版本信息") {
                LabeledContent("应用版本", value: version)
                LabeledContent("构建号", value: build)
                LabeledContent("当前系统", value: systemVersion)
                LabeledContent("最低系统要求", value: "macOS \(minimumSystem)")
                LabeledContent("处理器架构", value: architecture)
            }

            Section {
                HStack(spacing: 16) {
                    Link("官方网站", destination: URL(string: "https://noomi.benson.in.net/")!)
                    Link("GitHub 源码", destination: ReleaseUpdates.repository)
                    Link("反馈问题", destination: ReleaseUpdates.repository.appendingPathComponent("issues"))
                    Spacer()
                    Button("复制版本信息") {
                        let text = "Noomi \(version) (\(build)) · \(systemVersion) · \(architecture)"
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                }
            } footer: {
                Text("反馈问题时，附上这行版本信息会更容易定位。")
            }

            if !credits.isEmpty {
                Section {
                    DisclosureGroup("音效署名（\(credits.count) 条）") {
                        ForEach(credits) { sound in
                            LabeledContent(sound.author) {
                                if let source = URL(string: sound.source) {
                                    Link("原素材 · \(sound.license)", destination: source)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("以上音效按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 授权使用，已转码为 AAC。")
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var updateStatus: some View {
        switch updates.status {
        case .idle:
            EmptyView()
        case .checking:
            Text("正在检查版本…")
        case .complete:
            if let release = updates.availableRelease {
                Text("发现新版本 \(release.tag)")
            } else {
                Text("当前已是最新版本")
            }
        case .failed:
            Text("检查失败，请稍后重试")
        }
    }
}
