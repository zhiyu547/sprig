// Copyright (c) 2026 zhiyu
// SPDX-License-Identifier: LicenseRef-Sprig-NC-SA-1.0

import Foundation

enum AICommitDiff {
    static func compact(_ sanitizedPatch: String, limit: Int) -> (patch: String, omittedLines: Int)? {
        guard sanitizedPatch.hasPrefix("diff --git ") else { return nil }
        let files = sanitizedPatch.components(separatedBy: "\ndiff --git ").enumerated().map { index, section in
            let lines = (index == 0 ? section : "diff --git " + section).components(separatedBy: "\n")
            let hunkStart = lines.firstIndex { $0.hasPrefix("@@ ") } ?? lines.endIndex
            let header = lines[..<hunkStart].filter {
                !$0.isEmpty && !$0.hasPrefix("index ") && !$0.hasPrefix("--- ") && !$0.hasPrefix("+++ ")
            }.joined(separator: "\n")
            let excerpts = lines[hunkStart...].filter {
                isChange($0) || $0.hasPrefix("@@ ") || $0.hasPrefix("\\ No newline")
            }
            let added = excerpts.lazy.filter { $0.hasPrefix("+") }.count
            let removed = excerpts.lazy.filter { $0.hasPrefix("-") }.count
            return (header: header + "\n改动行 +\(added) -\(removed)\n", excerpts: excerpts, changed: added + removed)
        }
        var remaining = limit - files.reduce(0) { $0 + $1.header.utf8.count }
        guard remaining >= 0 else { return nil }
        let allChangesFit = files.reduce(0) { total, file in
            total + file.excerpts.reduce(0) { $0 + $1.utf8.count + 1 }
        } <= remaining
        var filesToSample = files.lazy.filter { !$0.excerpts.isEmpty }.count
        var patch = "", omitted = 0
        for file in files {
            patch += file.header
            guard !file.excerpts.isEmpty else { continue }
            // shortcut: excerpts take each file's first changed lines, use the full diff for later hunks.
            var allowance = allChangesFit ? remaining : remaining / filesToSample
            var included = 0
            for line in file.excerpts {
                let bytes = line.utf8.count + 1
                guard bytes <= allowance else { break }
                patch += line + "\n"
                remaining -= bytes; allowance -= bytes
                if isChange(line) { included += 1 }
            }
            omitted += file.changed - included
            filesToSample -= 1
        }
        return (patch, omitted)
    }

    private static func isChange(_ line: String) -> Bool {
        line.hasPrefix("+") || line.hasPrefix("-")
    }
}
