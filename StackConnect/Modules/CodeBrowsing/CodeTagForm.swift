import Foundation

/// The tag name part shared by New Tag and the New Release wizard's first
/// step: the name, the version chips from the latest stable version tag
/// (`CodeVersionSuggestion`) and the check against git's rules and the
/// repository's tags (`CodeTagName`).
struct CodeTagNameForm: Equatable {

    var name = ""
    /// Every tag of the repository, to refuse a taken name.
    private(set) var existingNames: [String] = []
    /// The highest stable version tag ("v2.6.0"), when there is one.
    private(set) var latest: CodeSemanticVersion?
    /// Patch, minor and major from `latest`.
    private(set) var suggestions: [CodeVersionSuggestion] = []

    /// Reads the repository's tags; an empty name becomes the patch
    /// suggestion.
    mutating func setTags(_ names: [String]) {
        existingNames = names
        let suggested = CodeVersionSuggestion.suggestions(from: names)
        latest = suggested.latest
        suggestions = suggested.suggestions
        if name.isEmpty, let patch = suggestions.first {
            name = patch.name
        }
    }

    /// Typed: trimmed (a tag never has leading or trailing spaces).
    mutating func setName(_ text: String) {
        name = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var issue: CodeTagNameIssue? {
        CodeTagName.issue(of: name, existing: existingNames)
    }

    func isSelected(_ suggestion: CodeVersionSuggestion) -> Bool {
        name == suggestion.name
    }
}

/// What New Tag and New Release read before they can offer a tag: the
/// repository's tags and branches, best effort (a failure keeps what read).
enum CodeTagSources {

    struct Loaded: Sendable {
        var tags: [CodeTag] = []
        var branches: [CodeBranch] = []
        var error: CodeHostError?
    }

    static func load(browser: any CodeHostBrowsing, repository: CodeRepository) async -> Loaded {
        async let tags = capture { try await browser.tagList(in: repository) }
        async let branches = capture { try await browser.branches(in: repository) }
        var loaded = Loaded()
        switch await tags {
        case .success(let value): loaded.tags = value
        case .failure(let error): loaded.error = CodeHostError.from(error)
        }
        switch await branches {
        case .success(let value): loaded.branches = value
        case .failure(let error): loaded.error = loaded.error ?? CodeHostError.from(error)
        }
        if let error = loaded.error {
            Log.print.error("[CodeTagForm] Sources failed: \(error.category, privacy: .public)")
        }
        return loaded
    }

    /// "main (e81c2d4)".
    static func describe(branch: String, sha: String?) -> String {
        guard let sha else { return branch }
        return "\(branch) (\(sha.prefix(7)))"
    }
}

private func capture<Value: Sendable>(_ body: @Sendable () async throws -> Value) async -> Result<Value, Error> {
    do {
        return .success(try await body())
    } catch {
        return .failure(error)
    }
}
