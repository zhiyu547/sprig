// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import Foundation
import Security
import CryptoKit
import GitCore

struct AIProfile: Codable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var baseURL = ""
    var model = ""
    var modernTokenLimit = false
    var legacyKeyEndpoint: String? = nil
    var cliProvider: AICLIProvider? = nil
    var cliPath: String? = nil
    var cliEffort: AICLIEffort? = nil

    var cliConfiguration: AICLIConfiguration? {
        cliProvider.map { AICLIConfiguration(provider: $0, path: cliPath ?? "", model: model, effort: cliEffort ?? .automatic) }
    }

    var configuration: AIConfiguration {
        var configuration = AIConfiguration()
        configuration.baseURL = baseURL
        configuration.model = model
        configuration.modernTokenLimit = modernTokenLimit
        return configuration
    }

    func credentialOwner(at endpoint: String) -> UUID? {
        // Only the migrated profile can use its original address-based Keychain item.
        legacyKeyEndpoint == endpoint ? nil : id
    }
}

struct AIProfiles: Codable {
    var profiles: [AIProfile] = []
    var selectedID: UUID?
    var language: String
    var exclusions: String

    init(legacy: AIConfiguration = AIConfiguration()) {
        language = legacy.language
        exclusions = legacy.exclusions
        if !legacy.baseURL.isEmpty || !legacy.model.isEmpty {
            let profile = AIProfile(name: "原有配置", baseURL: legacy.baseURL, model: legacy.model,
                                    modernTokenLimit: legacy.modernTokenLimit, legacyKeyEndpoint: (try? legacy.endpoint())?.absoluteString)
            profiles = [profile]
            selectedID = profile.id
        }
    }

    var selectedProfile: AIProfile? { profiles.first { $0.id == selectedID } ?? profiles.first }
    var configuredProfiles: [AIProfile] {
        profiles.filter { profile in
            if let cli = profile.cliConfiguration { return (try? cli.validate()) != nil }
            return !profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (try? profile.configuration.endpoint()) != nil
        }
    }

    func configuration(for profile: AIProfile) -> AIConfiguration {
        var configuration = profile.configuration
        configuration.language = language
        configuration.exclusions = exclusions
        return configuration
    }
}

@MainActor final class AppSettings: ObservableObject {
    @Published var ai: AIProfiles
    @Published var checkWhitespace: Bool
    @Published var checkTODO: Bool
    @Published var signOff: Bool
    @Published var authorOverride: String
    private let preferences: UserDefaults

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        let saved = preferences.data(forKey: "Sprig.aiProfiles").flatMap { try? JSONDecoder().decode(AIProfiles.self, from: $0) }
        let legacy = preferences.data(forKey: "Sprig.aiConfiguration").flatMap { try? JSONDecoder().decode(AIConfiguration.self, from: $0) }
        ai = saved ?? AIProfiles(legacy: legacy ?? AIConfiguration())
        checkWhitespace = preferences.object(forKey: "Sprig.checkWhitespace") as? Bool ?? true
        checkTODO = preferences.object(forKey: "Sprig.checkTODO") as? Bool ?? true
        signOff = preferences.bool(forKey: "Sprig.signOff")
        authorOverride = preferences.string(forKey: "Sprig.authorOverride") ?? ""
        if saved == nil && legacy != nil { saveAI() }
    }
    func save() {
        saveAI()
        preferences.set(checkWhitespace, forKey: "Sprig.checkWhitespace")
        preferences.set(checkTODO, forKey: "Sprig.checkTODO")
        preferences.set(signOff, forKey: "Sprig.signOff")
        preferences.set(authorOverride, forKey: "Sprig.authorOverride")
    }
    private func saveAI() {
        preferences.set(try? JSONEncoder().encode(ai), forKey: "Sprig.aiProfiles")
    }
    func selectAIProfile(_ id: UUID) {
        guard id != ai.selectedID, ai.profiles.contains(where: { $0.id == id }) else { return }
        ai.selectedID = id
        saveAI()
    }
    func useDefaultCodexModel(_ id: UUID) {
        guard let index = ai.profiles.firstIndex(where: { $0.id == id && $0.cliProvider == .codex }) else { return }
        ai.profiles[index].model = ""
        saveAI()
    }
    func saveAIProfile(_ draft: AIProfile, key: String? = nil) async throws {
        var profile = draft
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.baseURL = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.model = profile.model.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.cliPath = profile.cliPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.name.isEmpty else { throw GitError.message("请输入配置名称。") }
        if let cli = profile.cliConfiguration {
            try cli.validate()
        } else {
            guard !profile.model.isEmpty else { throw GitError.message("请输入 API 模型 ID。") }
            let endpoint = try profile.configuration.endpoint().absoluteString
            if let key { try await KeychainStore.save(key, profile: profile, endpoint: endpoint) }
        }
        if let index = ai.profiles.firstIndex(where: { $0.id == profile.id }) {
            ai.profiles[index] = profile
        } else { ai.profiles.append(profile) }
        ai.selectedID = profile.id
        saveAI()
    }
    func deleteAIProfile(_ id: UUID) async throws {
        guard let profile = ai.profiles.first(where: { $0.id == id }) else { return }
        if profile.cliProvider == nil || !profile.baseURL.isEmpty { try await KeychainStore.delete(profile: profile) }
        ai.profiles.removeAll { $0.id == id }
        if ai.selectedID == id { ai.selectedID = ai.profiles.first?.id }
        saveAI()
    }
    var commitOptions: CommitOptions { CommitOptions(signOff: signOff, author: authorOverride, checkWhitespace: checkWhitespace) }
}

enum KeychainStore {
    private static func query(owner: UUID?, endpoint: String?) -> [String: Any] {
        let service = "cn.gittool.native.ai" + (owner.map { "." + $0.uuidString } ?? "")
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        if let endpoint {
            query[kSecAttrAccount as String] = SHA256.hash(data: Data(endpoint.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        return query
    }
    static func read(profile: AIProfile, endpoint: String) async throws -> String {
        try await withDeadline(seconds: 20, message: "读取 API Key 超时。如有 macOS 钥匙串授权提示，请完成授权后重试；也可在设置中重新保存密钥。") {
            try readBlocking(owner: profile.credentialOwner(at: endpoint), endpoint: endpoint)
        }
    }
    private static func readBlocking(owner: UUID?, endpoint: String) throws -> String {
        var query = query(owner: owner, endpoint: endpoint); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = result as? Data else { throw GitError.message("无法读取钥匙串中的 API Key（\(status)）。") }
        return String(decoding: data, as: UTF8.self)
    }
    static func save(_ key: String, profile: AIProfile, endpoint: String) async throws {
        // Keychain can wait for securityd or an authorization dialog; never block AppKit.
        try await Task.detached { try saveBlocking(key, query: query(owner: profile.credentialOwner(at: endpoint), endpoint: endpoint)) }.value
    }
    static func delete(profile: AIProfile) async throws {
        try await Task.detached {
            try deleteBlocking(query(owner: profile.id, endpoint: nil))
            if let endpoint = profile.legacyKeyEndpoint { try deleteBlocking(query(owner: nil, endpoint: endpoint)) }
        }.value
    }
    private static func deleteBlocking(_ query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw GitError.message("无法移除 API Key（\(status)）。") }
    }
    private static func saveBlocking(_ key: String, query: [String: Any]) throws {
        if key.isEmpty { try deleteBlocking(query); return }
        let update = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query.merging(update) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw GitError.message("API Key 保存失败（\(status)），设置未完成。") }
    }
}
