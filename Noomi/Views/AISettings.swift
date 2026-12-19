import SwiftUI

struct AISettings: View {
    let model: AppModel
    @State private var status = ""
    @State private var models: [String] = []
    @State private var modelHint = ""
    @State private var testing = false

    var body: some View {
        @Bindable var settings = model.settings
        let client = LLMClient(prefs: settings.prefs, apiKey: settings.llmAPIKey)
        Form {
            Section("接口") {
                Picker("类型", selection: $settings.prefs.llmKind) {
                    ForEach(LLMKind.allCases) { Text($0.title).tag($0) }
                }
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
