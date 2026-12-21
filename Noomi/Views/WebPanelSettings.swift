import SwiftUI

struct WebPanelSettings: View {
    let model: AppModel
    @State private var cookieStatus = ""
    @State private var importing = false

    private var hosts: [String] { model.settings.webPanels.compactMap { $0.resolvedURL?.host() } }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section {
                builtinRow("/music、/music 知我", command: "music")
                builtinRow("/youtube、/yt 关键词", command: "youtube")
                builtinRow("/search 关键词", command: "search")
                LabeledContent("/open 网址", value: "打开任意网页")
            } header: {
                Text("内置命令")
            } footer: {
                Text("三个命令的网址都可以换成自己的，留空就用默认。想让命令支持搜索：在那个网站上搜一次 noomi，把结果页的地址整个粘进来。/music 的自动播放只适配 YouTube Music，换成别的网站后只会打开页面。")
            }

            Section {
                Toggle("画中画", isOn: $settings.prefs.miniPlayer)
            } footer: {
                Text("收起正在播放视频的页面时，在 Noomi 旁边用小窗继续播放。点小窗放大，拖动移动，拖角缩放。")
            }

            Section {
                Toggle("后台页面快捷键", isOn: $settings.prefs.panelHotKey)
                if settings.prefs.panelHotKey {
                    LabeledContent("收起 / 展开") {
                        ShortcutRecorder(code: $settings.prefs.foldKeyCode, modifiers: $settings.prefs.foldKeyModifiers,
                                         label: $settings.prefs.foldKeyLabel)
                    }
                    LabeledContent("切换到左边") {
                        ShortcutRecorder(code: $settings.prefs.leftPanelKeyCode, modifiers: $settings.prefs.leftPanelKeyModifiers,
                                         label: $settings.prefs.leftPanelKeyLabel)
                    }
                    LabeledContent("切换到右边") {
                        ShortcutRecorder(code: $settings.prefs.rightPanelKeyCode, modifiers: $settings.prefs.rightPanelKeyModifiers,
                                         label: $settings.prefs.rightPanelKeyLabel)
                    }
                    if model.panelKeyConflict {
                        Text("其中一个组合已被别的程序占用，请换一个。").font(.footnote).foregroundStyle(.red)
                    }
                }
            } footer: {
                Text("只在有后台页面时生效。")
            }

            Section {
                if settings.webPanels.isEmpty {
                    Text("还没有自己的页面。添加后，输入命令或右键 Noomi 就能打开。")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("我的页面")
            } footer: {
                Text("想让命令支持搜索：在那个网站上搜一次 noomi，把结果页的地址整个粘进来。拖窗口边缘调大小，拖顶部横条移动。点到别处或切换应用时自动收到后台。")
            }

            ForEach($settings.webPanels) { $entry in
                Section {
                    TextField("命令", text: Binding(get: { entry.command ?? "" }, set: { entry.command = $0 }),
                              prompt: Text("比如 bili"))
                        .autocorrectionDisabled()
                    TextField("网址", text: $entry.url, prompt: Text("https://…"))
                        .autocorrectionDisabled()
                    if !entry.commandName.isEmpty {
                        if isTaken(entry) {
                            Text("/\(entry.commandName) 已经被占用，请换一个。").font(.footnote).foregroundStyle(.red)
                        } else {
                            Text(entry.searchTemplate == nil ? "/\(entry.commandName) 打开页面"
                                 : "/\(entry.commandName) 打开，/\(entry.commandName) 关键词 搜索")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    if model.webHotKeyConflicts.contains(entry.id) {
                        Text("这个页面的快捷键已被别的程序占用，请换一个。").font(.footnote).foregroundStyle(.red)
                    }
                    DisclosureGroup("高级") {
                        TextField("名称", text: $entry.name)
                        TextField("别名（空格分开）", text: Binding(get: { entry.aliases ?? "" }, set: { entry.aliases = $0 }))
                        TextField("图标", text: Binding(get: { entry.icon ?? "" }, set: { entry.icon = $0 }),
                                  prompt: Text("🌐"))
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
                        Toggle("透明玻璃背景（让页面透出毛玻璃）", isOn: Binding(get: { entry.useGlass },
                                                                        set: { entry.glassBackground = $0 }))
                        Slider(value: $entry.width, in: 280...1280, step: 5) { Text("宽度 \(Int(entry.width))") }
                        Slider(value: $entry.height, in: 360...1200, step: 5) { Text("高度 \(Int(entry.height))") }
                    }
                    HStack {
                        Button("打开看看") { model.openWebPanel?(entry.id) }
                            .disabled(entry.resolvedURL == nil)
                        Spacer()
                        Button("删除", role: .destructive) {
                            settings.webPanels.removeAll { $0.id == entry.id }
                        }
                    }
                } header: {
                    Text(entry.title)
                }
            }

            Section {
                Button("添加页面", systemImage: "plus") {
                    settings.webPanels.append(WebPanelEntry(width: 405, height: 720))
                }
            }

            Section {
                HStack {
                    Button("从 Chrome 导入") { importFromChrome() }.disabled(importing)
                    Button("清除登录状态", role: .destructive) {
                        Task {
                            await ChromeCookies.clear(hosts: hosts)
                            cookieStatus = "已清除。"
                        }
                    }
                }
                if !cookieStatus.isEmpty { Text(cookieStatus).font(.footnote).foregroundStyle(.secondary) }
            } header: {
                Text("登录状态")
            } footer: {
                Text("把 Chrome 里的登录状态复制过来，只读取 YouTube、Google 和上面这些页面的 Cookie。读的是最近使用的 Chrome 用户；系统询问能否读取钥匙串里的 Chrome Safe Storage 时，请点“始终允许”。")
            }
        }
        .formStyle(.grouped)
    }

    /// A built-in command and the address it opens, which shows the default until one is typed.
    @ViewBuilder
    private func builtinRow(_ title: String, command: String) -> some View {
        let binding = Binding<String>(
            get: { model.settings.prefs.builtinURLs[command] ?? "" },
            set: { text in
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    model.settings.prefs.builtinURLs[command] = nil
                } else {
                    model.settings.prefs.builtinURLs[command] = text
                }
            })
        LabeledContent(title) {
            HStack {
                TextField("", text: binding, prompt: Text(BuiltinSites.defaultURL(command)))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                if !binding.wrappedValue.isEmpty {
                    Button("恢复默认") { binding.wrappedValue = "" }
                        .buttonStyle(.borderless)
                }
            }
        }
        let custom = binding.wrappedValue
        if !custom.isEmpty, WebPanelEntry(url: custom, command: command).resolvedURL == nil {
            Text("/\(command) 的网址无效，需要以 http:// 或 https:// 开头。").font(.footnote).foregroundStyle(.red)
        }
    }

    private func isTaken(_ entry: WebPanelEntry) -> Bool {
        !SlashCommands.ordered(for: model.pomodoro, sites: model.settings.webPanels)
            .contains { $0.id == SlashCommands.sitePrefix + entry.id.uuidString }
    }

    /// Says why the system said no and how to get past it. Returns the file if one was picked.
    private func askForAccess(to file: URL) -> URL? {
        let alert = NSAlert()
        alert.messageText = "需要你授权才能读取 Chrome 的登录状态"
        alert.informativeText = """
        macOS 不允许 Noomi 自己读取其他应用的数据。两种办法任选一种：

        1. 选择文件（推荐）：在弹出的窗口里点 Cookies，再点“打开”。只开放这一个文件。

        2. 完全磁盘访问权限：在系统设置里添加并打开 Noomi，然后重启 Noomi 再导入。这会让 Noomi 能读取整个磁盘。
        """
        alert.addButton(withTitle: "选择 Cookies 文件")
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let panel = NSOpenPanel()
            panel.message = "点选 Cookies 文件（没有后缀的那个），再点“打开”"
            panel.directoryURL = file.deletingLastPathComponent()
            panel.allowsMultipleSelection = false
            if panel.runModal() == .OK { return panel.url }
            cookieStatus = "已取消，没有导入。"
        case .alertSecondButtonReturn:
            if let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                NSWorkspace.shared.open(settings)
            }
            cookieStatus = "在“完全磁盘访问权限”里打开 Noomi，重启 Noomi 后再点导入。"
        default:
            cookieStatus = "没有授权，没有导入。"
        }
        return nil
    }

    private func importFromChrome(_ picked: URL? = nil) {
        importing = true
        cookieStatus = "正在导入…"
        Task {
            do {
                let count = try await ChromeCookies.importCookies(from: picked, hosts: hosts)
                cookieStatus = count > 0 ? "导入了 \(count) 条，重新打开页面即可生效。" : "没有找到相关网站的 Cookie，请先在 Chrome 里登录。"
            } catch ChromeCookies.Failure.blocked(let file) {
                if let chosen = askForAccess(to: file) {
                    importFromChrome(chosen)
                    return
                }
            } catch {
                cookieStatus = error.localizedDescription
            }
            importing = false
        }
    }
}
