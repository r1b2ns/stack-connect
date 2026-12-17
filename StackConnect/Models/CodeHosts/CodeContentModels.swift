import Foundation

// MARK: - Tree

/// One entry of a repository directory at a branch or tag (the code
/// browser, `CodeRepositoryContentReading`): a folder, a file, a symbolic
/// link or a submodule. Loaded on demand, never stored.
struct CodeTreeEntry: Identifiable, Hashable, Sendable {

    enum Kind: String, Hashable, Sendable {
        case directory
        case file
        case symlink
        /// Another repository pinned at a commit (GitHub `submodule`,
        /// GitLab / Azure DevOps `commit`): not browsable here.
        case submodule
    }

    /// "Package.swift".
    let name: String
    /// From the repository's root, without a leading slash
    /// ("Sources/App/App.swift").
    let path: String
    let kind: Kind
    /// In bytes, when the listing says (GitHub).
    var size: Int?
    /// The entry on the host's website, when known.
    var webURL: URL?

    var id: String { path }

    var isDirectory: Bool { kind == .directory }

    /// Folders first, then the rest, each by name the way Finder sorts
    /// ("file2" before "file10"), case ignored.
    static func sorted(_ entries: [CodeTreeEntry]) -> [CodeTreeEntry] {
        entries.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// `path` without a leading or trailing slash ("/docs/" → "docs"); the
    /// root is "".
    static func normalized(_ path: String) -> String {
        path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// The last component of `path` ("Sources/App" → "App").
    static func name(of path: String) -> String {
        normalized(path).split(separator: "/").last.map(String.init) ?? ""
    }
}

// MARK: - File

/// A file of a repository at a branch or tag, as the file viewer shows it:
/// its text, or why it can't be shown (binary, too large).
struct CodeFileContent: Hashable, Sendable {

    enum Body: Hashable, Sendable {
        case text(String)
        /// Not UTF-8 text (an image, an archive, a compiled file).
        case binary
        /// Over `CodeFileContent.maxBytes`.
        case tooLarge
    }

    /// Files over this are not downloaded / shown (512 KB).
    static let maxBytes = 512 * 1_024
    /// Bytes looked at for a NUL, the way git tells a binary file.
    static let binarySniffBytes = 8_000

    let path: String
    let body: Body
    var webURL: URL?

    var name: String { CodeTreeEntry.name(of: path) }

    var text: String? {
        if case .text(let text) = body { return text }
        return nil
    }

    /// What `data` shows as: too large over `maxBytes`, binary with a NUL
    /// in its first bytes or when it isn't UTF-8, else its text.
    static func body(of data: Data) -> Body {
        if data.count > maxBytes { return .tooLarge }
        if data.prefix(binarySniffBytes).contains(0) { return .binary }
        guard let text = String(data: data, encoding: .utf8) else { return .binary }
        return .text(text)
    }
}
