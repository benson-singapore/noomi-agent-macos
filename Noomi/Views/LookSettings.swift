import ServiceManagement
import SwiftUI

struct LookSettings: View {
    let model: AppModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError = ""
    @State private var backupPassword = ""
    @State private var pairing = false
    @State private var backupChats = false
    @State private var backupStatus = ""
    @State private var backupFailed = false

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("外观") {
                TextField("名字", text: $settings.prefs.name)
                Picker("形态", selection: $settings.prefs.style) {
                    ForEach(WidgetStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Slider(value: Binding(get: { settings.prefs.scale }, set: { settings.setScale($0) }),
                       in: 0.6...2.4) {
                    Text("大小 \(Int((settings.prefs.scale * 100).rounded()))%")
                }
                Slider(value: $settings.prefs.glassTint, in: 0...0.95) { Text("底色浓度") }
                Toggle("头顶表情", isOn: $settings.prefs.showMoodBadge)
                Toggle("始终置顶", isOn: $settings.prefs.alwaysOnTop)
            }
            Section("行为") {
                Toggle("闲着时按时间段做小动作", isOn: $settings.prefs.idleActions)
                if settings.prefs.idleActions {
                    Slider(value: $settings.prefs.actionInterval, in: 15...300, step: 15) {
                        Text("大约每 \(Int(settings.prefs.actionInterval)) 秒一次")
                    }
                }
                Slider(value: $settings.prefs.bubbleSeconds, in: 5...60, step: 1) {
                    Text("气泡停留 \(Int(settings.prefs.bubbleSeconds)) 秒")
                }
                Toggle("全局快捷键呼出输入框", isOn: $settings.prefs.globalHotKey)
                if settings.prefs.globalHotKey {
                    LabeledContent("快捷键") {
                        HStack {
                            ShortcutRecorder(code: $settings.prefs.hotKeyCode, modifiers: $settings.prefs.hotKeyModifiers,
                                             label: $settings.prefs.hotKeyLabel)
                            Button("恢复默认") {
                                settings.prefs.hotKeyCode = 49
                                settings.prefs.hotKeyModifiers = 4096
                                settings.prefs.hotKeyLabel = "⌃Space"
                            }
                        }
                    }
                    if model.hotKeyConflict {
                        Text("这个组合已被别的程序占用，请换一个。").foregroundStyle(.red).font(.footnote)
                    } else {
                        Text("在任何软件里按下它，会弹出带她头像的输入卡片（可拖动卡片顶边移动，点头像展开聊天记录）；发送后自动收起，她会开始回复。点桌面上的头像则是简洁的输入条。⌃Space 也是系统切换输入法的默认快捷键，如果按了没反应而是切换了输入法，请在系统设置 → 键盘 → 键盘快捷键 → 输入法里改掉它，或在这里换一个。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if settings.prefs.globalHotKey || settings.prefs.chatHotKey {
                    Picker("卡片弹出位置", selection: $settings.prefs.cardPosition) {
                        ForEach(CardPlacement.allCases) { Text($0.title).tag($0) }
                    }
                }
                Toggle("在全屏应用上也显示", isOn: $settings.prefs.fullScreenVisible)
                Toggle("全局快捷键打开聊天内容", isOn: $settings.prefs.chatHotKey)
                if settings.prefs.chatHotKey {
                    LabeledContent("快捷键") {
                        ShortcutRecorder(code: $settings.prefs.chatKeyCode, modifiers: $settings.prefs.chatKeyModifiers,
                                         label: $settings.prefs.chatKeyLabel)
                    }
                    if model.chatKeyConflict {
                        Text("这个组合已被别的程序占用，请换一个。").font(.footnote).foregroundStyle(.red)
                    }
                }
                Toggle("快捷键隐藏 / 显示桌面上的她", isOn: $settings.prefs.hideHotKey)
                if settings.prefs.hideHotKey {
                    LabeledContent("快捷键") {
                        HStack {
                            ShortcutRecorder(code: $settings.prefs.hideKeyCode, modifiers: $settings.prefs.hideKeyModifiers,
                                             label: $settings.prefs.hideKeyLabel)
                            Button("恢复默认") {
                                settings.prefs.hideKeyCode = 4
                                settings.prefs.hideKeyModifiers = 4608
                                settings.prefs.hideKeyLabel = "⌃⇧H"
                            }
                        }
                    }
                    if model.hideKeyConflict {
                        Text("这个组合已被别的程序占用，请换一个。").foregroundStyle(.red).font(.footnote)
                    }
                }
                Text("隐藏后桌面上看不到她，用快捷键打开音乐、网页时也不会把她带出来，只有再按一次这个快捷键（或菜单栏图标里的“显示挂件”）才会回来。顶部的灵动岛不受影响，照常显示对话、语音、番茄钟和她的提醒。")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("快捷键切换（全屏时显示 / 隐藏）", isOn: $settings.prefs.fullScreenHotKey)
                if settings.prefs.fullScreenHotKey {
                    LabeledContent("快捷键") {
                        HStack {
                            ShortcutRecorder(code: $settings.prefs.fullScreenKeyCode, modifiers: $settings.prefs.fullScreenKeyModifiers,
                                             label: $settings.prefs.fullScreenKeyLabel)
                            Button("恢复默认") {
                                settings.prefs.fullScreenKeyCode = 4
                                settings.prefs.fullScreenKeyModifiers = 4096
                                settings.prefs.fullScreenKeyLabel = "⌃H"
                            }
                        }
                    }
                    if model.fullScreenKeyConflict {
                        Text("这个组合已被别的程序占用，请换一个。").foregroundStyle(.red).font(.footnote)
                    }
                }
                Text("关掉“在全屏应用上也显示”后，只有在桌面和普通窗口里能看到她、灵动岛和各种面板，切到全屏的应用就看不到了；再按一次快捷键恢复。注意 ⌃H 同时是终端和很多文本框里的“向前删除”，被占用后这些地方按 ⌃H 不再删除字符，需要的话请换成别的组合。")
                    .font(.footnote).foregroundStyle(.secondary)
                Toggle("开机自动启动", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                if !loginError.isEmpty { Text(loginError).foregroundStyle(.red) }
            }
            Section("备份与迁移") {
                SecureField("备份密码", text: $backupPassword, prompt: Text("至少 6 个字符，导出和导入要用同一个"))
                Toggle("同时带上聊天记录", isOn: $backupChats)
                HStack {
                    Button("导出配置…", action: exportSettings)
                    Button("导入配置…", action: importSettings)
                    Button("手机扫码同步…") { pairing = true }
                }
                if !backupStatus.isEmpty {
                    Text(backupStatus).font(.footnote)
                        .foregroundStyle(backupFailed ? Color.red : Color.secondary)
                        .textSelection(.enabled)
                }
                Text("导出包括所有设置、各种地址和密钥（AI、语音、形象接口）、网页面板、定时提醒和记忆，用密码加密保存成一个 .noomi 文件。在另一台电脑上装好 Noomi，导入并输入同样的密码，就都自动填好了。请妥善保管这个文件和密码。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $pairing) { PairingSheet(settings: model.settings) }
    }

    private func report(_ text: String, failed: Bool = false) {
        backupStatus = text
        backupFailed = failed
    }

    private func exportSettings() {
        let settings = model.settings
        let panel = NSSavePanel()
        panel.title = "导出 Noomi 配置"
        panel.nameFieldStringValue = "Noomi 配置.noomi"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bundle = settings.makeBundle(chats: backupChats ? model.chats.exportable : nil,
                                             tasks: model.scheduler.open, memories: model.memory.entries)
            try SettingsBackup.seal(bundle, password: backupPassword).write(to: url, options: .atomic)
            report("已导出到 \(url.lastPathComponent)。")
        } catch {
            report(error.localizedDescription, failed: true)
        }
    }

    private func importSettings() {
        let panel = NSOpenPanel()
        panel.title = "导入 Noomi 配置"
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bundle = try SettingsBackup.open(Data(contentsOf: url), password: backupPassword)
            let alert = NSAlert()
            alert.messageText = "用这份配置替换当前设置？"
            alert.informativeText = "导出于 \(bundle.exportedAt.formatted(date: .abbreviated, time: .shortened))，包含 \(bundle.webPanels.count) 个网页面板"
                + (bundle.chats.map { "和 \($0.count) 段聊天" } ?? "")
                + "。当前的设置、地址和密钥会被覆盖。"
            alert.addButton(withTitle: "导入")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            model.settings.apply(bundle)
            if let chats = bundle.chats { model.chats.merge(chats) }
            if let tasks = bundle.tasks { model.scheduler.merge(tasks) }
            if let memories = bundle.memories { model.memory.merge(memories) }
            Task { await model.looks.refresh() }
            report(model.settings.prefs.usesDailyLooks ? "已导入。形象库正在按新地址刷新。" : "已导入。")
        } catch {
            report(error.localizedDescription, failed: true)
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginError = ""
        } catch {
            loginError = error.localizedDescription
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
