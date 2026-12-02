// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import XCTest
@testable import GitTool
import GitCore

final class AIProfileTests: XCTestCase {
    @MainActor func testSavedCodexProfileCanSwitchToDefaultWithoutChangingOtherSettings() async throws {
        let suite = "Sprig.CodexDefaultModel.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let settings = AppSettings(preferences: preferences)
        let codex = AIProfile(name: "Work Codex", model: "gpt-5.4", cliProvider: .codex,
                              cliPath: "~/tools/codex", cliEffort: .low)
        try await settings.saveAIProfile(codex)
        let reopened = AppSettings(preferences: preferences)
        XCTAssertEqual(reopened.ai.selectedProfile?.model, "gpt-5.4")

        reopened.useDefaultCodexModel(codex.id)

        let updated = try XCTUnwrap(AppSettings(preferences: preferences).ai.selectedProfile)
        XCTAssertEqual(updated.id, codex.id)
        XCTAssertEqual(updated.model, "")
        XCTAssertEqual(updated.cliPath, codex.cliPath)
        XCTAssertEqual(updated.cliEffort, codex.cliEffort)
    }

    @MainActor func testCLIProfilePersistsAlongsideHTTPProfile() async throws {
        let suite = "Sprig.AICLIProfiles.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let settings = AppSettings(preferences: preferences)
        let api = AIProfile(name: "API", baseURL: "https://fixture.invalid/v1", model: "fixture")
        try await settings.saveAIProfile(api)
        let cli = AIProfile(name: "Local Gemini", model: "gemini-3.1-pro-preview", cliProvider: .gemini,
                            cliPath: " ~/tools/gemini ", cliEffort: .medium)
        try await settings.saveAIProfile(cli)

        let reopened = AppSettings(preferences: preferences)
        XCTAssertEqual(reopened.ai.configuredProfiles.map(\.id), [api.id, cli.id])
        let selected = try XCTUnwrap(reopened.ai.selectedProfile?.cliConfiguration)
        XCTAssertEqual(selected.provider, .gemini)
        XCTAssertEqual(selected.path, "~/tools/gemini")
        XCTAssertEqual(selected.effort, .medium)
        reopened.selectAIProfile(api.id)
        XCTAssertNil(reopened.ai.selectedProfile?.cliConfiguration)
    }

    @MainActor func testLegacyConfigurationKeepsItsKeyAndSharedRulesAfterSwitching() async throws {
        let suite = "Sprig.AIProfiles.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        var legacy = AIConfiguration()
        legacy.baseURL = "https://fixture.invalid/v1/"
        legacy.model = "legacy-model"
        legacy.language = "English"
        legacy.exclusions = ".env\nprivate-source"
        legacy.modernTokenLimit = true
        preferences.set(try JSONEncoder().encode(legacy), forKey: "Sprig.aiConfiguration")

        let settings = AppSettings(preferences: preferences)
        let original = try XCTUnwrap(settings.ai.selectedProfile)
        let endpoint = try legacy.endpoint().absoluteString
        XCTAssertEqual(settings.ai.configuration(for: original), legacy)
        XCTAssertNil(original.credentialOwner(at: endpoint))

        let second = AIProfile(name: " Other account ", baseURL: endpoint, model: " other-model ")
        try await settings.saveAIProfile(second)
        XCTAssertEqual(settings.ai.selectedProfile?.id, second.id)
        let reopened = AppSettings(preferences: preferences)
        let selected = try XCTUnwrap(reopened.ai.selectedProfile)
        XCTAssertEqual(reopened.ai.profiles.count, 2)
        XCTAssertEqual(selected.name, "Other account")
        XCTAssertEqual(reopened.ai.configuration(for: selected).model, "other-model")
        XCTAssertEqual(reopened.ai.configuration(for: selected).exclusions, legacy.exclusions)
        XCTAssertEqual(reopened.ai.configuration(for: selected).language, legacy.language)
        XCTAssertEqual(selected.credentialOwner(at: endpoint), selected.id)
        XCTAssertEqual(original.credentialOwner(at: "https://another.invalid/v1/chat/completions"), original.id)

        reopened.selectAIProfile(original.id)
        XCTAssertEqual(AppSettings(preferences: preferences).ai.selectedProfile?.id, original.id)
    }

    @MainActor func testInvalidProfileCannotReplaceSavedConfiguration() async throws {
        let suite = "Sprig.AIProfiles.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let settings = AppSettings(preferences: preferences)
        let original = AIProfile(name: "Test", baseURL: "https://fixture.invalid/v1", model: "fixture")
        try await settings.saveAIProfile(original)
        var invalid = original
        invalid.baseURL = "http://fixture.invalid/v1"
        do {
            try await settings.saveAIProfile(invalid)
            XCTFail("Expected invalid endpoint to be rejected")
        } catch { }
        XCTAssertEqual(AppSettings(preferences: preferences).ai.selectedProfile?.baseURL, original.baseURL)
    }
}
