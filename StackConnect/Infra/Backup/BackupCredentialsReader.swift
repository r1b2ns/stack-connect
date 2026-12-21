import Foundation

/// What a full backup can carry for one account's credentials.
enum BackupCredentials: Equatable {
    /// The provider credentials, keyed by `AccountTransferCredentials.Key`.
    /// Key material: never log it.
    case credentials([String: String])
    /// A personal login (Apple ID session, Google sign-in): never in the
    /// file (plan D3). The account goes without it, marked "Sign in again".
    case personalLogin
    /// Nothing usable stored (or the keychain can't be read now): the
    /// account can't go in the backup.
    case missing
}

/// Reads an account's credentials for a full backup.
@MainActor
protocol BackupCredentialsReading {
    func credentials(for account: AccountModel) -> BackupCredentials
}

/// Keychain → backup credentials for **every** provider (plan `full-backup.md`
/// §5.1): what `AccountTransferCredentials.exportPayload` does for App Store
/// Connect and Google Play, plus Firebase service accounts and code hosts.
///
/// Unlike the per-account `.scexport`, an imported account (`origin ==
/// .imported`) is backed up too: the backup moves the user's own device, it
/// doesn't share an account with someone else.
///
/// `@MainActor` because `KeyStorable` is not `Sendable` (same reasoning as
/// `AccountExporter`).
@MainActor
struct BackupCredentialsReader: BackupCredentialsReading {

    private typealias Key = AccountTransferCredentials.Key

    private let keychain: KeyStorable

    init(keychain: KeyStorable) {
        self.keychain = keychain
    }

    func credentials(for account: AccountModel) -> BackupCredentials {
        // A sign-in account is a personal login whatever is stored.
        switch account.authMethod {
        case .appleIdSignIn, .googleSignIn:
            return .personalLogin
        case .keyFile, .accessToken:
            break
        }

        let keychainKey = "credentials.\(account.id)"
        switch account.providerType {
        case .apple:
            guard let stored: AppleCredentials = keychain.object(forKey: keychainKey) else { return .missing }
            guard case .apiKey = stored.source else { return .personalLogin }
            guard !stored.privateKeyID.isEmpty, !stored.privateKey.isEmpty else { return .missing }
            return .credentials([
                Key.issuerID: stored.issuerID,
                Key.privateKeyID: stored.privateKeyID,
                Key.privateKey: stored.privateKey
            ])

        case .googlePlay:
            guard let stored: GooglePlayCredentials = keychain.object(forKey: keychainKey) else { return .missing }
            return googleCredentials(stored.source)

        case .firebase:
            guard let stored: FirebaseCredentials = keychain.object(forKey: keychainKey) else { return .missing }
            return googleCredentials(stored.source)

        case .github, .gitlab, .azureDevOps:
            guard let stored = CodeHostCredentials.load(accountId: account.id, keychain: keychain),
                  stored.host == account.providerType.codeHost,
                  !stored.token.isEmpty else { return .missing }
            var payload = [Key.host: stored.host.rawValue, Key.token: stored.token]
            if let instanceURL = stored.instanceURL { payload[Key.instanceURL] = instanceURL.absoluteString }
            if let organization = stored.organization { payload[Key.organization] = organization }
            return .credentials(payload)
        }
    }

    private func googleCredentials(_ source: GoogleCredentialSource) -> BackupCredentials {
        switch source {
        case .googleSignIn:
            return .personalLogin
        case .serviceAccount(let json):
            return json.isEmpty ? .missing : .credentials([Key.serviceAccountJSON: json])
        }
    }
}
