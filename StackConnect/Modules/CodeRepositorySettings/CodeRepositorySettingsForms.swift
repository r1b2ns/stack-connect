import Foundation

// The rules of Repository Settings' sheets, apart from their views so they
// can be tested: which text a field takes, how topics are written, which
// merge methods may be turned off.

// MARK: - Text fields

/// A text setting edited in its own sheet.
enum CodeRepositorySettingsTextField: String, CaseIterable, Hashable, Sendable {
    case name
    case description
    /// GitHub's "Website".
    case homepage

    var title: String {
        switch self {
        case .name:        return CodeRepositorySettingsCopy.name
        case .description: return CodeRepositorySettingsCopy.description
        case .homepage:    return CodeRepositorySettingsCopy.website
        }
    }

    /// The current value, as the sheet starts.
    func value(in settings: CodeRepositorySettings?) -> String {
        switch self {
        case .name:        return settings?.name ?? ""
        case .description: return settings?.description ?? ""
        case .homepage:    return settings?.homepage ?? ""
        }
    }

    func change(_ value: String) -> CodeRepositorySettingChange {
        switch self {
        case .name:        return .name(value)
        case .description: return .description(value)
        case .homepage:    return .homepage(value)
        }
    }

    /// What is saved for `text`, or `nil` when it can't be saved: a name
    /// can't be empty or hold spaces; a website gets `https://` when typed
    /// without a scheme and must be a web address; a description is
    /// trimmed (empty clears it).
    func validated(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .name:
            guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
            return trimmed
        case .description:
            return trimmed
        case .homepage:
            guard !trimmed.isEmpty else { return "" }
            let candidate = trimmed.contains("://") ? trimmed : "https://" + trimmed
            guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = url.host, host.contains(".") else { return nil }
            return candidate
        }
    }

    /// "stackconnect.app" for "https://stackconnect.app/"; "None" when
    /// empty.
    static func displayHomepage(_ homepage: String?) -> String {
        guard let homepage, !homepage.isEmpty else { return CodeRepositorySettingsCopy.none }
        guard let url = URL(string: homepage), let host = url.host else { return homepage }
        let path = url.path == "/" ? "" : url.path
        return host + path
    }
}

// MARK: - Topics

enum CodeRepositoryTopics {

    /// GitHub keeps at most 20 topics.
    static let gitHubLimit = 20
    /// GitHub topics are at most 50 characters.
    static let gitHubLength = 50

    /// `text` as a topic on `host`, `nil` when it can't be one. GitHub
    /// topics are lowercase letters, numbers and hyphens (spaces become
    /// hyphens); GitLab takes any text without commas.
    static func normalized(_ text: String, host: CodeHostKind) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(",") else { return nil }
        guard host == .github else { return trimmed }
        let topic = trimmed.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-")
        let allowed = CharacterSet.lowercaseLetters.union(.decimalDigits).union(CharacterSet(charactersIn: "-"))
        guard topic.count <= gitHubLength, !topic.hasPrefix("-"),
              topic.unicodeScalars.allSatisfy({ allowed.contains($0) && $0.isASCII }) else { return nil }
        return topic
    }

    /// `topics` with `text` added (no duplicate, within GitHub's limit),
    /// `nil` when it can't be added.
    static func adding(_ text: String, to topics: [String], host: CodeHostKind) -> [String]? {
        guard let topic = normalized(text, host: host),
              !topics.contains(where: { $0.caseInsensitiveCompare(topic) == .orderedSame }) else { return nil }
        if host == .github, topics.count >= gitHubLimit { return nil }
        return topics + [topic]
    }
}

// MARK: - Merge methods (GitHub)

/// One of GitHub's merge methods.
enum GitHubMergeMethodKind: String, CaseIterable, Sendable {
    case mergeCommit = "merge"
    case squash
    case rebase
}

extension GitHubMergeOptions {

    func allows(_ method: GitHubMergeMethodKind) -> Bool {
        switch method {
        case .mergeCommit: return allowMergeCommit
        case .squash:      return allowSquashMerge
        case .rebase:      return allowRebaseMerge
        }
    }

    /// Turns `method` on or off; refused (`false`, nothing changed) when it
    /// would leave no method on.
    @discardableResult
    mutating func set(_ method: GitHubMergeMethodKind, allowed: Bool) -> Bool {
        var copy = self
        switch method {
        case .mergeCommit: copy.allowMergeCommit = allowed
        case .squash:      copy.allowSquashMerge = allowed
        case .rebase:      copy.allowRebaseMerge = allowed
        }
        guard copy.hasAnyMethod else { return false }
        self = copy
        return true
    }

    /// The allowed methods, in GitHub's order.
    var allowedMethods: [GitHubMergeMethodKind] {
        GitHubMergeMethodKind.allCases.filter { allows($0) }
    }
}

// MARK: - Merge types (Azure DevOps)

/// One of Azure DevOps' merge types (the merge strategy policy).
enum AzureMergeType: String, CaseIterable, Sendable {
    case noFastForward = "no_fast_forward"
    case squash
    case rebase
    case rebaseMerge = "rebase_merge"
}

extension AzureBranchPolicies {

    func allows(_ type: AzureMergeType) -> Bool {
        switch type {
        case .noFastForward: return allowNoFastForward
        case .squash:        return allowSquash
        case .rebase:        return allowRebase
        case .rebaseMerge:   return allowRebaseMerge
        }
    }

    /// Turns `type` on or off; refused (`false`, nothing changed) when it
    /// would leave no type on.
    @discardableResult
    mutating func set(_ type: AzureMergeType, allowed: Bool) -> Bool {
        var copy = self
        switch type {
        case .noFastForward: copy.allowNoFastForward = allowed
        case .squash:        copy.allowSquash = allowed
        case .rebase:        copy.allowRebase = allowed
        case .rebaseMerge:   copy.allowRebaseMerge = allowed
        }
        guard copy.hasAnyMergeType else { return false }
        self = copy
        return true
    }

    var allowedMergeTypes: [AzureMergeType] {
        AzureMergeType.allCases.filter { allows($0) }
    }
}
