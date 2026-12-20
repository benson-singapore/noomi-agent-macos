import Foundation

/// Chat through a command-line agent already signed in on this Mac, so no API key is needed.
///
/// The sandbox cannot start one directly. A user script can, but one the app writes itself is
/// quarantined and will not run, so the user installs it once by pasting a command into Terminal.
enum LocalAgent {
    case claude, codex

    var title: String { self == .claude ? "Claude Code" : "Codex" }

    private var scriptName: String { self == .claude ? "noomi-claude.sh" : "noomi-codex.sh" }

    private static let header = #"""
    #!/bin/zsh
    export PATH="$HOME/.local/bin:$HOME/.claude/local:/opt/homebrew/bin:/usr/local/bin:$PATH"
    cd "$(mktemp -d)"
    """#

    /// Everything that could run or read something is switched off: she only talks.
    private var script: String {
        switch self {
        case .claude:
            Self.header + "\n" + #"""
            exec claude -p --output-format stream-json --verbose --include-partial-messages \
              --tools "" --safe-mode --strict-mcp-config --no-session-persistence \
              --system-prompt "$1" --model "$2"
            """#
        case .codex:
            // Codex takes no system prompt here; the persona arrives at the top of the input.
            Self.header + "\n" + #"""
            if [[ "$1" == "--noomi-models" ]]; then exec codex debug models; fi
            off=()
            for feature in shell_tool unified_exec shell_snapshot apps plugins browser_use browser_use_external \
              in_app_browser computer_use image_generation hooks multi_agent multi_agent_v2 view_image goals; do
              off+=(--disable $feature)
            done
            exec codex exec --json --sandbox read-only --skip-git-repo-check --ephemeral \
              --ignore-user-config --ignore-rules $off \
              -c 'approval_policy="never"' -c 'web_search="disabled"' ${2:+-m} ${2:+"$2"} -
            """#
        }
    }

    private var scriptURL: URL? {
        try? FileManager.default.url(for: .applicationScriptsDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: false).appending(path: scriptName)
    }

    var isInstalled: Bool {
        scriptURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    /// False when the installed script is from an earlier version of the app and lacks what is new.
    var isCurrent: Bool {
        guard let url = scriptURL, let installed = try? String(contentsOf: url, encoding: .utf8) else { return false }
        return installed.trimmingCharacters(in: .whitespacesAndNewlines) == script
    }

    struct Model: Identifiable, Hashable {
        var id: String
        var name: String
    }

    /// What Codex offers this account, in its own order.
    func codexModels() async throws -> [Model] {
        // An older script would take the request for a persona and start a conversation.
        guard self == .codex, isCurrent, let url = scriptURL else { return [] }
        let task = try NSUserUnixTask(url: url)
        let output = Pipe()
        task.standardOutput = output.fileHandleForWriting
        task.execute(withArguments: ["--noomi-models", ""]) { _ in }
        try? output.fileHandleForWriting.close()
        let reader = output.fileHandleForReading
        let data = await Task.detached { (try? reader.readToEnd()) ?? Data() }.value
        struct Catalog: Decodable {
            struct Item: Decodable {
                let slug: String
                let display_name: String?
                let visibility: String?
            }
            let models: [Item]
        }
        return try JSONDecoder().decode(Catalog.self, from: data).models
            .filter { $0.visibility != "hide" }
            .map { Model(id: $0.slug, name: $0.display_name ?? $0.slug) }
    }

    var installCommand: String {
        let folder = "$HOME/Library/Application Scripts/\(Bundle.main.bundleIdentifier ?? "")"
        return """
        mkdir -p "\(folder)" && cat > "\(folder)/\(scriptName)" <<'NOOMI'
        \(script)
        NOOMI
        chmod +x "\(folder)/\(scriptName)"

        """
    }

    /// Sends one prompt and passes the reply on. Claude writes it piece by piece, Codex all at once.
    func run(prompt: String, system: String, model: String,
             into continuation: AsyncThrowingStream<LLMEvent, Error>.Continuation) async throws {
        guard isInstalled, let url = scriptURL else {
            throw ServiceError(message: "还没有启用 \(title)：到 设置 → AI 模型 复制命令，在终端运行一次。")
        }
        let task = try NSUserUnixTask(url: url)
        let input = Pipe(), output = Pipe(), errors = Pipe()
        task.standardInput = input.fileHandleForReading
        task.standardOutput = output.fileHandleForWriting
        task.standardError = errors.fileHandleForWriting
        task.execute(withArguments: [system, model]) { _ in }
        try? output.fileHandleForWriting.close()
        try? errors.fileHandleForWriting.close()
        // Off the main thread: a long conversation can fill the pipe before it is read.
        let writer = input.fileHandleForWriting
        let message = self == .codex ? "你的设定：\(system)\n\n\(prompt)" : prompt
        Task.detached {
            try? writer.write(contentsOf: Data(message.utf8))
            try? writer.close()
        }
        // Closing the reading end is the only way to stop it: the next thing it writes ends it.
        defer { try? output.fileHandleForReading.close() }

        var answered = false
        var failure = ""
        for try await line in output.fileHandleForReading.bytes.lines {
            try Task.checkCancellation()
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
            else { continue }
            switch json["type"] as? String {
            // Claude
            case "stream_event":
                let delta = (json["event"] as? [String: Any])?["delta"] as? [String: Any]
                if let text = delta?["text"] as? String, !text.isEmpty {
                    answered = true
                    continuation.yield(.text(text))
                } else if delta?["thinking"] != nil {
                    continuation.yield(.reasoning)
                }
            case "result":
                if json["is_error"] as? Bool == true {
                    throw ServiceError(message: "\(title)：\(json["result"] as? String ?? "调用失败")")
                }
                return
            // Codex
            case "item.completed":
                let item = json["item"] as? [String: Any]
                // What it says while still working is not the answer.
                if item?["type"] as? String == "agent_message", item?["phase"] as? String != "commentary",
                   let text = item?["text"] as? String, !text.isEmpty {
                    answered = true
                    continuation.yield(.text(text))
                }
            case "error":
                failure = json["message"] as? String ?? failure
            case "turn.failed":
                let reason = (json["error"] as? [String: Any])?["message"] as? String
                throw ServiceError(message: "\(title)：\(reason ?? "调用失败")")
            case "turn.completed":
                if answered { return }
            default:
                break
            }
        }
        if !answered {
            let detail = failure.isEmpty
                ? String(decoding: (try? errors.fileHandleForReading.readToEnd()) ?? Data(), as: UTF8.self)
                : failure
            throw ServiceError(message: "\(title) 没有回复。\(detail.suffix(200))")
        }
    }
}
