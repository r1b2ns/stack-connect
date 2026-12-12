import Foundation

// MARK: - Field

/// One value of an account's Keychain item, as the Credentials screen shows
/// it. The raw value is the analytics `kind` (never the value itself).
enum AccountCredentialField: String, CaseIterable, Hashable, Sendable {
    /// App Store Connect: team key or individual key (not copyable).
    case keyType = "key_type"
    case issuerID = "issuer_id"
    case keyID = "key_id"
    /// The `.p8` contents (PEM).
    case privateKey = "private_key"
    /// Apple ID session account: the Apple ID e-mail (not secret).
    case appleID = "apple_id"
    /// Apple ID session account: the team name (not secret).
    case team = "team"
    /// GitLab: the instance host.
    case instance = "instance"
    /// Azure DevOps: the organization.
    case organization = "organization"
    /// GitHub, GitLab, Azure DevOps: the personal access token.
    case accessToken = "access_token"
    /// Google service account: `client_email` of the key file.
    case clientEmail = "client_email"
    /// Google service account: `project_id` of the key file.
    case projectID = "project_id"
    /// Google service account: the whole JSON key file.
    case serviceAccountKey = "service_account_key"

    var title: String {
        switch self {
        case .keyType:
            return String(localized: "Key Type", comment: "Account credentials: whether the App Store Connect API key is a team key or an individual key.")
        case .issuerID:
            return String(localized: "Issuer ID", comment: "A label for the issuer ID field in the \"App Store Connect Credentials\" section of the add account view.")
        case .keyID:
            return String(localized: "Key ID", comment: "Account credentials: the App Store Connect API key's ID.")
        case .privateKey:
            return String(localized: "Private Key", comment: "Account credentials: the App Store Connect API key's .p8 contents.")
        case .appleID:
            return String(localized: "Apple ID", comment: "Label for the \"Apple ID\" field in the app information view.")
        case .team:
            return String(localized: "Team", comment: "Stores app menu: the account's users who reach the app.")
        case .instance:
            return String(localized: "Instance", comment: "Account credentials: the GitLab instance an account belongs to.")
        case .organization:
            return String(localized: "Organization", comment: "Account wizard, Azure DevOps: header of the organization field.")
        case .accessToken:
            return String(localized: "Access Token", comment: "Account credentials: the personal access token of a GitHub, GitLab or Azure DevOps account.")
        case .clientEmail:
            return String(localized: "Client Email", comment: "Account credentials: the client_email of a Google service account key.")
        case .projectID:
            return String(localized: "Project ID", comment: "A label for the project ID in the project details view.")
        case .serviceAccountKey:
            return String(localized: "Service Account Key", comment: "Account wizard: credentials step title of a Google service account JSON key.")
        }
    }
}

// MARK: - Item

/// A field and its value. Secret items hold key material: never log them.
struct AccountCredentialItem: Identifiable, Equatable, Sendable {
    let field: AccountCredentialField
    let value: String
    /// Masked until the device owner authenticates.
    let isSecret: Bool
    /// Offers a copy button.
    var isCopyable = true

    var id: AccountCredentialField { field }

    /// Long values (PEM, JSON) shown as a monospaced block.
    var isMultiline: Bool {
        field == .privateKey || field == .serviceAccountKey
    }
}

// MARK: - Content

/// Why an account has nothing (or only part of its item) to show.
enum AccountCredentialsNotice: Equatable, Sendable {
    /// "Sign in with Apple ID": a web session, no key.
    case appleIdSession
    /// "Sign in with Google": a Google login, no key.
    case googleSignIn
    /// Imported from a `.scexport` file: its secrets stay hidden, like its
    /// export (a shared account can't be passed on).
    case sharedAccount

    var message: String {
        switch self {
        case .appleIdSession:
            return String(localized: "This account signs in with an Apple ID session. There is no key to show.",
                          comment: "Account credentials: an Apple ID session account has no API key.")
        case .googleSignIn:
            return String(localized: "This account signs in with a Google account. There is no key to show.",
                          comment: "Account credentials: a Google sign-in account has no service account key.")
        case .sharedAccount:
            return String(localized: "This account was imported from a shared file, so its secret keys can't be shown or copied.",
                          comment: "Account credentials: an imported account hides its secrets, like its export.")
        }
    }
}

/// What an account's Keychain item holds, ready for the Credentials screen.
struct AccountCredentialsContent: Equatable, Sendable {
    var items: [AccountCredentialItem]
    var notice: AccountCredentialsNotice?
}

/// Why the Keychain item couldn't be shown.
enum AccountCredentialsReadError: Error, Equatable, Sendable {
    /// No item is stored for the account.
    case missing
    /// The Keychain can't be read now (device locked).
    case unavailable
    /// An item is there but doesn't decode as the provider's credentials.
    case unreadable

    var message: String {
        switch self {
        case .missing:
            return String(localized: "No credentials were found in the Keychain for this account.",
                          comment: "Account credentials: the account's Keychain item is missing.")
        case .unavailable:
            return String(localized: "The Keychain can't be read right now. Unlock your device and try again.",
                          comment: "Account credentials: the Keychain is locked.")
        case .unreadable:
            return String(localized: "The saved credentials couldn't be read.",
                          comment: "Account credentials: the account's Keychain item doesn't decode.")
        }
    }
}

// MARK: - Reader

/// Reads an account's Keychain item (`credentials.{accountId}`) into what the
/// Credentials screen shows. Never logs a value.
enum AccountCredentialsReader {

    static func read(account: AccountModel, keychain: KeyStorable) -> Result<AccountCredentialsContent, AccountCredentialsReadError> {
        let key = "credentials.\(account.id)"
        switch keychain.presence(forKey: key) {
        case .missing:     return .failure(.missing)
        case .unavailable: return .failure(.unavailable)
        case .present:     break
        }
        let hidesSecrets = account.origin == .imported
        let content: AccountCredentialsContent?

        switch account.providerType {
        case .apple:
            content = (keychain.object(forKey: key) as AppleCredentials?).map { apple($0, hidesSecrets: hidesSecrets) }
        case .googlePlay:
            content = (keychain.object(forKey: key) as GooglePlayCredentials?).map { google($0, hidesSecrets: hidesSecrets) }
        case .firebase:
            content = (keychain.object(forKey: key) as FirebaseCredentials?).map { google($0, hidesSecrets: hidesSecrets) }
        case .github, .gitlab, .azureDevOps:
            content = CodeHostCredentials.load(accountId: account.id, keychain: keychain).map { codeHost($0, hidesSecrets: hidesSecrets) }
        }

        guard let content else {
            Log.print.error("[Credentials] The Keychain item of an account doesn't decode (\(account.providerType.rawValue, privacy: .public))")
            return .failure(.unreadable)
        }
        return .success(content)
    }

    // MARK: Providers

    private static func apple(_ credentials: AppleCredentials, hidesSecrets: Bool) -> AccountCredentialsContent {
        if let session = credentials.webSession {
            return AccountCredentialsContent(
                items: [
                    AccountCredentialItem(field: .appleID, value: session.appleId, isSecret: false),
                    AccountCredentialItem(field: .team, value: session.teamName, isSecret: false, isCopyable: false)
                ],
                notice: .appleIdSession
            )
        }
        let keyType = credentials.isIndividualKey
            ? String(localized: "Individual Key", comment: "Account credentials: an App Store Connect individual API key (no Issuer ID).")
            : String(localized: "Team Key", comment: "Account credentials: an App Store Connect team API key.")
        var items = [AccountCredentialItem(field: .keyType, value: keyType, isSecret: false, isCopyable: false)]
        if !credentials.isIndividualKey {
            items.append(AccountCredentialItem(field: .issuerID, value: credentials.issuerID, isSecret: false))
        }
        items.append(AccountCredentialItem(field: .keyID, value: credentials.privateKeyID, isSecret: false))
        if !hidesSecrets {
            items.append(AccountCredentialItem(field: .privateKey, value: credentials.privateKey, isSecret: true))
        }
        return AccountCredentialsContent(items: items, notice: hidesSecrets ? .sharedAccount : nil)
    }

    private static func google(_ credentials: GoogleCredentialSourcing, hidesSecrets: Bool) -> AccountCredentialsContent {
        guard case .serviceAccount(let json) = credentials.source else {
            return AccountCredentialsContent(items: [], notice: .googleSignIn)
        }
        let fields = serviceAccountFields(json)
        var items: [AccountCredentialItem] = []
        if let email = fields["client_email"], !email.isEmpty {
            items.append(AccountCredentialItem(field: .clientEmail, value: email, isSecret: false))
        }
        if let projectId = fields["project_id"], !projectId.isEmpty {
            items.append(AccountCredentialItem(field: .projectID, value: projectId, isSecret: false))
        }
        if !hidesSecrets {
            items.append(AccountCredentialItem(field: .serviceAccountKey, value: json, isSecret: true))
        }
        return AccountCredentialsContent(items: items, notice: hidesSecrets ? .sharedAccount : nil)
    }

    private static func codeHost(_ credentials: CodeHostCredentials, hidesSecrets: Bool) -> AccountCredentialsContent {
        var items: [AccountCredentialItem] = []
        if let host = credentials.instanceURL?.host {
            items.append(AccountCredentialItem(field: .instance, value: host, isSecret: false))
        }
        if let organization = credentials.organization, !organization.isEmpty {
            items.append(AccountCredentialItem(field: .organization, value: organization, isSecret: false))
        }
        if !hidesSecrets {
            items.append(AccountCredentialItem(field: .accessToken, value: credentials.token, isSecret: true))
        }
        return AccountCredentialsContent(items: items, notice: hidesSecrets ? .sharedAccount : nil)
    }

    /// The string fields of a service account key file (only the non-secret
    /// ones are read from it).
    private static func serviceAccountFields(_ json: String) -> [String: String] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object.compactMapValues { $0 as? String }
    }
}
