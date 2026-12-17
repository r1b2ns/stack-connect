import Foundation

/// A Google OAuth2 access token for a service account key file, with the
/// scopes the caller picks: the JWT bearer exchange `FirebaseAuthenticator`
/// already does (`GoogleJWT`, RS256), exposed for Google Cloud APIs the app
/// calls without an `APIProviderFirebase` request (e.g. Cloud Pub/Sub).
///
/// The token is cached until a minute before it expires. Never log it.
public final class GoogleServiceAccountTokenSource: @unchecked Sendable {

    private let authenticator: FirebaseAuthenticator

    /// - Parameters:
    ///   - serviceAccountJSON: the whole key file downloaded from Google Cloud.
    ///   - scopes: the OAuth2 scopes the token carries.
    /// - Throws: a decoding error for a file that isn't a service account
    ///   key, `FirebaseAuthError.invalidPrivateKey` for an unusable key.
    public init(serviceAccountJSON: Data, scopes: [String]) throws {
        let configuration = try FirebaseConfiguration(serviceAccountJSON: serviceAccountJSON, scopes: scopes)
        self.authenticator = FirebaseAuthenticator(configuration: configuration)
    }

    /// A valid access token, exchanged again once the cached one expires.
    public func accessToken() async throws -> String {
        try await authenticator.accessToken()
    }
}
