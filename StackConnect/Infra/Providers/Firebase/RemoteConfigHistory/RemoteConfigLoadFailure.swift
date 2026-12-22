import APIProviderFirebase
import Foundation

/// Why Remote Config or its history couldn't be read, with what the screen
/// needs to offer a way out (`RemoteConfigFailureView`).
struct RemoteConfigLoadFailure: Equatable {

    enum Reason: Equatable {
        /// The account has no key on this device.
        case noCredentials
        /// Google's 403 for lack of a role.
        case accessDenied(FirebaseAccessRequest)
        /// The Remote Config API is off in the user's project, with Google's
        /// link to turn it on.
        case apiDisabled(activationURL: String?)
        case rateLimited
        /// The version was deleted by Firebase after the list was read.
        case versionExpired(String)
        case other
    }

    let reason: Reason
    let message: String
    /// For the error report: status and endpoint, never the template.
    var details: [String] = []
    var category: AnalyticsErrorCategory?

    static let noCredentials = RemoteConfigLoadFailure(
        reason: .noCredentials, message: String(localized: "No credentials found for this account."), category: .invalidCredentials
    )

    /// Any error but the ones about the Google login
    /// (`GoogleAccessRecovery.prompt(for:feature:)`), checked first.
    @MainActor
    static func make(_ error: Error, projectId: String, account: AccountModel, keychain: KeyStorable,
                     googleAuth: any GoogleAuthServicing, googleAccess: GoogleAccessRecovery) -> RemoteConfigLoadFailure {
        switch error as? RemoteConfigHistoryError {
        case .noCredentials:
            return noCredentials
        case .versionExpired(let number):
            return RemoteConfigLoadFailure(reason: .versionExpired(number), message: RemoteConfigHistoryCopy.expiredMessage)
        case nil:
            break
        }

        func failure(_ reason: Reason, _ message: String) -> RemoteConfigLoadFailure {
            RemoteConfigLoadFailure(reason: reason, message: message, details: FirebaseErrorDetails.lines(for: error),
                                    category: AnalyticsErrorCategory(connectionError: error))
        }
        // StackConnect's own project: nothing the user can turn on.
        if let message = googleAccess.unavailableMessage(for: error) { return failure(.other, message) }
        let member = FirebaseAccessRequest.member(of: account, keychain: keychain, auth: googleAuth)
        if let request = FirebaseAccessRequest.denied(error, projectId: projectId, feature: .remoteConfig, member: member) {
            return failure(.accessDenied(request), request.screenMessage)
        }
        if case .requestFailure(let status, let response, _)? = error as? APIProviderFirebase.Error {
            if status == 429 { return failure(.rateLimited, RemoteConfigHistoryCopy.rateLimitedMessage) }
            if let response, response.isServiceDisabled {
                return failure(.apiDisabled(activationURL: response.activationURL), RemoteConfigHistoryCopy.apiDisabledMessage)
            }
        }
        return failure(.other, error.userFacingMessage)
    }
}
