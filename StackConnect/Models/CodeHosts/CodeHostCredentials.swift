import Foundation

/// A code host account's credentials: a personal access token, plus the
/// GitLab instance or the Azure DevOps organization it belongs to. Stored as
/// one Keychain item under `credentials.{accountId}`, like every other
/// account's credentials, so `AccountCascadeDeleter` removes it with the
/// account. Never written to SwiftData, `UserDefaults`, logs or analytics.
struct CodeHostCredentials: Codable, Equatable, Sendable {
    let host: CodeHostKind
    let token: String
    /// GitLab: the instance (`https://gitlab.com` or a self-managed one).
    /// `nil` on the other hosts.
    var instanceURL: URL?
    /// Azure DevOps: the organization (`dev.azure.com/{organization}`).
    /// `nil` on the other hosts.
    var organization: String?

    /// `credentials.{accountId}`, the key every account's credentials use.
    static func storageKey(accountId: String) -> String {
        "credentials.\(accountId)"
    }

    /// The stored credentials of `accountId`, or `nil` when absent or of
    /// another kind.
    static func load(accountId: String, keychain: KeyStorable) -> CodeHostCredentials? {
        keychain.object(forKey: storageKey(accountId: accountId))
    }

    func save(accountId: String, keychain: KeyStorable) {
        keychain.setObject(self, forKey: Self.storageKey(accountId: accountId))
    }

    /// Where the account lives, shown under its name ("gitlab.example.com",
    /// "dev.azure.com/northwind"); `nil` for GitHub.
    var locationLabel: String? {
        switch host {
        case .github:
            return nil
        case .gitlab:
            return instanceURL?.host
        case .azureDevOps:
            return organization.map { "dev.azure.com/\($0)" }
        }
    }
}

// MARK: - Input normalization

/// The wizard's checks of what was typed, before any network call.
enum CodeHostInput {

    /// `https://gitlab.com`, GitLab's own instance.
    static let defaultGitLabInstance = URL(string: "https://gitlab.com")!

    /// The instance URL typed for GitLab: blank means gitlab.com; a host
    /// without a scheme gets `https://`; a trailing slash or `/api/v4` is
    /// dropped. `nil` when it isn't an https URL with a host: the token is
    /// sent with every request, never in clear text (`http://` is refused,
    /// `isInsecureInstanceURL` tells the wizard why).
    static func normalizedInstanceURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return defaultGitLabInstance }
        if !text.lowercased().hasPrefix("http://") && !text.lowercased().hasPrefix("https://") {
            // Another scheme (ftp://, ssh://) is not a GitLab web address.
            guard !text.contains("://") else { return nil }
            text = "https://" + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        if text.lowercased().hasSuffix("/api/v4") { text.removeLast("/api/v4".count) }
        guard let components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(), scheme == "https",
              let host = components.host, !host.isEmpty, !host.contains(" "),
              components.query == nil, components.fragment == nil,
              let url = components.url else { return nil }
        return url
    }

    /// Whether the GitLab address typed starts with `http://`: refused,
    /// with its own message (the address must start with `https://`).
    static func isInsecureInstanceURL(_ raw: String) -> Bool {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://")
    }

    /// The Azure DevOps organization typed: a bare name, or pasted from a
    /// URL (`https://dev.azure.com/northwind/…`, `northwind.visualstudio.com`).
    /// `nil` when nothing usable is left.
    static func normalizedOrganization(_ raw: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = text.range(of: "dev.azure.com/", options: .caseInsensitive) {
            text = String(text[range.upperBound...])
            text = String(text.split(separator: "/").first ?? "")
        } else if let range = text.range(of: ".visualstudio.com", options: .caseInsensitive) {
            text = String(text[..<range.lowerBound])
            if let slash = text.range(of: "//") { text = String(text[slash.upperBound...]) }
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !text.isEmpty, text.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return text
    }

    /// The Azure DevOps organization to store for a new account: the name
    /// as Azure DevOps spells it (`reported`, `CodeHostOrganizationNaming`)
    /// when it is the one typed, else the typed name lowercased. Either
    /// way, typing "contoso" or "CONTOSO" yields one organization, so one set
    /// of repository ids ("azureDevOps:<organization>/<project>/<name>"):
    /// re-adding an account never creates a second identity (a second
    /// relay hook, a second Live Activity per run).
    static func canonicalOrganization(typed: String, reported: String?) -> String {
        if let reported, !reported.isEmpty, reported.caseInsensitiveCompare(typed) == .orderedSame {
            return reported
        }
        return typed.lowercased()
    }

    /// A token without surrounding spaces or line breaks (a paste often
    /// carries one).
    static func normalizedToken(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
