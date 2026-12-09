import Foundation

/// The single policy deciding where "Sign in with Google" is offered to
/// connect a NEW account:
///
/// - Firebase: flag `googleSignIn` ON and the build has an OAuth client ID.
/// - Google Play: the same, plus flag `googlePlaySignIn` ON, so Google Play
///   can ship with the service account key only while Firebase keeps its
///   Google sign-in.
/// - App Store Connect: never.
///
/// Every Add Account surface (the wizard's methods, Add Account's credential
/// mode, the method chooser and connection guide built from them) asks this
/// policy instead of reading the flags directly. The service account key is
/// never gated by it.
///
/// Accounts already added with Google are not gated: they stay listed, keep
/// authenticating and "Sign In Again" still reconnects them
/// (`AccountWizardConfig.reconnectMethod(for:)` reads the account, not the
/// flags). Repairing an existing account is not a new connection.
extension FeatureFlags {

    /// Whether "Sign in with Google" may be offered to add a `provider` account.
    /// - Parameter isConfigured: the build has an OAuth client ID
    ///   (`GoogleAuthServicing.isConfigured`).
    func isGoogleSignInOffered(for provider: ProviderType, isConfigured: Bool) -> Bool {
        guard isConfigured, isEnabled(.googleSignIn) else { return false }
        switch provider {
        case .apple, .github, .gitlab, .azureDevOps:      return false
        case .firebase:   return true
        case .googlePlay: return isEnabled(.googlePlaySignIn)
        }
    }
}
