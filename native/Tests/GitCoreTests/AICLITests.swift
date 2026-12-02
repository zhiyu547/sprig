// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import XCTest
@testable import GitCore

final class AICLITests: XCTestCase {
    func testDetectionSearchesNodeInstallsAndRespectsExplicitPath() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("sprig-cli-home-\(UUID())")
        defer { try? FileManager.default.removeItem(at: home) }
        let bin = home.appendingPathComponent(".nvm/versions/node/v24.12.0/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let gemini = bin.appendingPathComponent("gemini")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: gemini)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: gemini.path)

        var configuration = AICLIConfiguration(provider: .gemini)
        let environment = ["PATH": "/usr/bin:/bin"]
        XCTAssertEqual(try configuration.executable(environment: environment, home: home).path, gemini.path)
        configuration.path = "~/.nvm/versions/node/v24.12.0/bin/gemini"
        XCTAssertEqual(try configuration.executable(environment: [:], home: home).path, gemini.path)
        configuration.path = bin.path
        XCTAssertThrowsError(try configuration.executable(environment: environment, home: home))
        configuration.path = "./gemini"
        XCTAssertThrowsError(try configuration.executable(environment: environment, home: home))
    }

    func testThinkingChoicesMatchProviderAndGeminiModel() throws {
        var configuration = AICLIConfiguration(provider: .gemini, model: "gemini-3.1-pro-preview", effort: .medium)
        XCTAssertTrue(configuration.availableEfforts.contains(.medium))
        XCTAssertNoThrow(try configuration.validate())
        configuration.model = "gemini-3-pro-preview"
        XCTAssertFalse(configuration.availableEfforts.contains(.medium))
        XCTAssertThrowsError(try configuration.validate())
        configuration.model = ""
        XCTAssertEqual(configuration.availableEfforts, [.automatic])
        configuration = AICLIConfiguration(provider: .claude, model: "--debug", effort: .high)
        XCTAssertThrowsError(try configuration.validate())
        configuration = AICLIConfiguration(provider: .codex, model: "gpt-5.4", effort: .high)
        XCTAssertNoThrow(try configuration.validate())
    }

    func testCodexDoesNotSuggestModelsWithoutKnowingAccountAvailability() {
        XCTAssertTrue(AICLIProvider.codex.suggestedModels.isEmpty)
    }

    func testEachCLIConsumesStdinAndReturnsOnlyFinalTextAndUsage() async throws {
        let codexResponse = """
        {"type":"item.completed","item":{"type":"reasoning","text":"private thoughts"}}
        {"type":"item.completed","item":{"type":"agent_message","text":"feat: add a filter"}}
        {"type":"turn.completed","usage":{"input_tokens":100,"cached_input_tokens":4,"output_tokens":9}}
        """
        let codexUsage = AIUsage(inputTokens: 100, cachedTokens: 4, outputTokens: 9)
        let fixtures: [(AICLIProvider, String, String, AIUsage)] = [
            (.codex, "gpt-5.4", codexResponse, codexUsage),
            (.codex, "", codexResponse, codexUsage),
            (.claude, "sonnet", """
            {"type":"result","subtype":"success","is_error":false,"result":"feat: add a filter","usage":{"input_tokens":94,"cache_read_input_tokens":4,"cache_creation_input_tokens":2,"output_tokens":9}}
            """, AIUsage(inputTokens: 100, cachedTokens: 4, outputTokens: 9)),
            (.gemini, "gemini-3.1-pro-preview", """
            {"response":"feat: add a filter","stats":{"models":{"gemini-3.1-pro-preview":{"tokens":{"prompt":100,"cached":4,"candidates":6,"thoughts":3}}}}}
            """, AIUsage(inputTokens: 100, cachedTokens: 4, outputTokens: 9))
        ]
        let context = AIContext(stamp: .init(head: "h", branch: "main", indexHash: "i"), included: ["filter"], excluded: [], patch: "+approved-staged-payload", whitespaceResult: "")
        for (provider, model, json, usage) in fixtures {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("sprig-cli-fixture-\(UUID())")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let executable = root.appendingPathComponent(provider.rawValue + " fixture")
            let verification: String
            switch provider {
            case .codex:
                verification = #"[ "$1" = exec ]; test_arg 'model_reasoning_effort="low"'; test_arg '--ignore-user-config'; test_arg 'default_permissions="sprig-readonly"'; test_arg 'permissions.sprig-readonly.filesystem={":root"="deny",":minimal"="read"}'; test_arg 'code_mode_host'"#
            case .claude: verification = #"test_arg '--restricted'; test_arg '--no-session-persistence'; test_arg '--effort=low'"#
            case .gemini:
                verification = #"test_arg '--admin-policy'; /usr/bin/grep -q '"thinkingLevel":"LOW"' .gemini/settings.json"#
            }
            let modelCheck = model.isEmpty
                ? #"! printf '%s\n' "$saved_args" | /usr/bin/grep -q '^--model='"#
                : "test_arg '--model=\(model)'"
            let script = """
            #!/bin/sh
            set -eu
            test_arg() { printf '%s\\n' "$saved_args" | /usr/bin/grep -Fxq -- "$1"; }
            saved_args=$(printf '%s\\n' "$@")
            \(modelCheck)
            \(verification)
            /usr/bin/perl -e 'exit(-f STDOUT ? 0 : 1)'
            [ ! -d .git ]
            ! printf '%s\\n' "$saved_args" | /usr/bin/grep -q approved-staged-payload
            /usr/bin/grep -Fq '+approved-staged-payload'
            /bin/cat <<'SPRIG_JSON'
            \(json)
            SPRIG_JSON
            """
            try Data(script.utf8).write(to: executable)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            let cli = AICLIConfiguration(provider: provider, path: executable.path, model: model, effort: .low)
            let result = try await AIClient().generateWithCLI(context: context, configuration: AIConfiguration(), cli: cli, executable: executable, intent: .commit, timeout: 5)
            XCTAssertEqual(result.text, "feat: add a filter", provider.title)
            XCTAssertEqual(result.requests, [usage], provider.title)
        }
    }

    func testCLIFailureHidesStderrAndKeepsTheDraft() throws {
        let failure = CommandResult(data: Data(), error: "invalid authentication, secret=do-not-expose", code: 1)
        XCTAssertThrowsError(try AICLIClient.response(failure, provider: .claude)) { error in
            XCTAssertTrue(error.localizedDescription.contains("登录"))
            XCTAssertFalse(error.localizedDescription.contains("do-not-expose"))
        }
    }
}
