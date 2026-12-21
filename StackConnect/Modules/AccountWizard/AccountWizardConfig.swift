import Foundation
import UniformTypeIdentifiers

// MARK: - Kind

/// What the wizard connects: an account of one store, or a `.scexport` file
/// exported from another device (plan `unified-accounts.md` §3).
enum AccountWizardKind: Hashable, Identifiable {
    case provider(ProviderType)
    case importFile

    var id: String {
        switch self {
        case .provider(let provider): return provider.rawValue
        case .importFile:             return "importFile"
        }
    }

    /// The store, or `nil` for a file (its store is read from the file).
    var provider: ProviderType? {
        if case .provider(let provider) = self { return provider }
        return nil
    }
}

// MARK: - Entry

/// Where the wizard starts.
enum AccountWizardEntry: Hashable, Identifiable {
    /// "+" on the accounts list or "Add account": starts at the Type step.
    case chooseKind
    /// "Add" on a group, or "Import .scexport file": skips the Type step.
    case kind(AccountWizardKind)
    /// The kind and its method chosen up front: starts on the method's
    /// Credentials step (skipping Type and Method), and Back goes to the
    /// Method step so another method stays one tap away. The no-accounts
    /// call to action's email and password (flag `appleIdSignIn` ON). When
    /// the kind doesn't offer the method (flag OFF), it starts like `.kind`.
    case method(AccountWizardKind, AccountWizardMethod)
    /// "Add an API Key" in the App Detail of an account added with email and
    /// password: App Store Connect limited to its API key methods, starting
    /// on the team key's Credentials step (Back to Method lists only the key
    /// kinds). Email and password is never offered here, whatever the
    /// `appleIdSignIn` flag says: no switch row, no cancel rescue, not on
    /// Method. The person already has that account and came for a key.
    case addApiKey
    /// A disconnected account: Credentials (+ Code) only, then back to it.
    /// An Apple ID session or a Google login signs in again; an imported
    /// account whose file expired is imported again in place.
    case reconnect(AccountModel)

    var id: String {
        switch self {
        case .chooseKind:            return "chooseKind"
        case .kind(let kind):        return "kind.\(kind.id)"
        case .method(let kind, let method): return "method.\(kind.id).\(method.id)"
        case .addApiKey:             return "addApiKey"
        case .reconnect(let account): return "reconnect.\(account.id)"
        }
    }

    var isReconnect: Bool {
        if case .reconnect = self { return true }
        return false
    }

    /// The method the entry names up front, whose Credentials step it opens
    /// on (when the kind offers it).
    var preselectedMethod: AccountWizardMethod? {
        switch self {
        case .method(_, let method): return method
        case .addApiKey:             return .teamApiKey
        case .chooseKind, .kind, .reconnect: return nil
        }
    }
}

// MARK: - Origin

/// Who opened the wizard, which only changes how its done screen ends.
enum AccountWizardOrigin: Hashable {
    /// The accounts list, Home, Settings and every other entry point: "View
    /// in List" closes the wizard, "Add Another Account" starts it again.
    case standard
    /// A connect step of the onboarding: the done screen offers only "OK",
    /// which closes the wizard back to the onboarding (no accounts list to
    /// look at, and starting over at the Type step would leave the flow).
    case onboarding
}

// MARK: - Source

/// Where the wizard was opened from, sent as `source` on its events
/// (`create_account`, `google_sign_in`, `apple_id_sign_in`,
/// `account_wizard_finished`, its `screen_view`s) by
/// `AccountWizardAnalyticsTracker`. Raw values are analytics catalog values:
/// never rename one.
enum AccountWizardSource: String, CaseIterable, Sendable {
    /// A connect step of the onboarding.
    case onboarding = "onboarding"
    /// The accounts list ("+", Add on a group, Import).
    case accountsList = "accounts_list"
    /// Settings › an account's detail (reconnect).
    case settings = "settings"
    /// The Home's no-accounts call to action.
    case home = "home"
    /// The Now tab's toolbar "+" (Add Account).
    case now = "now"
    /// An app's detail ("Add an API Key", reconnect).
    case appDetail = "app_detail"
    /// A code host action that needs a new token (Code, CI).
    case code = "code"
    /// Projects' Link Items picker.
    case projects = "projects"
    /// Settings › Push (an account to connect for alerts).
    case pushSettings = "push_settings"
    /// Revenue.
    case revenue = "revenue"
    /// An account status banner's reconnect (accounts and apps lists).
    case accountStatus = "account_status"
    /// Any other entry point (none today): never `nil` on the events.
    case other = "other"

    /// The source of a wizard opened without one: the onboarding's origin
    /// says it, anything else is `other`.
    static func resolve(_ source: AccountWizardSource?, origin: AccountWizardOrigin) -> AccountWizardSource {
        source ?? (origin == .onboarding ? .onboarding : .other)
    }
}

/// How the done screen's single closing button reads.
enum AccountWizardDoneCloseAction: Equatable {
    /// "View in List": an account was added.
    case viewInList
    /// "Done": an account was reconnected.
    case done
    /// "OK": back to the onboarding.
    case ok
}

// MARK: - Method

/// A way to connect in the wizard: the `AccountConnectionMethod`s of Add
/// Account (the App Store Connect API key split into its team and individual
/// kinds, each with its own form), plus the `.scexport` file of an import.
/// Kept apart from `AccountConnectionMethod` so the connection guide (which
/// describes only the ways to connect a store) never lists the import.
enum AccountWizardMethod: String, CaseIterable, Hashable, Identifiable {
    /// App Store Connect team API key (Admins): Issuer ID, Key ID, `.p8`.
    case teamApiKey
    /// App Store Connect individual API key (any user): Key ID, `.p8`.
    case individualApiKey
    case appleIdSignIn
    case googleSignIn
    case serviceAccount
    case scexportFile
    /// A personal access token (GitHub, GitLab, Azure DevOps), with the
    /// GitLab instance URL or the Azure DevOps organization.
    case accessToken

    var id: String { rawValue }

    init(_ method: AccountConnectionMethod) {
        switch method {
        case .apiKey:         self = .teamApiKey
        case .appleIdSignIn:  self = .appleIdSignIn
        case .googleSignIn:   self = .googleSignIn
        case .serviceAccount: self = .serviceAccount
        }
    }

    /// The store connection method, `nil` for the import.
    var connectionMethod: AccountConnectionMethod? {
        switch self {
        case .teamApiKey, .individualApiKey: return .apiKey
        case .appleIdSignIn:  return .appleIdSignIn
        case .googleSignIn:   return .googleSignIn
        case .serviceAccount: return .serviceAccount
        case .scexportFile, .accessToken: return nil
        }
    }

    /// How the Credentials step of this method looks and behaves. Each
    /// style has one Credentials component.
    var authStyle: AuthStyle {
        switch self {
        case .teamApiKey:
            return .configFile(fields: [.issuerID, .keyID], fileTypes: AuthStyle.p8FileTypes)
        case .individualApiKey:
            return .configFile(fields: [.keyID], fileTypes: AuthStyle.p8FileTypes)
        case .serviceAccount:
            return .configFile(fields: [], fileTypes: [.json])
        case .scexportFile:
            return .configFile(fields: [.filePassword], fileTypes: [.data])
        case .appleIdSignIn:
            return .credentials(twoFactor: true)
        case .googleSignIn:
            return .webSignIn
        case .accessToken:
            return .accessToken
        }
    }

    /// The App Store Connect API key kind of the method, `nil` for the others.
    var appleKeyType: AppleAPIKeyType? {
        switch self {
        case .teamApiKey:       return .team
        case .individualApiKey: return .individual
        default:                return nil
        }
    }

    /// The account is a personal sign-in (Apple ID session, Google login).
    var isSignIn: Bool {
        switch authStyle {
        case .credentials, .webSignIn:    return true
        case .configFile, .accessToken:   return false
        }
    }
}

// MARK: - Auth style

/// The Credentials components the wizard knows.
enum AuthStyle: Equatable {
    /// A configuration file (`.p8`, service account JSON, `.scexport`) plus
    /// the fields that go with it.
    case configFile(fields: [AccountWizardField], fileTypes: [UTType])
    /// Email and password, plus a verification code when `twoFactor`.
    case credentials(twoFactor: Bool)
    /// The provider's page in `ASWebAuthenticationSession`.
    case webSignIn
    /// A personal access token, plus the host's own field (GitLab instance
    /// URL, Azure DevOps organization): `AccountWizardCodeHostCredentialsView`.
    case accessToken

    var usesTwoFactor: Bool {
        if case .credentials(let twoFactor) = self { return twoFactor }
        return false
    }

    static var p8FileTypes: [UTType] {
        var types: [UTType] = []
        if let p8 = UTType(filenameExtension: "p8") { types.append(p8) }
        types.append(contentsOf: [.data, .item])
        return types
    }
}

/// A field shown next to the file of a `.configFile` Credentials step.
enum AccountWizardField: String, Hashable {
    case issuerID
    case keyID
    case filePassword

    var isSecure: Bool { self == .filePassword }
}

// MARK: - Selection

/// The optional Items step: what the credentials give access to.
struct SelectionStep: Equatable {

    enum Kind: Equatable {
        /// App Store Connect teams of an Apple ID.
        case team
        /// Google Play apps of a Google login.
        case apps
        /// Firebase projects of a Google login.
        case projects
        /// Repositories a code host token reaches.
        case repositories
    }

    let kind: Kind
    /// The step appears only for this method (`nil`: every method).
    let onlyFor: AccountWizardMethod?
    let allowsMultiple: Bool

    func applies(to method: AccountWizardMethod) -> Bool {
        onlyFor == nil || onlyFor == method
    }
}

// MARK: - Kind parameters

/// Everything the wizard needs to know about one kind: the only thing that
/// changes between account types.
struct AccountWizardKindConfig: Equatable, Identifiable {
    let kind: AccountWizardKind
    /// Already filtered by the feature flags, in display order. Never empty.
    let methods: [AccountWizardMethod]
    let selection: SelectionStep?
    /// The Review step offers a role (App Store Connect, Firebase). Only for
    /// methods whose accounts don't read their role from the store.
    let supportsRole: Bool

    var id: String { kind.id }

    /// The Method step appears only with a real choice.
    var showsMethodStep: Bool { methods.count > 1 }

    /// The method the Method step lists first, in its own section: email and
    /// password on App Store Connect, only while the `appleIdSignIn` flag put
    /// it in `methods`. Same card as the others, plus a fact line; `nil` keeps
    /// every method an equal card in its own section.
    var featuredMethod: AccountWizardMethod? {
        guard kind == .provider(.apple), methods.contains(.appleIdSignIn) else { return nil }
        return .appleIdSignIn
    }

    /// The App Store Connect API key kinds, grouped under "API Key" when a
    /// method is listed first, above them.
    var apiKeyMethods: [AccountWizardMethod] {
        methods.filter { $0.appleKeyType != nil }
    }

    /// Email and password is offered on this kind (App Store Connect with
    /// the `appleIdSignIn` flag ON): the API key steps may suggest it.
    var offersEmailAndPassword: Bool {
        featuredMethod == .appleIdSignIn
    }

    /// The single method, chosen without a Method step.
    var defaultMethod: AccountWizardMethod? { methods.count == 1 ? methods.first : nil }

    /// This kind with only the API key methods (`AccountWizardEntry.addApiKey`),
    /// or `nil` when it has none. Without email and password there is no
    /// featured method, so `offersEmailAndPassword` is `false`.
    func limitedToApiKeys() -> AccountWizardKindConfig? {
        let keys = apiKeyMethods
        guard !keys.isEmpty else { return nil }
        return AccountWizardKindConfig(kind: kind, methods: keys, selection: selection, supportsRole: supportsRole)
    }
}

// MARK: - Config

/// The wizard's only input (plan `unified-accounts.md` §3): where it starts
/// and the parameters of every kind this build offers.
struct AccountWizardConfig: Equatable {
    let entry: AccountWizardEntry
    /// The kinds of the Type step (and the one an entry names), already
    /// filtered by the feature flags. The import comes last.
    let kinds: [AccountWizardKindConfig]

    /// The kind the entry starts with, or `nil` for `.chooseKind`.
    var initialKind: AccountWizardKindConfig? {
        switch entry {
        case .chooseKind:
            return nil
        case .kind(let kind), .method(let kind, _):
            return kindConfig(for: kind)
        case .addApiKey:
            return kindConfig(for: .provider(.apple))?.limitedToApiKeys()
        case .reconnect(let account):
            return Self.reconnectKind(for: account)
        }
    }

    /// The method the entry starts with: the reconnected account's, the one
    /// a `.method` / `.addApiKey` entry names (when its kind offers it), or
    /// the single method of the kind.
    var initialMethod: AccountWizardMethod? {
        if case .reconnect(let account) = entry {
            return Self.reconnectMethod(for: account)
        }
        if let method = entry.preselectedMethod, initialKind?.methods.contains(method) == true {
            return method
        }
        return initialKind?.defaultMethod
    }

    /// A `.method` / `.addApiKey` entry whose method the kind offers: the
    /// wizard opens on that method's Credentials step instead of the first
    /// step of the flow.
    var startsOnCredentials: Bool {
        guard let method = entry.preselectedMethod else { return false }
        return initialMethod == method
    }

    func kindConfig(for kind: AccountWizardKind) -> AccountWizardKindConfig? {
        kinds.first { $0.kind == kind }
    }

    /// The store kinds of the Type step (the import has its own section).
    var providerKinds: [AccountWizardKindConfig] {
        kinds.filter { $0.kind != .importFile }
    }

    /// The Type step's first section: the stores and Growth services.
    var serviceKinds: [AccountWizardKindConfig] {
        providerKinds.filter { $0.kind.provider?.category != .code }
    }

    /// The Type step's "Code" section: GitHub, GitLab, Azure DevOps (each
    /// only while its flag is ON).
    var codeKinds: [AccountWizardKindConfig] {
        providerKinds.filter { $0.kind.provider?.category == .code }
    }

    var importKind: AccountWizardKindConfig? {
        kindConfig(for: .importFile)
    }
}

// MARK: - Building

extension AccountWizardConfig {

    /// The config of this build.
    /// - Parameters:
    ///   - featureFlags: `googlePlayAccounts` OFF leaves Google Play out of
    ///     the Type step (no new Google Play account, `canAddAccounts(of:)`);
    ///     `appleIdSignIn` / `googleSignIn` (+ `googlePlaySignIn` for Google
    ///     Play, see `FeatureFlags.isGoogleSignInOffered(for:isConfigured:)`)
    ///     hide the sign-in methods (all OFF in Release, so the Method step
    ///     disappears there).
    ///   - isGoogleSignInConfigured: the build has an OAuth client ID.
    static func make(
        entry: AccountWizardEntry,
        featureFlags: FeatureFlags = .shared,
        isGoogleSignInConfigured: Bool
    ) -> AccountWizardConfig {
        let appleIdSignIn = featureFlags.isEnabled(.appleIdSignIn)
        var kinds = featureFlags.providersForNewAccounts
            .sorted { displayOrder($0) < displayOrder($1) }
            .map { provider in
                kindConfig(
                    for: provider,
                    appleIdSignIn: appleIdSignIn,
                    googleSignIn: featureFlags.isGoogleSignInOffered(for: provider, isConfigured: isGoogleSignInConfigured)
                )
            }
        kinds.append(importConfig)
        return AccountWizardConfig(entry: entry, kinds: kinds)
    }

    /// App Store Connect, Google Play, Firebase, then the code hosts: the
    /// order of the lists.
    static func displayOrder(_ provider: ProviderType) -> Int {
        switch provider {
        case .apple:       return 0
        case .googlePlay:  return 1
        case .firebase:    return 2
        case .github:      return 3
        case .gitlab:      return 4
        case .azureDevOps: return 5
        }
    }

    /// The parameters of `provider` (plan table §3.2). The file method comes
    /// first, except on App Store Connect while `appleIdSignIn` is ON: email
    /// and password leads there (no key, no website, plan
    /// `account-connection-conversion.md` §2.1), spotlighted only by its
    /// position, never by a "Recommended" badge.
    static func kindConfig(for provider: ProviderType, appleIdSignIn: Bool, googleSignIn: Bool) -> AccountWizardKindConfig {
        switch provider {
        case .apple:
            return AccountWizardKindConfig(
                kind: .provider(.apple),
                // The key kind is chosen before any form: Team / Individual
                // API key, plus email and password (first) while
                // `appleIdSignIn` is ON.
                methods: appleIdSignIn
                    ? [.appleIdSignIn, .teamApiKey, .individualApiKey]
                    : [.teamApiKey, .individualApiKey],
                selection: SelectionStep(kind: .team, onlyFor: .appleIdSignIn, allowsMultiple: true),
                supportsRole: true
            )
        case .googlePlay:
            return AccountWizardKindConfig(
                kind: .provider(.googlePlay),
                methods: googleSignIn ? [.serviceAccount, .googleSignIn] : [.serviceAccount],
                selection: SelectionStep(kind: .apps, onlyFor: .googleSignIn, allowsMultiple: true),
                supportsRole: false
            )
        case .firebase:
            return AccountWizardKindConfig(
                kind: .provider(.firebase),
                methods: googleSignIn ? [.serviceAccount, .googleSignIn] : [.serviceAccount],
                selection: SelectionStep(kind: .projects, onlyFor: .googleSignIn, allowsMultiple: true),
                supportsRole: true
            )
        case .github, .gitlab, .azureDevOps:
            // Token → repositories (optional scope) → review. One method, so
            // no Method step.
            return AccountWizardKindConfig(
                kind: .provider(provider),
                methods: [.accessToken],
                selection: SelectionStep(kind: .repositories, onlyFor: .accessToken, allowsMultiple: true),
                supportsRole: false
            )
        }
    }

    static let importConfig = AccountWizardKindConfig(
        kind: .importFile,
        methods: [.scexportFile],
        selection: nil,
        supportsRole: false
    )

    // MARK: Reconnect

    /// The way `account` connects again, or `nil` when it has none here (a
    /// key file created on this device: remove it and add it again).
    /// Not filtered by the flags: accounts already added keep working
    /// whatever they say.
    static func reconnectMethod(for account: AccountModel) -> AccountWizardMethod? {
        if account.origin == .imported { return .scexportFile }
        switch account.authMethod {
        case .appleIdSignIn: return .appleIdSignIn
        case .googleSignIn:  return .googleSignIn
        // A new token for the same account (the old one expired or was revoked).
        case .accessToken:   return .accessToken
        case .keyFile:       return nil
        }
    }

    static func reconnectKind(for account: AccountModel) -> AccountWizardKindConfig? {
        guard let method = reconnectMethod(for: account) else { return nil }
        let kind: AccountWizardKind = method == .scexportFile ? .importFile : .provider(account.providerType)
        return AccountWizardKindConfig(kind: kind, methods: [method], selection: nil, supportsRole: false)
    }

    /// Whether `account` can be reconnected from the wizard.
    static func canReconnect(_ account: AccountModel) -> Bool {
        reconnectMethod(for: account) != nil
    }
}

// MARK: - Steps

/// The fixed step template (plan §3.1). Optional steps appear only when the
/// config asks for them; the order never changes.
enum AccountWizardStep: String, Hashable, CaseIterable {
    case type
    case method
    case credentials
    case code
    case items
    case review
}

/// The step engine: which steps a config runs, and in which order.
enum AccountWizardFlow {

    /// - Parameters:
    ///   - kind: the kind chosen (or named by the entry); `nil` while on Type.
    ///   - method: the method chosen; `nil` falls back to the kind's
    ///     shortest method (the first of equals), so the progress bar has its
    ///     full length before a choice without growing because a longer
    ///     method is listed first (email and password, flag `appleIdSignIn`).
    static func steps(
        entry: AccountWizardEntry,
        kind: AccountWizardKindConfig?,
        method: AccountWizardMethod?
    ) -> [AccountWizardStep] {
        var steps: [AccountWizardStep] = []
        if entry == .chooseKind { steps.append(.type) }
        guard let kind, let method = method ?? shortestMethod(of: kind, entry: entry) else {
            // Before the type is known: the shortest path.
            return steps + [.credentials, .review]
        }
        let isReconnect = entry.isReconnect
        if !isReconnect, kind.showsMethodStep { steps.append(.method) }
        steps.append(.credentials)
        if method.authStyle.usesTwoFactor { steps.append(.code) }
        if isReconnect { return steps }
        if let selection = kind.selection, selection.applies(to: method) { steps.append(.items) }
        steps.append(.review)
        return steps
    }

    /// The method of `kind` with the fewest steps; the first one on a tie.
    private static func shortestMethod(of kind: AccountWizardKindConfig, entry: AccountWizardEntry) -> AccountWizardMethod? {
        var best: (method: AccountWizardMethod, count: Int)?
        for method in kind.methods {
            let count = steps(entry: entry, kind: kind, method: method).count
            if count < (best?.count ?? .max) { best = (method, count) }
        }
        return best?.method
    }
}
