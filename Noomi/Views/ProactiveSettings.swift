import SwiftUI

struct ProactiveSettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                Toggle("闲着时从灵动岛来找我", isOn: $settings.prefs.proactive)
                if settings.prefs.proactive {
                    Slider(value: $settings.prefs.proactiveMinutes, in: 10...180, step: 5) {
                        Text("\(Int(settings.prefs.proactiveMinutes)) 分钟没聊天后")
                    }
                    Picker("安静时段（不打扰）", selection: quiet) {
                        Text("不设置").tag(QuietRange.none)
                        ForEach(QuietRange.presets) { Text($0.title).tag($0) }
                    }
                    Toggle("让模型现想台词（关掉则用内置台词）", isOn: $settings.prefs.proactiveUseLLM)
                }
            } header: {
                Text("主动聊天")
            } footer: {
                Text("只在你坐在电脑前、且没有在和她说话时出现。她来时只在顶部亮起、文字显示在头像上方的气泡里，不会自动朗读；点一下灵动岛才朗读，不点的话停留 2 分钟后自动消失。")
            }

            if settings.prefs.proactive {
                Section("她会说什么") {
                    ForEach(NudgeKind.allCases) { kind in
                        Toggle("\(kind.emoji)  \(kind.title)", isOn: Binding(
                            get: { !settings.prefs.proactiveOff.contains(kind.rawValue) },
                            set: { on in
                                settings.prefs.proactiveOff.removeAll { $0 == kind.rawValue }
                                if !on { settings.prefs.proactiveOff.append(kind.rawValue) }
                            }))
                    }
                }
            }

            Section("聊天时的灵动岛") {
                Toggle("聊天时让灵动岛一起互动", isOn: $settings.prefs.islandLive)
                Text("思考时冒泡泡、说话时跳动声波、回复读完放小烟花；点一下直接打开输入框回复。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Slider(value: $settings.prefs.islandExtraWidth, in: -40...240, step: 2) {
                    Text("宽度 \(Int(settings.prefs.islandExtraWidth)) 点")
                }
                Slider(value: $settings.prefs.islandExtraHeight, in: -8...30, step: 1) {
                    Text("高度 \(Int(settings.prefs.islandExtraHeight)) 点")
                }
                Button("恢复默认尺寸") {
                    settings.prefs.islandExtraWidth = 0
                    settings.prefs.islandExtraHeight = 8
                    model.previewIsland()
                }
            } header: {
                Text("灵动岛尺寸")
            } footer: {
                Text("在原有大小上增减，拖动时会在屏幕顶部实时预览，调到刚好盖住摄像头缺口即可。")
            }

            Section {
                Button("现在就让她来找我") {
                    model.proactive.trigger(NudgeKind.allCases.randomElement()!)
                }
                .disabled(model.proactive.current != nil || model.proactive.writing)
            }
        }
        .formStyle(.grouped)
        .onChange(of: settings.prefs.islandExtraWidth) { model.previewIsland() }
        .onChange(of: settings.prefs.islandExtraHeight) { model.previewIsland() }
    }

    private var quiet: Binding<QuietRange> {
        Binding {
            let prefs = model.settings.prefs
            return QuietRange.presets.first { $0.from == prefs.quietFrom && $0.to == prefs.quietTo } ?? .none
        } set: {
            model.settings.prefs.quietFrom = $0.from
            model.settings.prefs.quietTo = $0.to
        }
    }
}

private struct QuietRange: Hashable, Identifiable {
    let from: Int
    let to: Int
    var id: Int { from * 100 + to }
    var title: String { String(format: "%02d:00 – %02d:00", from, to) }

    static let none = QuietRange(from: 0, to: 0)
    static let presets = [QuietRange(from: 23, to: 8), QuietRange(from: 22, to: 8),
                          QuietRange(from: 0, to: 7), QuietRange(from: 23, to: 9)]
}
