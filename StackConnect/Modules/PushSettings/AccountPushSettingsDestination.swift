import Foundation

/// The push settings screen of an account's provider, opened from Settings ›
/// Accounts › an account ("Push Notifications", flag `ciLiveActivity`):
/// Settings › Push › GitHub / GitLab / Azure DevOps, › App Store Connect or
/// › Google Play. Firebase has no push settings.
enum AccountPushSettingsDestination: Hashable {
    case codeHost(CodeHostKind)
    case appStoreConnect
    case googlePlay

    /// `nil` for a provider without push settings (Firebase).
    init?(provider: ProviderType) {
        switch provider {
        case .github:      self = .codeHost(.github)
        case .gitlab:      self = .codeHost(.gitlab)
        case .azureDevOps: self = .codeHost(.azureDevOps)
        case .apple:       self = .appStoreConnect
        case .googlePlay:  self = .googlePlay
        case .firebase:    return nil
        }
    }

    /// The account's destination when push is available (flag
    /// `ciLiveActivity`, the same gate as Settings › Push), else `nil`.
    static func available(for account: AccountModel, featureFlags: FeatureFlags) -> AccountPushSettingsDestination? {
        guard featureFlags.isEnabled(.ciLiveActivity) else { return nil }
        return AccountPushSettingsDestination(provider: account.providerType)
    }

    /// The account detail row's subtitle: what the screen sets up.
    var subtitle: String {
        switch self {
        case .codeHost:
            return String(localized: "Live CI runs and alerts",
                          comment: "Account detail: subtitle of the Push Notifications row of a code host account (GitHub, GitLab, Azure DevOps).")
        case .appStoreConnect:
            return String(localized: "App Store alerts and revenue",
                          comment: "Account detail: subtitle of the Push Notifications row of an App Store Connect account.")
        case .googlePlay:
            return String(localized: "Revenue, release and rollout alerts",
                          comment: "Account detail: subtitle of the Push Notifications row of a Google Play account.")
        }
    }
}
