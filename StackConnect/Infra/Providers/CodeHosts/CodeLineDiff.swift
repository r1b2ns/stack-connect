import Foundation

/// A line diff computed on device, for Azure DevOps, which serves a commit's
/// file contents but no patch: Myers' O((N+M)·D) algorithm on the lines
/// left once the common head and tail are set aside, in hunks with
/// `contextLines` of context like `git diff`.
///
/// Bounded: a file over `maxBytes` or `maxLines` is `CodeDiff.tooLarge`,
/// binary content (a NUL byte, or not UTF-8) is `CodeDiff.binary`, and past
/// `maxEditDistance` edits the changed middle is shown as removed then added
/// (still a correct diff, just not the shortest).
enum CodeLineDiff {

    /// The most bytes of one side diffed.
    static let maxBytes = 1_048_576
    /// The most lines of one side diffed.
    static let maxLines = 10_000
    /// The most edits searched for; memory grows with its square.
    static let maxEditDistance = 1_000
    static let contextLines = 3

    // MARK: - Contents

    /// The diff from `old` to `new` (`nil` for a side that doesn't exist:
    /// an added or deleted file).
    static func diff(old: Data?, new: Data?, context: Int = contextLines) -> CodeDiff {
        if (old?.count ?? 0) > maxBytes || (new?.count ?? 0) > maxBytes { return .tooLarge }
        if [old, new].compactMap({ $0 }).contains(where: isBinary) { return .binary }
        guard let oldText = text(old), let newText = text(new) else { return .binary }
        return diff(old: oldText, new: newText, context: context)
    }

    /// The diff from `old` to `new`, already decoded.
    static func diff(old: String, new: String, context: Int = contextLines) -> CodeDiff {
        let oldLines = lines(of: old)
        let newLines = lines(of: new)
        if oldLines.count > maxLines || newLines.count > maxLines { return .tooLarge }
        let edits = editScript(oldLines, newLines)
        return CodeDiff(hunks: hunks(edits, old: oldLines, new: newLines, context: context))
    }

    /// A NUL byte in the first 8 000 bytes (git's own test).
    static func isBinary(_ data: Data) -> Bool {
        data.prefix(8_000).contains(0)
    }

    private static func text(_ data: Data?) -> String? {
        guard let data else { return "" }
        if let text = String(data: data, encoding: .utf8) {
            return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        }
        return nil
    }

    /// The lines of `text`, without their breaks ("\n" or "\r\n"); a final
    /// line break doesn't make an empty last line.
    static func lines(of text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    // MARK: - Edit script

    enum Edit: Equatable {
        /// The same line: index in old, index in new.
        case equal(Int, Int)
        /// A line of old removed.
        case delete(Int)
        /// A line of new added.
        case insert(Int)
    }

    /// The edits turning `old` into `new`, in order.
    static func editScript(_ old: [String], _ new: [String], maxEditDistance: Int = maxEditDistance) -> [Edit] {
        // Lines as integers: comparisons stay cheap.
        var ids: [String: Int] = [:]
        let a = old.map { line -> Int in
            if let id = ids[line] { return id }
            let id = ids.count
            ids[line] = id
            return id
        }
        let b = new.map { line -> Int in
            if let id = ids[line] { return id }
            let id = ids.count
            ids[line] = id
            return id
        }

        var prefix = 0
        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix && suffix < b.count - prefix
                && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

        var edits: [Edit] = (0..<prefix).map { .equal($0, $0) }
        let middleA = Array(a[prefix..<(a.count - suffix)])
        let middleB = Array(b[prefix..<(b.count - suffix)])
        let middle = myers(middleA, middleB, maxD: maxEditDistance)
            ?? (middleA.indices.map { Edit.delete($0) } + middleB.indices.map { Edit.insert($0) })
        for edit in middle {
            switch edit {
            case let .equal(x, y): edits.append(.equal(x + prefix, y + prefix))
            case let .delete(x):   edits.append(.delete(x + prefix))
            case let .insert(y):   edits.append(.insert(y + prefix))
            }
        }
        for offset in 0..<suffix {
            edits.append(.equal(a.count - suffix + offset, b.count - suffix + offset))
        }
        return edits
    }

    /// Myers' greedy shortest edit script, or `nil` past `maxD` edits.
    private static func myers(_ a: [Int], _ b: [Int], maxD: Int) -> [Edit]? {
        let n = a.count
        let m = b.count
        if n == 0 { return b.indices.map { .insert($0) } }
        if m == 0 { return a.indices.map { .delete($0) } }
        let limit = min(n + m, maxD)
        let offset = limit + 1
        var v = [Int](repeating: 0, count: 2 * offset + 1)
        // trace[d]: v over k in -(d+1)...(d+1) before step d.
        var trace: [[Int]] = []
        trace.reserveCapacity(limit + 1)

        for d in 0...limit {
            trace.append(Array(v[(offset - d - 1)...(offset + d + 1)]))
            var k = -d
            while k <= d {
                var x: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    x = v[offset + k + 1]
                } else {
                    x = v[offset + k - 1] + 1
                }
                var y = x - k
                while x < n && y < m && a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[offset + k] = x
                if x >= n && y >= m {
                    return backtrack(trace: trace, n: n, m: m)
                }
                k += 2
            }
        }
        return nil
    }

    private static func backtrack(trace: [[Int]], n: Int, m: Int) -> [Edit] {
        var edits: [Edit] = []
        var x = n
        var y = m
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let v = trace[d]
            func value(_ k: Int) -> Int { v[k + d + 1] }
            let k = x - y
            let previousK = (k == -d || (k != d && value(k - 1) < value(k + 1))) ? k + 1 : k - 1
            let previousX = value(previousK)
            let previousY = previousX - previousK
            while x > previousX && y > previousY {
                edits.append(.equal(x - 1, y - 1))
                x -= 1
                y -= 1
            }
            if d > 0 {
                if x == previousX {
                    edits.append(.insert(y - 1))
                } else {
                    edits.append(.delete(x - 1))
                }
            }
            x = previousX
            y = previousY
        }
        return edits.reversed()
    }

    // MARK: - Hunks

    /// The changes of `edits` with `context` lines around them, merged when
    /// their contexts touch.
    static func hunks(_ edits: [Edit], old: [String], new: [String], context: Int) -> [CodeDiffHunk] {
        // Every line with its numbers (1-based).
        let lines: [CodeDiffLine] = edits.map { edit in
            switch edit {
            case let .equal(x, y): return CodeDiffLine(kind: .context, oldNumber: x + 1, newNumber: y + 1, text: new[y])
            case let .delete(x):   return CodeDiffLine(kind: .removed, oldNumber: x + 1, newNumber: nil, text: old[x])
            case let .insert(y):   return CodeDiffLine(kind: .added, oldNumber: nil, newNumber: y + 1, text: new[y])
            }
        }
        let changed = lines.indices.filter { lines[$0].kind != .context }
        guard let first = changed.first else { return [] }

        // Ranges of `lines` to show.
        var ranges: [ClosedRange<Int>] = []
        var start = max(0, first - context)
        var end = min(lines.count - 1, first + context)
        for index in changed.dropFirst() {
            if index - context <= end + 1 {
                end = min(lines.count - 1, index + context)
            } else {
                ranges.append(start...end)
                start = max(0, index - context)
                end = min(lines.count - 1, index + context)
            }
        }
        ranges.append(start...end)

        // Lines of each side before index i.
        var oldPrefix = [0]
        var newPrefix = [0]
        oldPrefix.reserveCapacity(lines.count + 1)
        newPrefix.reserveCapacity(lines.count + 1)
        for line in lines {
            oldPrefix.append(oldPrefix[oldPrefix.count - 1] + (line.oldNumber == nil ? 0 : 1))
            newPrefix.append(newPrefix[newPrefix.count - 1] + (line.newNumber == nil ? 0 : 1))
        }

        return ranges.map { range in
            let slice = Array(lines[range])
            let oldBefore = oldPrefix[range.lowerBound]
            let newBefore = newPrefix[range.lowerBound]
            let oldCount = slice.filter { $0.oldNumber != nil }.count
            let newCount = slice.filter { $0.newNumber != nil }.count
            // git's convention: a side without lines starts at the line
            // before the hunk (0 at the top of the file).
            return CodeDiffHunk(
                oldStart: oldCount == 0 ? oldBefore : oldBefore + 1,
                oldCount: oldCount,
                newStart: newCount == 0 ? newBefore : newBefore + 1,
                newCount: newCount,
                section: nil,
                lines: slice
            )
        }
    }
}
