import SwiftUI

struct AISettings: View {
    let model: AppModel
    @State private var status = ""
    @State private var models: [String] = []
    @State private var testing = false

    var body: some View {
        @Bindable var settings = model.settings
        let client = LLMClient(prefs: settings.prefs, apiKey: settings.llmAPIKey)
        Form {
            Section("接口") {
                Picker("类型", selection: $settings.prefs.llmKind) {
                    ForEach(LLMKind.allCases) { Text($0.title).tag($0) }
                }
                TextField("地址", text: $settings.prefs.llmBaseURL, prompt: Text("http://127.0.0.1:8642"))
                SecureField("API Key", text: $settings.llmAPIKey, prompt: Text("保存在钥匙串"))
                if settings.prefs.llmKind == .hermes {
                    TextField("媒体文件地址", text: $settings.prefs.mediaBaseURL,
                              prompt: Text("可选，如 http://主机:8650/{path}"))
                    TextField("Provider", text: $settings.prefs.llmProvider,
                              prompt: Text("指定模型时必填，如 opencode-go"))
                }
                HStack {
                    TextField("模型", text: $settings.prefs.llmModel, prompt: Text("留空使用服务端默认"))
                    if settings.prefs.llmKind == .openAI, !models.isEmpty {
                        Menu("选择") {
                            ForEach(models, id: \.self) { name in
                                Button(name) { settings.prefs.llmModel = name }
                            }
                        }
                        .fixedSize()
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
                    在服务器上运行项目里的 tools/noomi-media-server.py（只读、要密钥、只发图片视频），\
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
            guard client.kind == .openAI else { return }

            do {
                try await Task.sleep(for: .milliseconds(500))
                let availableModels = try await client.models()
                try Task.checkCancellation()
                models = availableModels
            } catch {
                // Model IDs can still be entered manually when discovery is unavailable.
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
