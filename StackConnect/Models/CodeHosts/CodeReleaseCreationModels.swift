import Foundation

// Tag and release creation (Code › Tags "+", Code › Releases "+"): what the
// New Tag sheet and the New Release wizard send (`CodeTagDraft`,
// `CodeReleaseDraft`), how a tag name is checked against git's ref rules
// (`CodeTagName`), the version the "+1" chips suggest
// (`CodeSemanticVersion`) and the notes the app writes from commits where
// the host can't generate them (GitLab, `CodeReleaseNotesBuilder`).

// MARK: - Tag

/// A tag to create on `commitSHA`. With a `message` it is annotated (author,
/// date, message), else lightweight.
struct CodeTagDraft: Hashable, Sendable {
    /// Without `refs/tags/` ("v2.6.1").
    let name: String
    /// The full SHA the tag points to.
    let commitSHA: String
    /// The annotated tag's message; `nil` (or blank) for a lightweight tag.
    var message: String?

    init(name: String, commitSHA: String, message: String? = nil) {
        self.name = name
        self.commitSHA = commitSHA
        let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.message = (trimmed?.isEmpty ?? true) ? nil : trimmed
    }

    var isAnnotated: Bool { message != nil }
}

/// Why a tag name can't be used.
enum CodeTagNameIssue: Equatable, Sendable {
    case empty
    /// Breaks git's ref rules (`git check-ref-format`).
    case invalid
    /// The repository already has a tag with this name.
    case exists
}

/// A tag name checked against git's ref rules (`git check-ref-format` for
/// `refs/tags/<name>`): no space or control character, none of
/// `~ ^ : ? * [ \`, no `..` or `@{`, not `@`, no empty component (`//`),
/// no component starting with `.` or ending with `.lock`, not starting with
/// `-` or `/`, not ending with `/` or `.`.
enum CodeTagName {

    static let forbiddenCharacters = CharacterSet(charactersIn: "~^:?*[\\")
        .union(.whitespacesAndNewlines)
        .union(.controlCharacters)

    /// Whether `name` is a valid tag name (existence aside).
    static func isValid(_ name: String) -> Bool {
        guard !name.isEmpty, name != "@" else { return false }
        if name.unicodeScalars.contains(where: forbiddenCharacters.contains) { return false }
        if name.contains("..") || name.contains("@{") { return false }
        if name.hasPrefix("-") || name.hasPrefix("/") || name.hasSuffix("/") || name.hasSuffix(".") { return false }
        for component in name.split(separator: "/", omittingEmptySubsequences: false) {
            if component.isEmpty || component.hasPrefix(".") || component.hasSuffix(".lock") { return false }
        }
        return true
    }

    /// The first problem of `name` among `existing` tag names, `nil` when it
    /// can be created.
    static func issue(of name: String, existing: [String]) -> CodeTagNameIssue? {
        if name.isEmpty { return .empty }
        if !isValid(name) { return .invalid }
        if existing.contains(name) { return .exists }
        return nil
    }
}

// MARK: - Semantic version

/// A `MAJOR.MINOR.PATCH` version read from a tag name, with its `v` prefix
/// kept (`v2.6.0` suggests `v2.6.1`, `2.6.0` suggests `2.6.1`).
struct CodeSemanticVersion: Comparable, Hashable, Sendable {

    enum Bump: String, CaseIterable, Hashable, Sendable {
        case patch
        case minor
        case major
    }

    let prefix: String
    let major: Int
    let minor: Int
    let patch: Int
    /// "rc.1" in `4.14.0-rc.1`; `nil` for a stable version.
    let prerelease: String?

    private static let pattern = #"^(v|V)?(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?$"#

    init(prefix: String = "", major: Int, minor: Int, patch: Int, prerelease: String? = nil) {
        self.prefix = prefix
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    /// `name` as a version, `nil` when it isn't one.
    init?(_ name: String) {
        guard let regex = try? NSRegularExpression(pattern: Self.pattern),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) else { return nil }
        func group(_ index: Int) -> String? {
            guard let range = Range(match.range(at: index), in: name) else { return nil }
            return String(name[range])
        }
        guard let major = group(2).flatMap(Int.init), let minor = group(3).flatMap(Int.init),
              let patch = group(4).flatMap(Int.init) else { return nil }
        self.init(prefix: group(1) ?? "", major: major, minor: minor, patch: patch, prerelease: group(5))
    }

    var isStable: Bool { prerelease == nil }

    /// "v2.6.1".
    var name: String {
        "\(prefix)\(major).\(minor).\(patch)" + (prerelease.map { "-\($0)" } ?? "")
    }

    /// The next stable version for `bump`, prefix kept.
    func bumped(_ bump: Bump) -> CodeSemanticVersion {
        switch bump {
        case .patch: return CodeSemanticVersion(prefix: prefix, major: major, minor: minor, patch: patch + 1)
        case .minor: return CodeSemanticVersion(prefix: prefix, major: major, minor: minor + 1, patch: 0)
        case .major: return CodeSemanticVersion(prefix: prefix, major: major + 1, minor: 0, patch: 0)
        }
    }

    /// Numbers first; a prerelease before its stable version.
    static func < (lhs: CodeSemanticVersion, rhs: CodeSemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):            return false
        case (.some, nil):          return true
        case (nil, .some):          return false
        case let (left?, right?):   return left.localizedStandardCompare(right) == .orderedAscending
        }
    }

    /// The highest stable version among `tagNames` (prereleases and other
    /// names left out); `nil` when there's none.
    static func latestStable(in tagNames: [String]) -> CodeSemanticVersion? {
        tagNames.compactMap(CodeSemanticVersion.init).filter(\.isStable).max()
    }
}

/// One "+1" chip: the bump and the name it gives.
struct CodeVersionSuggestion: Hashable, Sendable, Identifiable {
    let bump: CodeSemanticVersion.Bump
    let name: String

    var id: CodeSemanticVersion.Bump { bump }

    /// Patch, minor and major from the latest stable version of `tagNames`;
    /// none when no tag is a version.
    static func suggestions(from tagNames: [String]) -> (latest: CodeSemanticVersion?, suggestions: [CodeVersionSuggestion]) {
        guard let latest = CodeSemanticVersion.latestStable(in: tagNames) else { return (nil, []) }
        return (latest, CodeSemanticVersion.Bump.allCases.map { CodeVersionSuggestion(bump: $0, name: latest.bumped($0).name) })
    }
}

// MARK: - Release

/// A file link of a GitLab release (`assets.links[]`): GitLab keeps only the
/// URL and its type, the file lives elsewhere (the Package Registry).
struct CodeReleaseLink: Hashable, Sendable, Identifiable {

    enum LinkType: String, CaseIterable, Hashable, Sendable {
        case other
        case package
        case image
        case runbook
    }

    let id: UUID
    var name: String
    var url: URL
    var type: LinkType

    init(id: UUID = UUID(), name: String, url: URL, type: LinkType = .other) {
        self.id = id
        self.name = name
        self.url = url
        self.type = type
    }
}

/// A release to create. `newTagTarget` creates the tag with it (a branch
/// name, or a SHA): `nil` uses the existing tag `tagName`. The options are
/// per host: draft, prerelease and "latest" on GitHub; milestones, release
/// date and file links on GitLab.
struct CodeReleaseDraft: Hashable, Sendable {
    var tagName: String
    /// The branch (or SHA) a new tag is created from; `nil` for an existing
    /// tag.
    var newTagTarget: String?
    /// GitLab: the new tag's message (annotated); `nil` for a lightweight tag.
    var tagMessage: String?
    var name: String
    /// Markdown.
    var notes: String
    // GitHub
    var isDraft = false
    var isPrerelease = false
    var makeLatest = true
    // GitLab
    var milestones: [String] = []
    /// A future date makes it an "Upcoming release"; `nil` is now.
    var releasedAt: Date?
    var links: [CodeReleaseLink] = []

    /// GitHub's `make_latest`: a draft or a prerelease is never the latest.
    var gitHubMakeLatest: String {
        guard !isDraft, !isPrerelease else { return "false" }
        return makeLatest ? "true" : "false"
    }
}

/// What notes are generated for: the release's tag, the new tag's branch
/// (its `target`) and the tag compared with.
struct CodeReleaseNotesRequest: Hashable, Sendable {
    let tagName: String
    /// The branch a new tag is created from; `nil` for an existing tag.
    var target: String?
    var previousTag: String?
}

// MARK: - Errors

/// A tag or release write the host refused for a reason other than the
/// token's scope (which stays `CodeHostError.missingScope`: the "This token
/// only reads" banner).
enum CodeRefWriteError: Error, Equatable, Sendable {
    /// The name is taken (a tag created meanwhile, or by someone else).
    case alreadyExists
    /// A rule forbids it: a GitHub ruleset, a GitLab protected tag, the
    /// Azure DevOps "Create tag" permission. `hostMessage` is the host's own
    /// words when it sent some (never logged).
    case blocked(hostMessage: String?)
    /// Any other refusal (a ref that can't be resolved, a bad field).
    case rejected(hostMessage: String?)

    /// Fixed, non-identifying value for analytics and logs.
    var category: String {
        switch self {
        case .alreadyExists: return "already_exists"
        case .blocked:       return "blocked"
        case .rejected:      return "action_rejected"
        }
    }
}

// MARK: - Notes from commits

/// Release notes written by the app from the commits between two refs, for
/// hosts that don't generate them (GitLab): a Markdown list, newest first,
/// capped. The notes stay in English, like the hosts' own generated notes.
enum CodeReleaseNotesBuilder {

    /// Commits listed at most; the rest is counted.
    static let maxCommits = 30

    /// "## Changes since v2.6.0", then "- title (abc1234)" per commit, then
    /// "- 9 more commits" past `maxCommits`.
    static func notes(commits: [CodeCommit], since previousTag: String?) -> String {
        var lines = [previousTag.map { "## Changes since \($0)" } ?? "## Changes", ""]
        if commits.isEmpty {
            lines.append("- No changes")
        }
        for commit in commits.prefix(maxCommits) {
            lines.append("- \(commit.title) (\(commit.sha.prefix(7)))")
        }
        let more = commits.count - maxCommits
        if more > 0 {
            lines.append(more == 1 ? "- 1 more commit" : "- \(more) more commits")
        }
        return lines.joined(separator: "\n")
    }
}
