import AppKit
import SwiftUI

/// Version information: this app's version and build, and the macOS it is running on.
struct AboutSettings: View {
    private let info = Bundle.main.infoDictionary ?? [:]
    private var version: String { info["CFBundleShortVersionString"] as? String ?? "—" }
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
                Button("复制版本信息") {
                    let text = "Noomi \(version) (\(build)) · \(systemVersion) · \(architecture)"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            } footer: {
                Text("反馈问题时，附上这行版本信息会更容易定位。")
            }
        }
        .formStyle(.grouped)
    }
}
