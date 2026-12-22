import Foundation

/// How to show the change from one text value to another.
enum RemoteConfigTextChange: Hashable, Sendable {

    /// Both fit on a line: the two values, one under the other.
    case short
    /// The same content with other spacing, line endings or (JSON) key order.
    case formattingOnly
    /// Line by line. `isJSON`: both sides were re-indented with sorted keys.
    case lines(CodeDiff, isJSON: Bool)
    /// Too long to compare line by line: the two whole texts.
    case tooLarge

    /// The longest text shown in place, on one line.
    static let maxShortLength = 80
    /// The most lines of one side compared.
    static let maxLines = 5_000

    static func make(from old: String, to new: String, isJSON: Bool) -> RemoteConfigTextChange {
        let canonical = isJSON ? canonicalPair(old, new) : nil
        if let canonical, canonical.old == canonical.new { return .formattingOnly }
        if isShort(old), isShort(new) { return .short }
        return lines(from: canonical?.old ?? old, to: canonical?.new ?? new, isJSON: canonical != nil)
    }

    /// The line diff alone, whatever the length of the texts.
    static func lines(from old: String, to new: String, isJSON: Bool) -> RemoteConfigTextChange {
        let oldLines = CodeLineDiff.lines(of: old), newLines = CodeLineDiff.lines(of: new)
        guard max(oldLines.count, newLines.count) <= maxLines else { return .tooLarge }
        // The viewer cuts longer lines: a change past the cut wouldn't show.
        guard !(oldLines + newLines).contains(where: { $0.utf8.count > CodeDiffRows.maxColumns }) else { return .tooLarge }
        let diff = CodeLineDiff.diff(old: old, new: new)
        // `CodeLineDiff` ignores line endings and a final line break.
        return diff.isEmpty ? .formattingOnly : .lines(diff, isJSON: isJSON)
    }

    static func isShort(_ text: String) -> Bool {
        text.count <= maxShortLength && !text.utf8.contains(UInt8(ascii: "\n"))
    }

    private static func canonicalPair(_ old: String, _ new: String) -> (old: String, new: String)? {
        guard let old = JSONTextFormatter.canonical(old), let new = JSONTextFormatter.canonical(new) else { return nil }
        return (old, new)
    }
}
