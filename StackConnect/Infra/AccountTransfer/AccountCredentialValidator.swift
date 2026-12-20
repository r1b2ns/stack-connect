import Foundation

/// Credentials read from a transfer payload (`.scexport` or a full backup),
/// checked and ready for the keychain. Holds key material: never log it.
enum ValidatedAccountCredentials {
    case apple(AppleCredentials)
    case firebase(FirebaseCredentials)
    case googlePlay(GooglePlayCredentials)
    case codeHost(CodeHostCredentials)

    /// Writes the credentials under `credentials.<accountId>`.
    func store(accountId: String, keychain: KeyStorable) {
        let key = "credentials.\(accountId)"
        switch self {
        case .apple(let credentials):      keychain.setObject(credentials, forKey: key)
        case .firebase(let credentials):   keychain.setObject(credentials, forKey: key)
        case .googlePlay(let credentials): keychain.setObject(credentials, forKey: key)
        case .codeHost(let credentials):   credentials.save(accountId: accountId, keychain: keychain)
        }
    }
}

/// Checks the `credentials` object of a transfer payload and rejects the
/// credentials already stored under another account.
///
/// Shared by `AccountImporter` (`.scexport`) and the full backup restore so
/// both accept and reject exactly the same credentials (plan
/// `full-backup.md` §5.1). Offline only: the shape is checked, never the
/// live service. Writes nothing: the caller stores the result
/// (`ValidatedAccountCredentials.store`).
///
/// `@MainActor` because callers are `@MainActor` and `KeyStorable` is not
/// `Sendable` (same reasoning as `AccountImporter`).
@MainActor
struct AccountCredentialValidator {

    private typealias Key = AccountTransferCredentials.Key

    private let keychain: KeyStorable

    init(keychain: KeyStorable) {
        self.keychain = keychain
    }

    /// - Parameters:
    ///   - accountName: the name the account will be saved with (an App
    ///     Store Connect key is a duplicate only under the same name).
    ///   - existingAccounts: the stored accounts of the same provider, the
    ///     one being replaced left out.
    ///   - allowsCodeHosts: `.scexport` files never carry a code host
    ///     account (personal token): `false` rejects them as unsupported.
    /// - Returns: the credentials to store, or why they can't be.
    func validate(
        _ credentials: [String: String],
        providerType: ProviderType,
        accountName: String,
        existingAccounts: [AccountModel],
        allowsCodeHosts: Bool = false
    ) -> Result<ValidatedAccountCredentials, AccountImportError> {
        switch providerType {
        case .apple:
            // The Issuer ID may be empty (or absent): an individual API key has none.
            let issuerID = credentials[Key.issuerID] ?? ""
            guard let privateKeyID = credentials[Key.privateKeyID], !privateKeyID.isEmpty,
                  let privateKey = credentials[Key.privateKey], !privateKey.isEmpty else {
                return .failure(AccountImportError(message: String(localized: "Invalid Apple credentials. Required: issuerID, privateKeyID, privateKey."), reason: .invalidFile))
            }
            // Same team key may be re-registered under a different name/role.
            // Only block an EXACT duplicate: same private key AND same account name.
            for existing in existingAccounts {
                if let stored: AppleCredentials = keychain.object(forKey: "credentials.\(existing.id)"),
                   stored.privateKey == privateKey, existing.name == accountName {
                    return .failure(Self.duplicateMessage(existing))
                }
            }
            return .success(.apple(AppleCredentials(issuerID: issuerID, privateKeyID: privateKeyID, privateKey: privateKey)))

        case .firebase:
            guard let json = credentials[Key.serviceAccountJSON], !json.isEmpty else {
                return .failure(AccountImportError(message: String(localized: "Invalid Firebase credentials. Required: serviceAccountJSON."), reason: .invalidFile))
            }
            for existing in existingAccounts {
                if let stored: FirebaseCredentials = keychain.object(forKey: "credentials.\(existing.id)"),
                   stored.serviceAccountJSON == json {
                    return .failure(Self.duplicateMessage(existing))
                }
            }
            return .success(.firebase(FirebaseCredentials(serviceAccountJSON: json)))

        case .googlePlay:
            guard let json = credentials[Key.serviceAccountJSON], !json.isEmpty else {
                return .failure(AccountImportError(message: String(localized: "Invalid Google Play credentials. Required: serviceAccountJSON."), reason: .invalidFile))
            }
            // Shape check only, no network (same policy as the Apple path). The
            // parse error is not logged: the key file must never reach the logs.
            guard (try? GooglePlayServiceAccount(json: json)) != nil else {
                Log.print.error("[AccountImporter] Rejected a Google Play file with an unusable service account key")
                return .failure(AccountImportError(message: String(localized: "The Google Play service account key in this file is invalid. Ask the sender to export the account again."), reason: .invalidFile))
            }
            // Same service account = same client_email (plan D4).
            if let existing = GooglePlayDuplicateAccountFinder.existingAccount(
                matching: json,
                in: existingAccounts,
                keychain: keychain
            ) {
                return .failure(Self.duplicateMessage(existing))
            }
            // Storage format unchanged (plan D2): the whole key file, as exported.
            return .success(.googlePlay(GooglePlayCredentials(serviceAccountJSON: json)))

        case .github, .gitlab, .azureDevOps:
            guard allowsCodeHosts, let host = providerType.codeHost else {
                // Code host accounts are never in a `.scexport` (personal token).
                return .failure(Self.unsupportedAccountType)
            }
            return validateCodeHost(credentials, host: host, existingAccounts: existingAccounts)
        }
    }

    // MARK: - Code hosts

    private func validateCodeHost(
        _ credentials: [String: String],
        host: CodeHostKind,
        existingAccounts: [AccountModel]
    ) -> Result<ValidatedAccountCredentials, AccountImportError> {
        let invalid = AccountImportError(
            message: String(localized: "backup.import.invalidCodeHostCredentials",
                            defaultValue: "Invalid code host credentials. Required: token.",
                            comment: "Backup import: a GitHub, GitLab or Azure DevOps account in the file has no usable access token, instance or organization."),
            reason: .invalidFile
        )
        let token = CodeHostInput.normalizedToken(credentials[Key.token] ?? "")
        guard !token.isEmpty else { return .failure(invalid) }
        // The host in the payload must be the account's own.
        if let rawHost = credentials[Key.host], rawHost != host.rawValue { return .failure(invalid) }

        var stored = CodeHostCredentials(host: host, token: token)
        switch host {
        case .github:
            break
        case .gitlab:
            guard let instanceURL = CodeHostInput.normalizedInstanceURL(credentials[Key.instanceURL] ?? "") else {
                return .failure(invalid)
            }
            stored.instanceURL = instanceURL
        case .azureDevOps:
            guard let organization = CodeHostInput.normalizedOrganization(credentials[Key.organization] ?? "") else {
                return .failure(invalid)
            }
            stored.organization = organization
        }

        // Same host, same place (instance / organization) and same token.
        for existing in existingAccounts {
            if let current = CodeHostCredentials.load(accountId: existing.id, keychain: keychain),
               current.host == stored.host, current.token == stored.token,
               current.instanceURL == stored.instanceURL,
               current.organization?.lowercased() == stored.organization?.lowercased() {
                return .failure(Self.duplicateMessage(existing))
            }
        }
        return .success(.codeHost(stored))
    }

    // MARK: - Messages

    static var unsupportedAccountType: AccountImportError {
        AccountImportError(
            message: String(localized: "This file contains an account type that isn't supported.", comment: "Account import error: the file holds an account of a store this version of the app doesn't offer."),
            reason: .invalidFile
        )
    }

    static func duplicateMessage(_ existing: AccountModel) -> AccountImportError {
        AccountImportError(
            message: String(localized: "An account with these credentials already exists: \"\(existing.name)\"."),
            reason: .duplicate
        )
    }
}
