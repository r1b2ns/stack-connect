import Foundation

/// Reads a unified diff of one file — GitHub's `patch` (hunks only), GitLab's
/// `diff` (hunks only) or a full `git diff` section (with `diff --git`,
/// `index`, `---` / `+++` headers, which are skipped) — into hunks of lines
/// with their old / new line numbers.
enum CodeUnifiedDiffParser {

    /// The hunks of `patch`; a "Binary files … differ" section is
    /// `CodeDiff.binary`. Lines before the first hunk header are skipped; a
    /// "\ No newline at end of file" marker is dropped.
    static func parse(_ patch: String) -> CodeDiff {
        var hunks: [CodeDiffHunk] = []
        var current: CodeDiffHunk?
        var oldLine = 0
        var newLine = 0
        var sawBinaryMarker = false

        func close() {
            if let hunk = current { hunks.append(hunk) }
            current = nil
        }

        var rawLines = patch.components(separatedBy: "\n")
        // A trailing line break leaves an empty last element, not a line.
        if rawLines.last == "" { rawLines.removeLast() }

        for rawLine in rawLines {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            if line.hasPrefix("@@") {
                close()
                guard let header = parseHeader(line) else { continue }
                current = CodeDiffHunk(oldStart: header.oldStart, oldCount: header.oldCount,
                                       newStart: header.newStart, newCount: header.newCount,
                                       section: header.section, lines: [])
                oldLine = header.oldStart
                newLine = header.newStart
                continue
            }
            guard current != nil else {
                if line.hasPrefix("Binary files ") || line == "GIT binary patch" { sawBinaryMarker = true }
                continue
            }
            if line.hasPrefix("diff --git ") {
                // The next file of a multi-file diff: this parser reads one.
                close()
                break
            }
            guard let marker = line.first else {
                // An empty line inside a hunk: a blank context line whose
                // leading space was trimmed (some proxies and editors do).
                current?.lines.append(CodeDiffLine(kind: .context, oldNumber: oldLine, newNumber: newLine, text: ""))
                oldLine += 1
                newLine += 1
                continue
            }
            let text = String(line.dropFirst())
            switch marker {
            case "+":
                current?.lines.append(CodeDiffLine(kind: .added, oldNumber: nil, newNumber: newLine, text: text))
                newLine += 1
            case "-":
                current?.lines.append(CodeDiffLine(kind: .removed, oldNumber: oldLine, newNumber: nil, text: text))
                oldLine += 1
            case " ":
                current?.lines.append(CodeDiffLine(kind: .context, oldNumber: oldLine, newNumber: newLine, text: text))
                oldLine += 1
                newLine += 1
            default:
                // "\ No newline at end of file" and anything unknown.
                continue
            }
        }
        close()
        if hunks.isEmpty && sawBinaryMarker { return .binary }
        return CodeDiff(hunks: hunks)
    }

    /// Lines added and removed in `patch` (GitLab sends no counts), headers
    /// left out.
    static func lineCounts(_ patch: String) -> (additions: Int, deletions: Int) {
        let diff = parse(patch)
        return (diff.additions, diff.deletions)
    }

    struct Header: Equatable {
        let oldStart: Int
        let oldCount: Int
        let newStart: Int
        let newCount: Int
        let section: String?
    }

    /// "@@ -41,12 +41,20 @@ struct X" → 41, 12, 41, 20, "struct X". A
    /// missing count is 1 ("@@ -3 +3 @@").
    static func parseHeader(_ line: String) -> Header? {
        guard line.hasPrefix("@@ ") else { return nil }
        let afterOpen = line.dropFirst(3)
        guard let close = afterOpen.range(of: " @@") else { return nil }
        let ranges = afterOpen[afterOpen.startIndex..<close.lowerBound].split(separator: " ")
        guard ranges.count == 2, ranges[0].hasPrefix("-"), ranges[1].hasPrefix("+"),
              let old = range(ranges[0].dropFirst()), let new = range(ranges[1].dropFirst()) else { return nil }
        let rest = afterOpen[close.upperBound...].trimmingCharacters(in: .whitespaces)
        return Header(oldStart: old.start, oldCount: old.count, newStart: new.start, newCount: new.count,
                      section: rest.isEmpty ? nil : rest)
    }

    private static func range(_ text: Substring) -> (start: Int, count: Int)? {
        let parts = text.split(separator: ",", omittingEmptySubsequences: false)
        guard let start = parts.first.flatMap({ Int($0) }) else { return nil }
        guard parts.count > 1 else { return (start, 1) }
        guard parts.count == 2, let count = Int(parts[1]) else { return nil }
        return (start, count)
    }
}
