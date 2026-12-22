import Foundation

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
