import Foundation

/// Keeps StackConnect's push relay out of the Network Audit (Settings ›
/// Privacy › Audit). People see their own requests and responses, never
/// StackConnect's infrastructure:
///
/// - A request **to the relay** is stored with a neutral label
///   ("StackConnect push service") in place of its host, no URL, and its
///   path cut to the first two segments (`/v1/hooks/…`, ids gone). The
///   relay-owned values in its bodies (`url`, `secret`, `deviceSecret`,
///   tokens) are masked, and its `Authorization` is never sealed (no Face
///   ID reveal of the device secret).
/// - The relay URL **inside other hosts' traffic** (the GitHub webhook's
///   `config.url`, the App Store Connect webhook's `url`) becomes
///   `[StackConnect push service]`; webhooks pointing elsewhere are left
///   as they are.
///
/// Applied by `NetworkAuditRecorder` at record time: entries are stored
/// already masked.
struct NetworkAuditRelayMasker: Sendable {

    /// The relay's host, lowercased; `nil` when the build has none.
    let relayHost: String?

    static let current = NetworkAuditRelayMasker(relayHost: PushRelayConfiguration.baseURL?.host)

    init(relayHost: String?) {
        let host = relayHost?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        self.relayHost = (host?.isEmpty ?? true) ? nil : host
    }

    /// Shown in place of the relay's host. Not localized: like a host name,
    /// it reads the same in every language and in exports.
    static let label = "StackConnect push service"
    /// Replaces the relay URL in other hosts' bodies.
    static let placeholder = "[StackConnect push service]"

    /// The relay's own values in its request and response bodies.
    static let relayBodyFields: Set<String> = [
        "url", "secret", "devicesecret", "token", "pushtostarttoken", "alerttoken", "reviewpushtostarttoken"
    ]

    func isRelay(host: String) -> Bool {
        guard let relayHost else { return false }
        return host.lowercased() == relayHost
    }

    /// `/v1/hooks/abc` → `/v1/hooks/…`; `/v1/alert-prefs` stays; no query.
    static func redactedPath(_ path: String) -> String {
        let segments = path.split(separator: "/")
        let kept = segments.prefix(2).map(String.init)
        let base = "/" + kept.joined(separator: "/")
        return segments.count > 2 ? base + "/…" : base
    }

    /// `text` with every relay URL (`https://<relay>/…`, JSON-escaped
    /// slashes included) replaced by `placeholder`.
    func maskRelayURLs(in text: String) -> String {
        guard let relayHost, text.range(of: relayHost, options: .caseInsensitive) != nil else { return text }
        let host = NSRegularExpression.escapedPattern(for: relayHost)
        let pattern = #"https?:(?:\\?/){2}"# + host + #"(?::\d+)?(?:(?:\\?/)[^"\s,}\]]*)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: Self.placeholder))
    }
}

extension NetworkAuditBody {
    /// The text body with the relay URLs masked.
    func relayMasked(_ masker: NetworkAuditRelayMasker) -> NetworkAuditBody {
        guard case .text(let text) = content else { return self }
        var copy = self
        copy.content = .text(masker.maskRelayURLs(in: text))
        return copy
    }
}
