import AVFoundation
import SwiftUI

struct VoiceSettings: View {
    let model: AppModel
    @State private var catalogue: [SpeechVoice] = []
    @State private var catalogueStatus = ""
    @State private var confirmingAge = false

    private let voices = AVSpeechSynthesisVoice.speechVoices()
        .filter { $0.language.hasPrefix("zh") || $0.language.hasPrefix("en") }
        .sorted { ($0.language, $0.name) > ($1.language, $1.name) }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("朗读") {
                Toggle("自动朗读回复", isOn: $settings.prefs.autoSpeak)
                Picker("语音引擎", selection: $settings.prefs.ttsKind) {
                    ForEach(TTSKind.allCases) { Text($0.title).tag($0) }
                }
                Slider(value: $settings.prefs.speechRate, in: 0.6...1.6, step: 0.1) {
                    Text("语速 \(settings.prefs.speechRate, specifier: "%.1f")×")
                }
                if settings.prefs.ttsKind != .system {
                    Slider(value: $settings.prefs.voiceBoost, in: 1...4, step: 0.5) {
                        Text("音量增强 \(settings.prefs.voiceBoost, specifier: "%.1f")×")
                    }
                }
            }
            switch settings.prefs.ttsKind {
            case .system:
                Section("系统语音") {
                    Picker("声音", selection: $settings.prefs.systemVoice) {
                        Text("默认中文").tag("")
                        ForEach(voices, id: \.identifier) { voice in
                            Text("\(voice.name)（\(voice.language)）").tag(voice.identifier)
                        }
                    }
                }
            case .openAI:
                Section("OpenAI 兼容语音接口") {
                    TextField("地址", text: $settings.prefs.openAITTSURL)
                    SecureField("API Key", text: $settings.ttsAPIKey, prompt: Text("外部 API 授权令牌"))
                    TextField("模型", text: $settings.prefs.openAITTSModel)
                    TextField("音色 ID", text: $settings.prefs.openAITTSVoice)
                    if !catalogue.isEmpty {
                        VoicePicker(voices: catalogue, selection: $settings.prefs.openAITTSVoice)
                    }
                    HStack {
                        Button("获取音色列表", action: loadVoices)
                        Text(catalogueStatus).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            case .voiceAPI:
                Section("本地语音 API（/api/voice/create + preview）") {
                    TextField("地址", text: $settings.prefs.voiceAPIURL)
                    SecureField("API Key", text: $settings.ttsAPIKey)
                    TextField("音色 speaker", text: $settings.prefs.voiceAPISpeaker)
                }
            }
            Section {
                Toggle("朗读音效", isOn: $settings.prefs.usesCallSounds)
                if settings.prefs.usesCallSounds {
                    Slider(value: $settings.prefs.sceneVolume, in: 0...1) {
                        Text("环境底噪 \(Int((settings.prefs.sceneVolume * 100).rounded()))%").monospacedDigit()
                    }
                    Slider(value: $settings.prefs.effectVolume, in: 0...1) {
                        Text("点缀音效 \(Int((settings.prefs.effectVolume * 100).rounded()))%").monospacedDigit()
                    }
                    // Turning it on only asks; the answer does the switching.
                    Toggle("包含成人音效", isOn: Binding {
                        settings.prefs.usesAdultSounds
                    } set: { on in
                        if on { confirmingAge = true } else { settings.prefs.usesAdultSounds = false }
                    })
                    .alert("确认已年满 18 周岁", isPresented: $confirmingAge) {
                        Button("我已年满 18 周岁，开启") { settings.prefs.usesAdultSounds = true }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("成人音效包含喘息、呻吟等露骨声音，仅限年满 18 周岁的用户使用。开启后，聊天朗读和语音通话中都可能出现，外放时请留意周围环境。")
                    }
                    Button("试听混音") {
                        model.tts.stop()
                        let rain = SoundLibrary.sound("rain_drops_window").map { SoundLibrary.Scene(layers: [$0]) }
                        model.tts.enqueue("外面下着雨呢，雨点一直打在窗上，这就是环境底噪。", scene: rain.map { .enter($0) })
                        model.tts.enqueue("锅里正煎着两个溏心蛋，你听，这个是点缀音效。", sound: Task { SoundLibrary.sound("fried_egg") })
                        model.tts.enqueue("", scene: .leave)
                    }
                }
            } header: {
                Text("音效")
            } footer: {
                Text("回复被朗读时（含语音通话），由 AI 按当下的处境决定放什么。环境底噪（如雨声、车流）会跨回复持续，约 2 分钟没说话后淡出；点缀音效跟着某一句话响。音量 100% 为素材的最大音量，试听时拖动会立刻生效。")
            }
            Section {
                HStack {
                    Button("试听") { model.tts.speak("你好呀，我是\(settings.prefs.name)，很高兴陪着你。") }
                    Button("停止") { model.tts.stop() }
                    if let error = model.tts.lastError {
                        Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            // Load the catalogue up front so the current voice shows by name.
            if settings.prefs.ttsKind == .openAI, !settings.ttsAPIKey.isEmpty, catalogue.isEmpty {
                loadVoices()
            }
        }
        .onChange(of: [settings.prefs.sceneVolume, settings.prefs.effectVolume]) { model.tts.updateVolumes() }
        .onChange(of: settings.prefs.usesCallSounds) { _, on in
            if !on { model.tts.leaveScene() }
        }
        // An error or catalogue from the previous server no longer applies.
        .onChange(of: [settings.prefs.ttsKind.rawValue, settings.prefs.openAITTSURL,
                       settings.prefs.voiceAPIURL, settings.ttsAPIKey]) {
            model.tts.clearError()
            catalogue = []
            catalogueStatus = ""
        }
    }

    private func loadVoices() {
        catalogueStatus = "获取中…"
        Task {
            do {
                catalogue = try await model.tts.voices()
                catalogueStatus = "✅ \(catalogue.count) 个音色"
            } catch {
                catalogue = []
                catalogueStatus = "❌ \(error.localizedDescription)"
            }
        }
    }
}
