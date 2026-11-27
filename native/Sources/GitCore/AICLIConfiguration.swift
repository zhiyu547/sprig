// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import Foundation

public enum AICLIProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case codex, claude, gemini

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .gemini: return "Gemini CLI"
        }
    }
    public var suggestedModels: [String] {
        switch self {
        case .codex: return ["gpt-5.4", "gpt-5.3-codex"]
        case .claude: return ["haiku", "sonnet", "opus"]
        case .gemini: return ["gemini-3.1-pro-preview", "gemini-3-flash-preview", "gemini-3.1-flash-lite", "gemini-2.5-flash"]
        }
    }
}

public enum AICLIEffort: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic, minimal, low, medium, high, xhigh, max

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .automatic: return "CLI 默认"
        case .minimal: return "最小"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        case .xhigh: return "极高"
        case .max: return "最大"
        }
    }
}

public struct AICLIConfiguration: Sendable {
    public let provider: AICLIProvider
    public var path: String
    public var model: String
    public var effort: AICLIEffort

    public init(provider: AICLIProvider, path: String = "", model: String = "", effort: AICLIEffort = .automatic) {
        self.provider = provider
        self.path = path; self.model = model; self.effort = effort
    }

    public var availableEfforts: [AICLIEffort] {
        switch provider {
        case .codex: return [.automatic, .minimal, .low, .medium, .high, .xhigh]
        case .claude: return [.automatic, .low, .medium, .high, .xhigh, .max]
        case .gemini:
            if model.hasPrefix("gemini-3-pro") { return [.automatic, .low, .high] }
            if model.hasPrefix("gemini-3.1-pro") || model.hasPrefix("gemini-2.5-") { return [.automatic, .low, .medium, .high] }
            if model.hasPrefix("gemini-3-flash") || model.hasPrefix("gemini-3.1-flash") || model.hasPrefix("gemini-3.5-flash") {
                return [.automatic, .minimal, .low, .medium, .high]
            }
            return [.automatic]
        }
    }

    public func validate() throws {
        guard model.isEmpty || model.range(of: #"\A[A-Za-z0-9][A-Za-z0-9._:/-]{0,127}\z"#, options: .regularExpression) != nil else {
            throw GitError.message("请输入有效的 CLI 模型 ID，或留空使用默认模型。")
        }
        guard availableEfforts.contains(effort) else {
            throw GitError.message("请选择此模型支持的思考强度。")
        }
        guard path.isEmpty || path.hasPrefix("/") || path.hasPrefix("~/"), !path.contains("\0") else {
            throw GitError.message("请输入 CLI 可执行文件的绝对路径，或留空自动检测。")
        }
    }

    public func executable(environment: [String: String] = ProcessInfo.processInfo.environment,
                           home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        try validate()
        if !path.isEmpty {
            let expanded = path.hasPrefix("~/") ? home.appendingPathComponent(String(path.dropFirst(2))).path : path
            let url = URL(fileURLWithPath: expanded).standardizedFileURL
            guard Self.isExecutable(url) else { throw GitError.message("此路径下没有可运行的 \(provider.title) 文件。") }
            return url
        }
        for directory in Self.searchDirectories(environment: environment, home: home) {
            let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(provider.rawValue)
            if Self.isExecutable(url) { return url }
        }
        throw GitError.message("没有检测到 \(provider.title)。请安装 CLI 或在配置中填写可执行文件路径。")
    }

    static func isExecutable(_ url: URL) -> Bool {
        let target = url.resolvingSymlinksInPath()
        return (try? target.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true && FileManager.default.isExecutableFile(atPath: target.path)
    }

    static func searchDirectories(environment: [String: String], home: URL) -> [String] {
        let nvm = home.appendingPathComponent(".nvm/versions/node", isDirectory: true)
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path)) ?? []
        let nvmBins = versions.sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            .map { nvm.appendingPathComponent($0).appendingPathComponent("bin").path }
        let userBins = [".local/bin", ".npm-global/bin", ".volta/bin", ".asdf/shims", ".local/share/mise/shims", ".bun/bin"]
            .map { home.appendingPathComponent($0).path }
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        return path + ["/opt/homebrew/bin", "/usr/local/bin"] + userBins + nvmBins + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    }
}
