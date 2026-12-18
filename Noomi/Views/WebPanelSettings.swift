import SwiftUI

struct WebPanelSettings: View {
    let model: AppModel

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                if settings.webPanels.isEmpty {
                    Text("还没有页面。添加后，右键 Noomi 就能看到对应的按钮，也可以给它设一个快捷键。")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("网页面板")
            } footer: {
                Text("在紧挨着头像的手机大小的窗口里打开网页，比如她的朋友圈。拖窗口外侧边缘或顶边可以调整大小，会自动记住；点窗口外面会自动收起，点图钉可以固定。")
            }

            ForEach($settings.webPanels) { $entry in
                Section {
                    TextField("名称", text: $entry.name)
                    TextField("地址", text: $entry.url, prompt: Text("https://…"))
                        .autocorrectionDisabled()
                    LabeledContent("快捷键") {
                        HStack {
                            ShortcutRecorder(code: $entry.hotKeyCode, modifiers: $entry.hotKeyModifiers,
                                             label: $entry.hotKeyLabel, placeholder: "未设置")
                            if entry.hasHotKey {
                                Button("清除") {
                                    entry.hotKeyLabel = ""
                                    entry.hotKeyCode = 0
                                    entry.hotKeyModifiers = 0
                                }
                            }
                        }
                    }
                    if model.webHotKeyConflicts.contains(entry.id) {
                        Text("这个组合已被别的程序占用，请换一个。").font(.footnote).foregroundStyle(.red)
                    }
                    Toggle("透明玻璃背景（让页面透出毛玻璃）", isOn: Binding(get: { entry.useGlass },
                                                                    set: { entry.glassBackground = $0 }))
                    Slider(value: $entry.width, in: 280...900, step: 10) { Text("宽度 \(Int(entry.width))") }
                    Slider(value: $entry.height, in: 360...1200, step: 10) { Text("高度 \(Int(entry.height))") }
                    HStack {
                        Button("打开看看") { model.openWebPanel?(entry.id) }
                            .disabled(entry.resolvedURL == nil)
                        Button("恢复手机尺寸") {
                            entry.width = 390
                            entry.height = 760
                        }
                        Spacer()
                        Button("删除", role: .destructive) {
                            settings.webPanels.removeAll { $0.id == entry.id }
                        }
                    }
                } header: {
                    Text(entry.name.isEmpty ? "未命名" : entry.name)
                }
            }

            Section {
                Button("添加页面", systemImage: "plus") {
                    settings.webPanels.append(WebPanelEntry())
                }
            }
        }
        .formStyle(.grouped)
    }
}
