import Foundation

/// One row of the diff viewer: a hunk header or a code line, ready to draw
/// (tabs expanded, very long lines cut), so the view never re-parses.
struct CodeDiffRow: Identifiable, Hashable, Sendable {

    enum Kind: Hashable, Sendable {
        case hunk
        case context
        case added
        case removed
    }

    /// The row's position in the whole file's diff (stable when "Only
    /// Changes" hides the context lines).
    let id: Int
    let kind: Kind
    /// Before the commit; `nil` for an added line and a hunk header.
    let oldNumber: Int?
    /// After the commit; `nil` for a removed line. A hunk header's first
    /// new line.
    let newNumber: Int?
    /// The code (or the "@@ … @@" header).
    let text: String

    /// The number VoiceOver reads: the new one, the old one for a removed
    /// line.
    var number: Int { newNumber ?? oldNumber ?? 0 }

    var isChange: Bool { kind == .added || kind == .removed }
}

/// A file's diff as rows, built once per file off the main actor: every
/// row, the rows "Only Changes" keeps (hunk headers and changed lines), and
/// what the view needs to size the columns without measuring each line.
struct CodeDiffRows: Hashable, Sendable {

    /// A line is cut after this many characters (minified files), with "…".
    static let maxColumns = 1_000
    /// A tab is shown as this many spaces.
    static let tabWidth = 4

    let all: [CodeDiffRow]
    let changes: [CodeDiffRow]
    let additions: Int
    let deletions: Int
    /// The longest row's length, in characters.
    let widestColumns: Int
    /// The digits of the largest line number (the gutters' width).
    let numberDigits: Int

    init(_ diff: CodeDiff) {
        var all: [CodeDiffRow] = []
        all.reserveCapacity(diff.hunks.reduce(0) { $0 + $1.lines.count + 1 })
        var additions = 0
        var deletions = 0
        var widest = 0
        var largestNumber = 0
        for hunk in diff.hunks {
            let header = hunk.header
            all.append(CodeDiffRow(id: all.count, kind: .hunk, oldNumber: nil, newNumber: hunk.newStart, text: header))
            widest = max(widest, header.count)
            for line in hunk.lines {
                let kind: CodeDiffRow.Kind
                switch line.kind {
                case .context: kind = .context
                case .added:
                    kind = .added
                    additions += 1
                case .removed:
                    kind = .removed
                    deletions += 1
                }
                let text = Self.displayText(line.text)
                widest = max(widest, text.count)
                largestNumber = max(largestNumber, line.oldNumber ?? 0, line.newNumber ?? 0)
                all.append(CodeDiffRow(id: all.count, kind: kind, oldNumber: line.oldNumber, newNumber: line.newNumber, text: text))
            }
        }
        self.all = all
        self.changes = all.filter { $0.kind != .context }
        self.additions = additions
        self.deletions = deletions
        self.widestColumns = widest
        self.numberDigits = max(2, String(largestNumber).count)
    }

    /// Tabs expanded, trailing carriage return dropped, cut at `maxColumns`.
    static func displayText(_ raw: String) -> String {
        var text = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        if text.contains("\t") {
            text = text.replacingOccurrences(of: "\t", with: String(repeating: " ", count: tabWidth))
        }
        if text.count > maxColumns {
            text = String(text.prefix(maxColumns)) + "…"
        }
        return text
    }
}

/// What the diff viewer shows for one file.
enum CodeFileDiffContent: Hashable, Sendable {
    case lines(CodeDiffRows)
    /// No text to compare (an image, an archive).
    case binary
    /// Over the app's cap or left out by the host.
    case tooLarge
    /// No changed line: a rename alone, an empty file, a permission change.
    case noChanges

    init(_ diff: CodeDiff) {
        if diff.isBinary {
            self = .binary
        } else if diff.isTooLarge {
            self = .tooLarge
        } else if diff.isEmpty {
            self = .noChanges
        } else {
            self = .lines(CodeDiffRows(diff))
        }
    }
}
