// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import Foundation

struct AICLIClient: Sendable {
    let configuration: AICLIConfiguration
    let executable: URL

    func send(system: String, user: String, timeout: TimeInterval) async throws -> (text: String, usage: AIUsage) {
        try Task.checkCancellation()
        guard executable.isFileURL, AICLIConfiguration.isExecutable(executable) else {
            throw GitError.message("\(configuration.provider.title) 的可执行文件已移动或不可运行，请重新检测或设置路径。")
        }
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("sprig-ai-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }

        var environment = processEnvironment(directory: directory)
        let arguments: [String], prompt: String
        switch configuration.provider {
        case .codex:
            let disabled = ["shell_tool", "unified_exec", "code_mode_host", "hooks", "plugins", "multi_agent", "skill_mcp_dependency_install", "apps", "browser_use", "image_generation"]
            let effort = configuration.effort == .automatic ? [] : ["-c", "model_reasoning_effort=\"\(configuration.effort.rawValue)\""]
            arguments = ["exec", "--json", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check", "--strict-config",
                         "-c", "approval_policy=\"never\"", "-c", "web_search=\"disabled\"", "-c", "mcp_servers={}",
                         "-c", "default_permissions=\"sprig-readonly\"",
                         "-c", "permissions.sprig-readonly.filesystem={\":root\"=\"deny\",\":minimal\"=\"read\"}",
                         "-c", "project_doc_max_bytes=0"]
                + disabled.flatMap { ["--disable", $0] } + modelArguments + effort + ["-"]
            prompt = system + "\n\n" + user
        case .claude:
            let effort = configuration.effort == .automatic ? [] : ["--effort=\(configuration.effort.rawValue)"]
            arguments = ["--print", "--output-format=json", "--restricted", "--no-session-persistence", "--permission-mode=dontAsk",
                         "--strict-mcp-config", "--mcp-config={\"mcpServers\":{}}", "--tools", "",
                         "--settings={\"disableAllHooks\":true,\"autoMemoryEnabled\":false}", "--system-prompt=" + system]
                + modelArguments + effort
            prompt = user
            environment["DISABLE_NONESSENTIAL_MODEL_CALLS"] = "1"
        case .gemini:
            let policy = try configureGemini(directory: directory)
            let systemFile = directory.appendingPathComponent("sprig-system.md")
            try Data(system.utf8).write(to: systemFile)
            environment["GEMINI_SYSTEM_MD"] = systemFile.path
            environment["GEMINI_CLI_TRUST_WORKSPACE"] = "true"
            environment["GEMINI_TELEMETRY_ENABLED"] = "false"
            environment["GEMINI_TELEMETRY_LOG_PROMPTS"] = "false"
            arguments = ["--output-format=json", "--prompt=根据已提供的任务要求分析暂存差异。", "--approval-mode=plan", "--extensions=none",
                         "--allowed-mcp-server-names=sprig-disabled-\(UUID().uuidString)", "--admin-policy", policy.path] + modelArguments
            prompt = user
        }
        let input = directory.appendingPathComponent("stdin")
        let stdout = directory.appendingPathComponent("stdout")
        try Data(prompt.utf8).write(to: input)
        // Node can exit before asynchronous stdout writes to a pipe finish flushing.
        try Data().write(to: stdout)
        let result = try await CommandRunner(executable: executable.path).runCLI(arguments, at: directory, input: input, stdout: stdout, environment: environment,
                                                                                 label: configuration.provider.title, timeout: timeout)
        return try Self.response(result, provider: configuration.provider)
    }

    private var modelArguments: [String] { configuration.model.isEmpty ? [] : ["--model=\(configuration.model)"] }

    private func processEnvironment(directory: URL) -> [String: String] {
        let source = ProcessInfo.processInfo.environment
        let shared = ["HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "LC_CTYPE", "HTTPS_PROXY", "HTTP_PROXY", "NO_PROXY", "ALL_PROXY",
                      "https_proxy", "http_proxy", "no_proxy", "all_proxy", "SSL_CERT_FILE", "SSL_CERT_DIR", "NODE_EXTRA_CA_CERTS"]
        let providerKeys: [String]
        switch configuration.provider {
        case .codex:
            providerKeys = ["CODEX_HOME", "OPENAI_API_KEY", "OPENAI_BASE_URL"]
        case .claude:
            providerKeys = ["CLAUDE_CONFIG_DIR", "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL", "CLAUDE_CODE_OAUTH_TOKEN"]
        case .gemini:
            providerKeys = ["GEMINI_CLI_HOME", "GEMINI_API_KEY", "GOOGLE_API_KEY", "GOOGLE_GENAI_USE_VERTEXAI", "GOOGLE_CLOUD_PROJECT", "GOOGLE_CLOUD_LOCATION",
                            "GOOGLE_APPLICATION_CREDENTIALS", "GOOGLE_GEMINI_BASE_URL", "GOOGLE_VERTEX_BASE_URL", "GEMINI_CLI_SYSTEM_SETTINGS_PATH", "GEMINI_CLI_SYSTEM_DEFAULTS_PATH"]
        }
        let allowed = Set(shared + providerKeys)
        var environment = source.filter { allowed.contains($0.key) }
        let directories = AICLIConfiguration.searchDirectories(environment: source, home: FileManager.default.homeDirectoryForCurrentUser)
        environment["PATH"] = ([executable.deletingLastPathComponent().path] + directories).joined(separator: ":")
        environment["TMPDIR"] = directory.path
        environment["NO_COLOR"] = "1"
        return environment
    }

    private func configureGemini(directory: URL) throws -> URL {
        var settings: [String: Any] = [
            "general": ["enableAutoUpdate": false, "enableAutoUpdateNotification": false],
            "context": ["fileName": "sprig-empty-context-\(UUID().uuidString).md", "loadMemoryFromIncludeDirectories": false],
            "tools": ["core": ["sprig-no-tools"], "discoveryCommand": ""],
            "hooksConfig": ["enabled": false], "skills": ["enabled": false], "ide": ["enabled": false], "useWriteTodos": false,
            "model": ["maxSessionTurns": 1, "skipNextSpeakerCheck": true]
        ]
        if configuration.effort != .automatic {
            let thinking: [String: Any]
            if configuration.model.hasPrefix("gemini-2.5-") {
                let budgets: [AICLIEffort: Int] = [.low: 512, .medium: 2048, .high: 8192]
                thinking = ["thinkingBudget": budgets[configuration.effort] ?? 512]
            } else {
                thinking = ["thinkingLevel": configuration.effort.rawValue.uppercased()]
            }
            settings["modelConfigs"] = ["customOverrides": [[
                "match": ["model": configuration.model],
                "modelConfig": ["generateContentConfig": ["thinkingConfig": thinking]]
            ]]]
        }
        let folder = directory.appendingPathComponent(".gemini", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try JSONSerialization.data(withJSONObject: settings).write(to: folder.appendingPathComponent("settings.json"))
        let policy = directory.appendingPathComponent("no-tools.toml")
        try Data("[[rule]]\ntoolName = \"*\"\ndecision = \"deny\"\npriority = 999\n".utf8).write(to: policy)
        return policy
    }

    static func response(_ result: CommandResult, provider: AICLIProvider) throws -> (text: String, usage: AIUsage) {
        let failure = GitError.message("\(provider.title) 未返回完整结果（退出码 \(result.code)）。请在终端确认 CLI 已登录，并检查版本、模型和思考强度。原提交草稿已保留。")
        guard result.code == 0 else { throw failure }
        let text: String, usage: AIUsage
        switch provider {
        case .codex:
            var message: String?, completed: [String: Any]?
            for line in result.data.split(separator: 0x0a) {
                guard let event = object(Data(line)), let type = event["type"] as? String else { continue }
                if type == "turn.failed" { throw failure }
                if type == "turn.completed" { completed = event["usage"] as? [String: Any] ?? [:] }
                if type == "item.completed", let item = event["item"] as? [String: Any], item["type"] as? String == "agent_message" {
                    message = item["text"] as? String
                }
            }
            guard let message, let completed else { throw failure }
            text = message
            usage = AIUsage(inputTokens: AIResponseParser.tokenCount(completed["input_tokens"]), cachedTokens: AIResponseParser.tokenCount(completed["cached_input_tokens"]),
                            outputTokens: AIResponseParser.tokenCount(completed["output_tokens"]))
        case .claude:
            guard let reply = object(result.data), reply["type"] as? String == "result", reply["subtype"] as? String == "success",
                  reply["is_error"] as? Bool == false, let message = reply["result"] as? String else { throw failure }
            text = message
            let counts = reply["usage"] as? [String: Any] ?? [:]
            let cached = AIResponseParser.tokenCount(counts["cache_read_input_tokens"])
            let input = AIUsage.sum([AIResponseParser.tokenCount(counts["input_tokens"]), AIResponseParser.tokenCount(counts["cache_creation_input_tokens"]), cached])
            usage = AIUsage(inputTokens: input, cachedTokens: cached, outputTokens: AIResponseParser.tokenCount(counts["output_tokens"]))
        case .gemini:
            guard let reply = object(result.data), reply["error"] == nil || reply["error"] is NSNull,
                  let message = reply["response"] as? String else { throw failure }
            text = message
            let stats = reply["stats"] as? [String: Any]
            let models = stats?["models"] as? [String: [String: Any]] ?? [:]
            usage = AIUsage.total(models.values.map { model in
                let tokens = model["tokens"] as? [String: Any] ?? [:]
                return AIUsage(inputTokens: AIResponseParser.tokenCount(tokens["prompt"]), cachedTokens: AIResponseParser.tokenCount(tokens["cached"]),
                               outputTokens: AIUsage.sum([AIResponseParser.tokenCount(tokens["candidates"]), AIResponseParser.tokenCount(tokens["thoughts"])]))
            })
        }
        return (try AIResponseParser.finalText(text), usage)
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
