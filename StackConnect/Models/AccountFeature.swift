import Foundation

/// A feature whose availability depends on how the account is connected
/// (`AccountAuthMethod`), not on a feature flag or the account's role.
///
/// The single place that says what an account can't do because of its
/// connection method: screens ask `AccountModel.supports(_:)` and show the
/// entry disabled with `unavailableReason(for:)`, instead of branching on the
/// auth method themselves. An account keeps its method for life, so the rule
/// holds whatever the `appleIdSignIn` flag says today.
enum AccountFeature: String, CaseIterable, Sendable {
    /// Analytics Reports (the App Detail entry and the report, detail and
    /// files screens behind it).
    case analyticsReports
    /// Renaming or deleting a bundle ID (Identifier detail).
    case bundleIdRenameAndDelete
    /// Exporting the account (`.scexport` file, encrypted share).
    case export
}

extension AccountAuthMethod {

    /// Whether an account of `provider` connected with this method can use
    /// `feature`.
    ///
    /// An App Store Connect account added with email and password (the Apple
    /// ID web session, plan `apple-id-sign-in.md` G3 and D7) has no route to
    /// the Analytics Reports API (`404 PATH_ERROR`) nor to the bundle ID
    /// rename and delete, and its session is a personal login that must not
    /// be exported. Every other method supports every feature here (Google
    /// sign-in's export rule is the account's own, see `isExportable`).
    func supports(_ feature: AccountFeature, on provider: ProviderType) -> Bool {
        guard self == .appleIdSignIn, provider == .apple else { return true }
        switch feature {
        case .analyticsReports, .bundleIdRenameAndDelete, .export:
            return false
        }
    }

    /// Why an account of `provider` connected with this method can't use
    /// `feature`, and what to do instead (shown under the disabled entry),
    /// or `nil` when it can.
    func unavailableReason(for feature: AccountFeature, on provider: ProviderType) -> String? {
        guard !supports(feature, on: provider) else { return nil }
        switch feature {
        case .analyticsReports:
            return String(localized: "Analytics needs an App Store Connect API key. Accounts added with email and password can't open it: add this team with an API key to see its analytics.",
                          comment: "App Detail: footer under the disabled Analytics row of an App Store Connect account added with email and password.")
        case .bundleIdRenameAndDelete:
            return String(localized: "Renaming or deleting an identifier needs an App Store Connect API key. Accounts added with email and password can't do it: use developer.apple.com instead.")
        case .export:
            return String(localized: "Accounts added with email and password can't be exported: the session is your personal Apple ID login. Share an App Store Connect API key instead.")
        }
    }
}

extension AccountModel {

    /// Whether this account can use `feature` (see `AccountAuthMethod.supports(_:on:)`).
    func supports(_ feature: AccountFeature) -> Bool {
        authMethod.supports(feature, on: providerType)
    }

    /// Why `feature` is shown disabled for this account, or `nil` when the
    /// account supports it.
    func unavailableReason(for feature: AccountFeature) -> String? {
        authMethod.unavailableReason(for: feature, on: providerType)
    }
}
