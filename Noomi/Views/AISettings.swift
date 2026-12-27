import SwiftUI

struct AISettings: View {
    let model: AppModel
    @State private var status = ""
    @State private var models: [String] = []
    @State private var modelHint = ""
    @State private var testing = false
    @State private var checked = 0
    @State private var codexModels: [LocalAgent.Model] = []

    var body: some View {
        @Bindable var settings = model.settings
        let client = LLMClient(prefs: settings.prefs, apiKey: settings.llmAPIKey)
        Form {
            Section("接口") {
                Picker("类型", selection: $settings.prefs.llmKind) {
                    ForEach(LLMKind.allCases) { Text(isConfigured($0) ? "\($0.title)  ✅" : $0.title).tag($0) }
                }
                if let agent = settings.prefs.llmKind.localAgent {
                    localSetup(agent)
                } else {
                    TextField("地址", text: $settings.prefs.llmBaseURL,
                              prompt: Text(client.kind == .openAI ? "https://api.example.com/v1" : "http://127.0.0.1:8642"))
                    if client.kind == .openAI {
                        Text("填写服务商的基础地址，可带 /v1。Noomi 会自动补全 /chat/completions。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    SecureField("API Key", text: $settings.llmAPIKey, prompt: Text("保存在钥匙串"))
                    if settings.prefs.llmKind == .hermes {
                        TextField("媒体文件地址", text: $settings.prefs.mediaBaseURL,
                                  prompt: Text("可选，如 http://主机:8650/{path}"))
                        TextField("Provider", text: $settings.prefs.llmProvider,
                                  prompt: Text("指定模型时必填，如 opencode-go"))
                    }
                    HStack {
                        TextField("模型", text: $settings.prefs.llmModel,
                                  prompt: Text(client.kind == .openAI ? "选择或输入模型 ID" : "留空使用服务端默认"))
                        if settings.prefs.llmKind == .openAI, !models.isEmpty {
                            Menu("选择") {
                                ForEach(models, id: \.self) { name in
                                    Button(name) { settings.prefs.llmModel = name }
                                }
                            }
                            .fixedSize()
                        }
                    }
                    if client.kind == .openAI, !modelHint.isEmpty {
                        Text(modelHint).font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("测试对话", action: test).disabled(testing)
                    if testing { ProgressView().controlSize(.small) }
                }
                if !status.isEmpty {
                    Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if settings.prefs.llmKind == .hermes {
                Section("Hermes 接入方法") {
                    Text("""
                    地址填到 /v1 之前，多配置档要带上前缀，例如 http://主机:端口/p/noomi
                    API Key 即服务端的 API_SERVER_KEY；服务端需运行 hermes gateway
                    她发来的图片/视频只存在服务器上（回复里的 MEDIA:/路径），Hermes 的聊天接口不会把文件传过来。\
                    在服务器上运行项目里的 tools/noomi-media-server.py（只读，支持图片、视频和音频），\
                    再把“媒体文件地址”填成 http://服务器地址:8650/{path}，Noomi 就能取到并显示了。
                    """)
                    .font(.callout)
                    .textSelection(.enabled)
                }
            }
            Section("人设") {
                TextEditor(text: $settings.prefs.persona)
                    .frame(height: 90)
            }
            Section {
                Toggle("允许 AI 使用 Noomi 的功能", isOn: $settings.prefs.aiActions)
            } footer: {
                Text("打开后，AI 知道你有音乐、YouTube、番茄钟等命令：你说“我想听童话”，它会直接帮你打开播放；它也能看到你正在播放的歌名，你说“这首歌真好听”时就知道是哪一首。说“明天上午 10 点提醒我发邮件”，它会设好定时提醒。只会用这些功能，不会改设置或打开任意网址。")
            }
        }
        .formStyle(.grouped)
        .task(id: [client.kind.rawValue, client.baseURL, client.apiKey]) {
            guard !Task.isCancelled else { return }
            models = []
            modelHint = ""
            guard client.kind == .openAI, !client.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

            do {
                try await Task.sleep(for: .milliseconds(500))
                modelHint = "正在获取可用模型…"
                let availableModels = try await client.models()
                try Task.checkCancellation()
                let ids = availableModels.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                models = Set(ids.filter { !$0.isEmpty }).sorted()
                modelHint = models.isEmpty ? "服务未返回可用模型，请手动填写模型 ID。" : ""
            } catch {
                guard !Task.isCancelled else { return }
                modelHint = "无法获取模型列表。请检查地址和 API Key，或直接填写模型 ID 后测试对话。"
            }
        }
    }

    /// Marks the kinds that are ready to use. Hermes and the OpenAI-compatible one share the address and
    /// key fields, so those count only while chosen, or, for Hermes, when its own fields are filled in.
    private func isConfigured(_ kind: LLMKind) -> Bool {
        let settings = model.settings
        let prefs = settings.prefs
        func filled(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if let agent = kind.localAgent { return agent.isInstalled }
        let chosen = prefs.llmKind == kind && filled(prefs.llmBaseURL) && filled(settings.llmAPIKey)
        return kind == .hermes ? chosen || filled(prefs.mediaBaseURL) || filled(prefs.llmProvider) : chosen
    }

    @ViewBuilder
    private func localSetup(_ agent: LocalAgent) -> some View {
        @Bindable var settings = model.settings
        // Read again on every redraw; the button only forces one.
        let ready = checked >= 0 && agent.isInstalled
        let outdated = ready && !agent.isCurrent
        LabeledContent("状态") {
            HStack {
                Text(outdated ? "⚠️ 脚本需要更新" : ready ? "✅ 已启用" : "未启用").foregroundStyle(.secondary)
                Button("重新检查") { checked += 1 }
            }
        }
        HStack {
            Button(ready ? "复制更新命令" : "复制启用命令") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(agent.installCommand, forType: .string)
                status = "已复制。打开“终端”，粘贴并回车，然后点“重新检查”。"
            }
            Button("打开终端") {
                NSWorkspace.shared.open(URL(filePath: "/System/Applications/Utilities/Terminal.app"))
            }
        }
        if agent == .claude {
            Picker("模型", selection: $settings.prefs.claudeModel) {
                Text("Haiku（快）").tag("haiku")
                Text("Sonnet").tag("sonnet")
                Text("Opus（慢，耗额度多）").tag("opus")
                Text("Fable").tag("fable")
            }
        } else {
            Picker("模型", selection: $settings.prefs.codexModel) {
                Text("默认").tag("")
                // A choice made earlier stays visible while the list is loading, or once it is gone from it.
                let chosen = settings.prefs.codexModel
                if !chosen.isEmpty, !codexModels.contains(where: { $0.id == chosen }) {
                    Text(chosen).tag(chosen)
                }
                ForEach(codexModels) { Text($0.name).tag($0.id) }
            }
            .task(id: checked) {
                codexModels = (try? await agent.codexModels()) ?? []
            }
            if outdated {
                Text("复制更新命令，在终端运行一次，模型列表就会自动加载。").font(.caption).foregroundStyle(.orange)
            }
        }
        Text("需要本机装好 \(agent.title) 并登录过。用的是你的订阅额度；她只聊天，不运行命令。看不到图片，主动聊天用内置台词。"
             + (agent == .codex ? "回复是整段一次出来的，会比较慢。" : ""))
            .font(.caption).foregroundStyle(.secondary)
    }

    /// Sends one real message, so the key, provider and model are all exercised.
    private func test() {
        let client = LLMClient(prefs: model.settings.prefs, apiKey: model.settings.llmAPIKey)
        testing = true
        status = ""
        Task {
            do {
                var reply = ""
                let question = ChatMessage(role: .user, text: "请问你当前使用的模型是什么？一句话回答。")
                for try await event in client.stream(messages: [question], persona: "",
                                                     sessionID: "noomi-test-" + UUID().uuidString.lowercased()) {
                    if case .text(let chunk) = event {
                        reply += chunk
                        status = reply
                    }
                }
                status = reply.isEmpty ? "❌ 连上了，但模型没有返回内容" : "✅ \(reply)"
            } catch {
                status = "❌ \(error.localizedDescription)"
            }
            testing = false
        }
    }
}
