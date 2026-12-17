import Foundation

/// The relay's CI delivery URLs, recognised by their PATH alone
/// (`/ci/github/<uuid>`, `/ci/gitlab/<uuid>`, `/ci/azure/<uuid>`,
/// `/ci/azure-project/<uuid>`), whatever their host: a webhook created by an
/// older build may deliver to a relay host that is no longer in use. Never
/// logs nor shows a URL.
enum RelayCIHookURL {

    /// The path segment after `/ci/`.
    enum Kind: String, Equatable, Sendable {
        case github
        case gitlab
        case azure
        case azureProject = "azure-project"
    }

    /// The relay hook kind of `value`, `nil` when its path isn't one of the
    /// relay's CI routes (`/ci/<kind>/<uuid>`, nothing after it).
    static func kind(of value: String?) -> Kind? {
        guard let value, let components = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http",
              components.host?.isEmpty == false else { return nil }
        let segments = components.path.split(separator: "/", omittingEmptySubsequences: false)
        // "", "ci", kind, id
        guard segments.count == 4, segments[0].isEmpty, segments[1] == "ci",
              let kind = Kind(rawValue: String(segments[2])),
              UUID(uuidString: String(segments[3])) != nil else { return nil }
        return kind
    }

    /// `value` is a relay CI hook URL of `host`'s kind (Azure DevOps: the
    /// repository and the project routes).
    static func isRelayHook(_ value: String?, for host: CodeHostKind) -> Bool {
        guard let kind = kind(of: value) else { return false }
        switch host {
        case .github:      return kind == .github
        case .gitlab:      return kind == .gitlab
        case .azureDevOps: return kind == .azure || kind == .azureProject
        }
    }

    /// Both URLs have the same scheme, host (case-insensitive) and port.
    static func sameOrigin(_ lhs: String, _ rhs: String) -> Bool {
        guard let left = URLComponents(string: lhs), let right = URLComponents(string: rhs),
              let leftHost = left.host?.lowercased(), !leftHost.isEmpty else { return false }
        return leftHost == right.host?.lowercased()
            && left.scheme?.lowercased() == right.scheme?.lowercased()
            && left.port == right.port
    }
}

/// What registering a repository does with the webhooks already on it
/// (GitHub, GitLab): the one to update in place, and the leftover relay
/// webhooks to delete.
struct RelayWebhookPlan: Equatable, Sendable {
    /// Updated (URL, secret, events, active) to the relay hook URL; `nil`:
    /// a webhook is created.
    var update: CodeHostWebhook?
    /// `update` delivers to another relay URL (a former relay host): if the
    /// host refuses the update, one is created instead.
    var reusesLeftover: Bool
    /// Relay webhooks no longer in use on this repository: deleted, best
    /// effort, once the repository's webhook is in place.
    var delete: [CodeHostWebhook]

    /// `relayURL` is the URL the relay just gave. Matched:
    /// - the webhook already delivering to `relayURL` is updated (GitLab
    ///   copies of it are deleted);
    /// - relay webhooks of `host`'s kind on ANOTHER origin (a relay host no
    ///   longer used: they answer 404 on every delivery) are leftovers: the
    ///   first one is updated to `relayURL` when no webhook delivers there
    ///   yet, the others are deleted;
    /// - relay webhooks on the SAME origin with another hook id are left
    ///   alone: they may be another device's (each device is its own owner
    ///   on the relay); a forgotten one of this device goes with the
    ///   re-registration rebuild (removed by its stored URL);
    /// - every other webhook is never touched.
    /// Azure DevOps: only the exact URL (its list is organization-wide and
    /// grouped by URL, so a relay URL can't be tied to this repository).
    static func make(relayURL: String, existing: [CodeHostWebhook], host: CodeHostKind) -> RelayWebhookPlan {
        let exact = existing.filter { $0.url == relayURL }
        guard host != .azureDevOps else {
            return RelayWebhookPlan(update: exact.first, reusesLeftover: false, delete: [])
        }
        let leftovers = existing.filter { hook in
            guard let url = hook.url, url != relayURL, RelayCIHookURL.isRelayHook(url, for: host) else { return false }
            return !RelayCIHookURL.sameOrigin(url, relayURL)
        }
        if let first = exact.first {
            return RelayWebhookPlan(update: first, reusesLeftover: false, delete: Array(exact.dropFirst()) + leftovers)
        }
        guard let reused = leftovers.first else {
            return RelayWebhookPlan(update: nil, reusesLeftover: false, delete: [])
        }
        return RelayWebhookPlan(update: reused, reusesLeftover: true, delete: Array(leftovers.dropFirst()))
    }
}
