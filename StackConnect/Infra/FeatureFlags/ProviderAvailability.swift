import Foundation

/// The single policy deciding which stores the UI offers and shows (App Review
/// guideline 2.3.10). `FeatureFlag.googlePlayAccounts` gates only NEW Google
/// Play accounts; App Store Connect and Firebase are always offered. The code
/// hosts follow the same rule, each with its own flag (`githubAccounts`,
/// `gitlabAccounts`, `azureDevOpsAccounts`).
///
/// - Adding: the provider pickers, the wizard's Type step, the "Add" buttons
///   of the per-store sections and the import of a new account ask
///   `canAddAccounts(of:)`.
/// - Showing: stored accounts are never filtered by the flag. They keep
///   appearing everywhere (lists, Home, sidebar, widgets, All Reviews,
///   Spotlight, deep links, sync, Authenticator, reconnect). A surface that
///   exists only to hold a store's accounts (a per-store section, the
///   "Google Play" reviews filter) asks `showsProvider(_:accounts:)`: shown
///   while new accounts can be added or at least one is stored, so a build
///   with the flag OFF and no Google Play account shows no Google Play at all.
///
/// The flags are live (Remote Config updates apply in the running app):
/// screens that cache these answers re-read them on `FeatureFlagsStore.changes`.
extension FeatureFlags {

    /// Whether new accounts of `provider` may be added.
    func canAddAccounts(of provider: ProviderType) -> Bool {
        switch provider {
        case .apple, .firebase: return true
        case .googlePlay:       return isEnabled(.googlePlayAccounts)
        case .github:           return isEnabled(.githubAccounts)
        case .gitlab:           return isEnabled(.gitlabAccounts)
        case .azureDevOps:      return isEnabled(.azureDevOpsAccounts)
        }
    }

    /// `ProviderType.allCases` (in that order) narrowed to the stores new
    /// accounts may be added to.
    var providersForNewAccounts: [ProviderType] {
        ProviderType.allCases.filter(canAddAccounts)
    }

    /// Whether a surface dedicated to `provider` shows: new accounts of it may
    /// be added, or `accounts` (the stored ones) hold at least one of it.
    func showsProvider(_ provider: ProviderType, accounts: [AccountModel]) -> Bool {
        canAddAccounts(of: provider) || accounts.contains { $0.providerType == provider }
    }
}
