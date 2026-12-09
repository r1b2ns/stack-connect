import Foundation

// MARK: - Annotation

/// What sits under a diff line of a pull request: a conversation thread (with
/// its replies) or a pending comment of this device.
enum CodeReviewAnnotation: Identifiable, Hashable {
    case thread(CodeReviewThread)
    case pending(CodeReviewDraftComment)

    var id: String {
        switch self {
        case .thread(let thread):   return "thread|\(thread.id)"
        case .pending(let comment): return "pending|\(comment.id)"
        }
    }
}

// MARK: - Placement

/// Where a file's threads and pending comments go in its diff: under the row
/// of their line (`byRow`, by `CodeDiffRow.id`), or, when that line isn't in
/// the diff (outdated threads, a line outside the hunks), at the top under
/// "Comments Outside the Diff" (`outside`). Threads come before pending
/// comments on a row, each in their own order (threads oldest first,
/// pending comments by line then creation).
struct CodeReviewFileAnnotations: Hashable {
    private(set) var byRow: [Int: [CodeReviewAnnotation]] = [:]
    private(set) var outside: [CodeReviewAnnotation] = []

    static let empty = CodeReviewFileAnnotations()

    var isEmpty: Bool { byRow.isEmpty && outside.isEmpty }

    /// The rows with something under them ("Only Changes" keeps them).
    var annotatedRowIds: Set<Int> { Set(byRow.keys) }

    func annotations(under row: CodeDiffRow) -> [CodeReviewAnnotation] {
        byRow[row.id] ?? []
    }

    /// The line threads of `path` among `threads` and the pending comments
    /// `pending` (of any file), placed on `rows` (every row of the file's
    /// diff; empty when the diff has no lines).
    static func make(path: String, rows: [CodeDiffRow], threads: [CodeReviewThread],
                     pending: [CodeReviewDraftComment]) -> CodeReviewFileAnnotations {
        var rowByLine: [LineKey: Int] = [:]
        for row in rows {
            switch row.kind {
            case .hunk:
                continue
            case .removed:
                if let old = row.oldNumber, rowByLine[.old(old)] == nil { rowByLine[.old(old)] = row.id }
            case .added, .context:
                if let new = row.newNumber, rowByLine[.new(new)] == nil { rowByLine[.new(new)] = row.id }
            }
        }
        var result = CodeReviewFileAnnotations()
        func place(_ annotation: CodeReviewAnnotation, at position: CodeReviewLinePosition, outdated: Bool) {
            if !outdated, let key = LineKey(position), let rowId = rowByLine[key] {
                result.byRow[rowId, default: []].append(annotation)
            } else {
                result.outside.append(annotation)
            }
        }
        for thread in threads where thread.kind == .line {
            guard let position = thread.position, position.path == path else { continue }
            place(.thread(thread), at: position, outdated: thread.isOutdated)
        }
        let comments = pending.filter { $0.position.path == path }
            .sorted { ($0.position.line ?? 0, $0.createdAt) < ($1.position.line ?? 0, $1.createdAt) }
        for comment in comments {
            place(.pending(comment), at: comment.position, outdated: false)
        }
        return result
    }

    /// What "Only Changes" draws: hunk headers, changed lines and the
    /// unchanged lines that carry a comment (never hidden with it).
    func visibleRows(of rows: CodeDiffRows, onlyChanges: Bool) -> [CodeDiffRow] {
        guard onlyChanges else { return rows.all }
        guard !byRow.isEmpty else { return rows.changes }
        return rows.all.filter { $0.kind != .context || byRow[$0.id] != nil }
    }

    /// A line on its side: the number of a removed line before the change,
    /// of an added or unchanged one after it.
    private enum LineKey: Hashable {
        case old(Int)
        case new(Int)

        init?(_ position: CodeReviewLinePosition) {
            switch position.side {
            case .old:
                guard let line = position.oldLine else { return nil }
                self = .old(line)
            case .new:
                guard let line = position.newLine else { return nil }
                self = .new(line)
            }
        }
    }
}

// MARK: - Line positions of rows

extension CodeReviewLinePosition {

    /// The position of a diff row of `file` (`init?(line:file:)`); `nil`
    /// for a hunk header.
    init?(row: CodeDiffRow, file: CodeFileChange) {
        let kind: CodeDiffLine.Kind
        switch row.kind {
        case .hunk:    return nil
        case .added:   kind = .added
        case .removed: kind = .removed
        case .context: kind = .context
        }
        self.init(line: CodeDiffLine(kind: kind, oldNumber: row.oldNumber, newNumber: row.newNumber, text: row.text), file: file)
    }
}
