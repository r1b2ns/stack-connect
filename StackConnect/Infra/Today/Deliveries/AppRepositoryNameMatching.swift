import Foundation

/// Name helpers to match a repository with a store app (the delivery
/// tracker's strong rule, `DeliveryLinkResolver.isStrongMatch`). Pure.
enum AppRepositoryNameMatching {

    /// Last identifier components that mark a variant of an app.
    static let variantSuffixes: Set<String> = [
        "hml", "homolog", "staging", "stg", "dev", "debug", "beta", "qa", "test", "sandbox"
    ]

    /// The shortest name (characters) that may match as part of a longer one.
    static let minimumContainedNameLength = 4

    /// Lowercased and trimmed.
    static func normalizedIdentifier(_ identifier: String) -> String {
        identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The normalized identifier without its variant suffixes
    /// ("com.acme.app.hml" → "com.acme.app"). At least two components are
    /// kept, so "com.test" stays as is.
    static func baseIdentifier(_ identifier: String) -> String {
        var components = normalizedIdentifier(identifier).split(separator: ".", omittingEmptySubsequences: false)
        while components.count > 2, let last = components.last, variantSuffixes.contains(String(last)) {
            components.removeLast()
        }
        return components.joined(separator: ".")
    }

    /// Case- and diacritic-insensitive words ("Clínica Vida" → ["clinica", "vida"]).
    static func nameWords(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// A name without separators, case or diacritics ("Stack-Connect" →
    /// "stackconnect").
    static func compactName(_ name: String) -> String {
        nameWords(name).joined()
    }

    /// Whether one of `repositoryNames` (a repository's name and its path's
    /// last component) is the app's name (`compactName`).
    static func isExactNameMatch(repositoryNames: [String], appName: String) -> Bool {
        let appKey = compactName(appName)
        guard !appKey.isEmpty else { return false }
        return repositoryNames.contains { compactName($0) == appKey }
    }
}
