import Foundation

/// The last lines of a CI log, as the run detail shows them (plan `today.md`
/// §6.3): timestamps, ANSI colours, GitLab section markers and the
/// GitHub / Azure DevOps `##[group]` lines removed, `##[error]` markers
/// stripped to their message. Pure; the excerpt is never stored.
enum CodeHostLogExcerpt {

    /// How many lines an excerpt keeps.
    static let lineCount = 20
    /// Longer lines are cut (minified output, a base64 blob).
    static let maxLineLength = 400

    /// The last `lines` meaningful lines of `log`, or `nil` when none is
    /// left.
    static func tail(of log: String, lines: Int = lineCount) -> String? {
        tail(ofLines: log.components(separatedBy: "\n"), lines: lines)
    }

    /// `tail(of:)` over a log already split in lines (Azure DevOps answers a
    /// JSON array of lines).
    static func tail<Lines: Sequence>(ofLines rawLines: Lines, lines: Int = lineCount) -> String? where Lines.Element == String {
        var kept: [String] = []
        for raw in rawLines {
            guard let line = clean(raw) else { continue }
            kept.append(line)
        }
        let tail = kept.suffix(max(0, lines))
        return tail.isEmpty ? nil : tail.joined(separator: "\n")
    }

    /// The UTF-8 text of a log download (invalid bytes replaced: the cut at
    /// the start can split a character).
    static func text(from data: Data) -> String {
        String(decoding: data, as: UTF8.self)
    }

    /// One line cleaned, or `nil` when nothing worth showing is left.
    static func clean(_ raw: String) -> String? {
        var line = raw
        // A carriage return rewrites the line (progress output, GitLab
        // section markers): keep what was written last.
        if let lastReturn = line.lastIndex(of: "\r") {
            let after = line[line.index(after: lastReturn)...]
            line = after.trimmingCharacters(in: .whitespaces).isEmpty ? String(line[..<lastReturn]) : String(after)
        }
        line = line.replacingOccurrences(of: #"\x{1B}\[[0-9;?]*[A-Za-z]"#, with: "", options: .regularExpression)
        line = line.replacingOccurrences(of: #"section_(start|end):[0-9]+:[A-Za-z0-9_\-\[\]=,.]*"#, with: "", options: .regularExpression)
        line = line.replacingOccurrences(of: #"^﻿?[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?Z ?"#, with: "", options: .regularExpression)
        if line.hasPrefix("##[group]") || line.hasPrefix("##[endgroup]") || line.hasPrefix("##[section]") {
            return nil
        }
        for marker in ["##[error]", "##[warning]", "##[command]", "##[debug]", "##[notice]"] where line.hasPrefix(marker) {
            line = String(line.dropFirst(marker.count))
        }
        line = line.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }
        if line.count > maxLineLength {
            line = String(line.prefix(maxLineLength)) + "…"
        }
        return line
    }
}
