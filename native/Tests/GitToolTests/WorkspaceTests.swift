// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import XCTest
import AppKit
import SwiftUI
@testable import GitTool
@testable import GitCore

final class WorkspaceTests: XCTestCase {
    @MainActor func testSelectionLoadingAndNoticesDoNotMoveWorkspace() async throws {
        _ = NSApplication.shared
        let store = RepositoryStore(), root = URL(fileURLWithPath: "/tmp/sprig-layout-fixture")
        store.snapshot = try StatusParser.parse(Data("? short.txt\0? very-long-file-name-for-layout-regression.txt\0".utf8), root: root, gitDirectory: root, commonDirectory: root)
        store.selectedPath = "short.txt"
        store.preview = DiffPreview(file: store.selected!, scope: .working, document: .addedText("short\n", path: "short.txt"))
        let window = WorkspaceWindow(store: store); window.isReleasedWhenClosed = false
        defer { window.close(); store.stop() }
        window.setContentSize(NSSize(width: 1000, height: 720))
        func settle() async throws { try await Task.sleep(nanoseconds: 80_000_000); window.contentView?.layoutSubtreeIfNeeded() }
        func findSplit(_ view: NSView) -> NSSplitView? {
            if let split = view as? NSSplitView { return split }
            return view.subviews.compactMap { findSplit($0) }.first
        }
        func findCommitSplit(_ view: NSView) -> NSSplitView? {
            if let split = view as? NSSplitView, !split.isVertical { return split }
            return view.subviews.compactMap { findCommitSplit($0) }.first
        }
        try await settle()
        let split = try XCTUnwrap(findSplit(try XCTUnwrap(window.contentView)))
        let commitSplit = try XCTUnwrap(findCommitSplit(split))
        let editorHeight = commitSplit.subviews[1].frame.height
        let windowFrame = window.frame, splitFrame = split.convert(split.bounds, to: nil), sidebarWidth = split.subviews[0].frame.width
        func unchanged() {
            XCTAssertEqual(window.frame, windowFrame)
            XCTAssertEqual(split.convert(split.bounds, to: nil), splitFrame)
            XCTAssertEqual(split.subviews[0].frame.width, sidebarWidth, accuracy: 0.5)
            XCTAssertEqual(commitSplit.subviews[1].frame.height, editorHeight, accuracy: 0.5)
        }
        store.notice = "已暂存 1 个文件"; try await settle(); unchanged()
        store.notice = nil; store.loadingDiff = true; store.selectedPath = "very-long-file-name-for-layout-regression.txt"
        try await settle(); unchanged()
        store.preview = DiffPreview(file: store.selected!, scope: .working, document: .addedText(String(repeating: "long code ", count: 1000), path: store.selectedPath!))
        store.loadingDiff = false; store.commitMessage = String(repeating: "详细提交说明\n", count: 100)
        try await settle(); unchanged()
        store.error = String(repeating: "接口等待失败，请重试。", count: 40); try await settle(); unchanged()
        store.error = nil; store.preview = DiffPreview(file: store.selected!, scope: .working, document: .notice("二进制文件", path: store.selectedPath!)); try await settle(); unchanged()
        window.setContentSize(NSSize(width: 940, height: 680))
        try await settle()
        XCTAssertEqual(window.contentView?.bounds.width ?? 0, 940, accuracy: 0.5)
        XCTAssertEqual(window.contentView?.bounds.height ?? 0, 680, accuracy: 0.5)
    }
    @MainActor func testCommitPanelHeightPersistsAndRecoversAfterWindowShrink() throws {
        _ = NSApplication.shared
        let suite = "Sprig.CommitSplitTests." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        typealias Split = VerticalWorkspaceSplitView<Text, Text>
        let key = VerticalSplitLayout.commit.preferenceKey
        let split = Split(top: Text("Files"), bottom: Text("Draft"), layout: .commit, preferences: preferences)
        split.setFrameSize(NSSize(width: 340, height: 700))
        XCTAssertEqual(split.bottom.frame.height, 320, accuracy: 0.5)

        // AppKit applies the same divider movement for a drag; bottom height is saved.
        split.setPosition(700 - split.dividerThickness - 390, ofDividerAt: 0)
        XCTAssertEqual(split.bottom.frame.height, 390, accuracy: 0.5)
        XCTAssertEqual(preferences.double(forKey: key), 390, accuracy: 0.5)

        split.setFrameSize(NSSize(width: 280, height: 500))
        XCTAssertGreaterThanOrEqual(split.top.frame.height, 200)
        XCTAssertGreaterThanOrEqual(split.bottom.frame.height, 260)
        XCTAssertEqual(split.top.frame.height + split.bottom.frame.height + split.dividerThickness, 500, accuracy: 0.5)
        XCTAssertEqual(preferences.double(forKey: key), 390, accuracy: 0.5)
        split.setFrameSize(NSSize(width: 340, height: 700))
        XCTAssertEqual(split.bottom.frame.height, 390, accuracy: 0.5)

        let reopened = Split(top: Text("Files"), bottom: Text("Draft"), layout: .commit, preferences: preferences)
        reopened.setFrameSize(NSSize(width: 340, height: 700))
        XCTAssertEqual(reopened.bottom.frame.height, 390, accuracy: 0.5)
        reopened.resetHeight()
        XCTAssertEqual(reopened.bottom.frame.height, 320, accuracy: 0.5)
        XCTAssertEqual(preferences.double(forKey: key), 320, accuracy: 0.5)
    }

    @MainActor func testHistoryMessageHeightPersistsWithoutUsingCommitPanelPreference() throws {
        _ = NSApplication.shared
        let suite = "Sprig.HistorySplitTests.\(UUID())"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let layout = VerticalSplitLayout.history
        let commitKey = VerticalSplitLayout.commit.preferenceKey
        preferences.set(387, forKey: commitKey)
        let split = VerticalWorkspaceSplitView(top: Text("Message"), bottom: Text("Diff"), layout: layout, preferences: preferences)
        let size = NSSize(width: 800, height: 600)
        split.setFrameSize(size)
        XCTAssertEqual(split.top.frame.height, layout.defaultHeight, accuracy: 0.5)

        split.setPosition(310, ofDividerAt: 0)
        XCTAssertEqual(preferences.double(forKey: layout.preferenceKey), 310, accuracy: 0.5)
        split.setFrameSize(NSSize(width: 700, height: 330))
        XCTAssertGreaterThanOrEqual(split.bottom.frame.height, layout.minimumBottomHeight)
        XCTAssertEqual(preferences.double(forKey: layout.preferenceKey), 310, accuracy: 0.5)
        split.setFrameSize(size)
        XCTAssertEqual(split.top.frame.height, 310, accuracy: 0.5)

        let reopened = VerticalWorkspaceSplitView(top: Text("Other message"), bottom: Text("Diff"), layout: layout, preferences: preferences)
        reopened.setFrameSize(size)
        XCTAssertEqual(reopened.top.frame.height, 310, accuracy: 0.5)
        reopened.resetHeight()
        XCTAssertEqual(reopened.top.frame.height, layout.defaultHeight, accuracy: 0.5)
        XCTAssertEqual(preferences.double(forKey: commitKey), 387, accuracy: 0.5)
    }
    @MainActor func testHistoryDetailsHasADividerForLongCommitMessages() async throws {
        _ = NSApplication.shared
        let store = RepositoryStore()
        store.selectedCommit = GitCommit(oid: "0123456789abcdef", parents: ["023456789abcdef"], author: "Author",
                                         date: "2026-11-24T10:00:00", subject: "Long commit",
                                         body: String(repeating: "Detailed commit body.\n", count: 80), decorations: "")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: HistoryDetails(store: store))
        content.sizingOptions = []
        window.contentView = content
        defer { window.close(); store.stop() }
        try await Task.sleep(nanoseconds: 80_000_000)
        content.layoutSubtreeIfNeeded()

        func findDivider(_ view: NSView) -> NSSplitView? {
            if let split = view as? NSSplitView, !split.isVertical { return split }
            return view.subviews.lazy.compactMap { findDivider($0) }.first
        }
        let split = try XCTUnwrap(findDivider(content))
        XCTAssertEqual(split.subviews.count, 2)
        XCTAssertGreaterThan(split.maxPossiblePositionOfDivider(at: 0), split.minPossiblePositionOfDivider(at: 0))
    }
    @MainActor func testCancelRestoresControlsAndPreservesDraftImmediately() {
        let store = RepositoryStore(); store.commitMessage = "existing draft"
        store.busy = true; store.aiStartedAt = Date(); let oldID = store.aiRequestID
        store.operationTask = Task { try? await Task.sleep(nanoseconds: 10_000_000_000) }
        store.cancelAI()
        XCTAssertFalse(store.busy); XCTAssertNil(store.aiStartedAt); XCTAssertNil(store.operationTask)
        XCTAssertNotEqual(store.aiRequestID, oldID); XCTAssertEqual(store.commitMessage, "existing draft")
        XCTAssertNil(store.sheet)
    }
    @MainActor func testAIPreparationOffersCompactCommitPreviewAndFullReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sprig-ai-preview-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = RepositoryStore()
        defer { store.stop(); try? FileManager.default.removeItem(at: root) }
        let initial = try await CommandRunner().run(["init", "-b", "main"], at: root)
        XCTAssertEqual(initial.code, 0, initial.error)
        try Data(String(repeating: "text for a large staged change\n", count: 3000).utf8).write(to: root.appendingPathComponent("module.txt"))
        let repo = try await GitRepository.open(root)
        try await repo.checked(["add", "--", "module.txt"])
        store.repository = repo
        store.settings.ai.profiles = [AIProfile(name: "Fixture", baseURL: "https://fixture.invalid/v1", model: "fixture")]

        for intent in [AIIntent.commit, .review] {
            store.sheet = nil
            store.prepareAI(intent)
            let deadline = Date().addingTimeInterval(4)
            while store.busy && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
            guard case let .aiConfirm(full, compact, actualIntent)? = store.sheet?.kind else {
                return XCTFail(store.error ?? "Expected an AI input confirmation")
            }
            XCTAssertEqual(actualIntent, intent)
            XCTAssertGreaterThan(full.patch.utf8.count, AIContext.compactCommitBytes)
            if intent == .commit {
                XCTAssertEqual(compact?.batches.count, 1)
                XCTAssertGreaterThan(compact?.omittedChangedLines ?? 0, 0)
            } else { XCTAssertNil(compact) }
        }
    }

    @MainActor func testCLIProfileGeneratesFromTheConfirmedStagedSnapshot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sprig-cli-preview-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let store = RepositoryStore()
        defer { store.stop(); try? FileManager.default.removeItem(at: root) }
        let initial = try await CommandRunner().run(["init", "-b", "main"], at: root)
        XCTAssertEqual(initial.code, 0, initial.error)
        try Data("visible-staged-change\n".utf8).write(to: root.appendingPathComponent("module.txt"))
        try Data("excluded-fixture-content\n".utf8).write(to: root.appendingPathComponent(".env"))
        let repo = try await GitRepository.open(root)
        try await repo.checked(["add", "--", "module.txt", ".env"])
        store.repository = repo

        let executable = root.appendingPathComponent("claude-test")
        let script = #"""
        #!/bin/sh
        set -eu
        input=$(/bin/cat)
        printf '%s\n' "$input" | /usr/bin/grep -Fq visible-staged-change
        ! printf '%s\n' "$input" | /usr/bin/grep -Fq excluded-fixture-content
        printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"feat: add module"}'
        """#
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let profile = AIProfile(name: "Local CLI", cliProvider: .claude, cliPath: executable.path)
        store.settings.ai.profiles = [profile]
        store.settings.ai.selectedID = profile.id
        store.settings.ai.exclusions = ".env"
        func settle() async throws {
            let deadline = Date().addingTimeInterval(5)
            while store.busy && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        }

        store.prepareAI(.commit)
        try await settle()
        guard case let .aiConfirm(_, compact?, intent)? = store.sheet?.kind else {
            return XCTFail(store.error ?? "Expected an AI input confirmation")
        }
        store.generateAI(compact, intent: intent, profile: profile, cliExecutable: executable)
        try await settle()
        guard case let .aiResult(_, result, .commit)? = store.sheet?.kind else {
            return XCTFail(store.error ?? "Expected the CLI result")
        }
        XCTAssertEqual(result.text, "feat: add module")
        XCTAssertEqual(result.requests.count, 1)
    }
}
