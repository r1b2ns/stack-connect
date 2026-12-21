import Foundation

/// The single policy deciding whether StackConnect may ask Google for a
/// SENSITIVE OAuth scope (`GoogleSensitiveScopeFeature`: `cloud-platform` for
/// Remote Config, `analytics.readonly` for Analytics), driven by flag
/// `googleSensitiveScopes`.
///
/// While the flag is OFF the app never asks Google for them, so Google's OAuth
/// verification only covers the brand and the non-sensitive sign-in set:
///
/// - the Firebase screens of a "Sign in with Google" account that lack the
///   scope show "needs a service account key" instead of "Grant Access"
///   (`missingScopeReason(for:)`, read by `GoogleAccessRecovery`);
/// - every authorization `GoogleAuthService` opens (sign-in, incremental
///   request, "Sign In Again") drops the sensitive scopes
///   (`requestableScopes(_:)`), and an incremental request for one is refused.
///
/// Not gated: a login that already granted a sensitive scope keeps using it
/// (screens check the stored grant first), and service-account accounts never
/// go through Google sign-in.
struct GoogleSensitiveScopePolicy: Sendable {

    /// Every sensitive scope the app knows (one per `GoogleSensitiveScopeFeature`).
    static let sensitiveScopes: Set<String> = Set(GoogleSensitiveScopeFeature.allCases.map(\.scope))

    private let featureFlags: FeatureFlags

    init(featureFlags: FeatureFlags = .shared) {
        self.featureFlags = featureFlags
    }

    /// Whether Google may be asked for the sensitive scopes right now.
    var allowsSensitiveScopes: Bool {
        featureFlags.isEnabled(.googleSensitiveScopes)
    }

    static func isSensitive(_ scope: String) -> Bool {
        sensitiveScopes.contains(scope)
    }

    /// `scopes` without the sensitive ones while they may not be requested,
    /// in order; unchanged otherwise.
    func requestableScopes(_ scopes: [String]) -> [String] {
        guard !allowsSensitiveScopes else { return scopes }
        return scopes.filter { !Self.isSensitive($0) }
    }

    /// What a screen shows when the Google login hasn't granted `feature`'s
    /// scope: "Grant Access" while it may be requested, the service account
    /// key explanation otherwise.
    func missingScopeReason(for feature: GoogleSensitiveScopeFeature) -> GoogleAccessPrompt.Reason {
        allowsSensitiveScopes ? .permissionNeeded(feature) : .serviceAccountRequired(feature)
    }
}
