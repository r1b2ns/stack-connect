import Foundation
import StackProtocols
import StackCoreRust
import APIProviderFirebase

// MARK: - Protocol

@MainActor
protocol AddAccountViewModelProtocol: ObservableObject {
    var uiState: AddAccountUiState { get set }
    func save() async

    // MARK: App Store Connect API key

    /// The `.p8` file named `fileName` was imported into the private key
    /// field: its Key ID (`AuthKey_<KEYID>.p8`) fills an empty Key ID field,
    /// or shows a hint when the field holds another one.
    func privateKeyFileImported(fileName: String)
    /// The local format checks of the App Store Connect key form (run before
    /// leaving the Credentials step). Shows the first problem under its field
    /// and returns `false`; `true` for other providers and Google sign-in.
    func checkKeyFileFormat() -> Bool

    // MARK: Sign in with Google (Google Play and Firebase, plan Phase 2)

    /// Switches between "Sign in with Google" and the service account JSON form.
    func setCredentialMode(_ mode: AddAccountCredentialMode)
    /// Opens Google's sign-in page, then lists what the login can add.
    func signInWithGoogle() async
    /// Asks Google again for the scopes the user left unticked (incremental).
    func grantMissingGoogleAccess() async
    func toggleGoogleItem(_ id: String)
    func setAllGoogleItemsSelected(_ selected: Bool)
    /// The wizard closed without saving: a login signed in here that no
    /// account uses is signed out, so no orphan grant stays on the device.
    func discardUnsavedGoogleLogin() async
}

// MARK: - UiState

struct AddAccountUiState {
    var accountName = ""
    /// A team key's Issuer ID. Not asked (and ignored) for an individual key.
    var issuerID = "" {
        didSet { if issuerID != oldValue { keyIssue = nil } }
    }
    var privateKeyID = "" {
        didSet { if privateKeyID != oldValue { keyIssue = nil } }
    }
    var privateKey = "" {
        didSet { if privateKey != oldValue { keyIssue = nil } }
    }
    /// The first local format problem of the App Store Connect key form,
    /// shown under its field. Cleared as soon as any key field changes.
    var keyIssue: AppStoreConnectKeyIssue?
    /// The Key ID read from the imported `.p8` file name (`AuthKey_<KEYID>.p8`).
    var keyIDFromFileName: String?
    /// App Store Connect: the kind of API key chosen on the Method step.
    var appleKeyType: AppleAPIKeyType = .team
    var firebaseJSON = ""
    var googlePlayJSON = ""
    /// Optional Play Console developer account ID (plan U3): digits, or a
    /// pasted Play Console URL. Empty ⇒ the Users tab asks for it later.
    var googlePlayDeveloperId = ""
    var isValidating = false
    var validationError: String?
    var isSaved = false
    var providerType: ProviderType
    var role: AccountRole = .unspecified

    /// Whether "Sign in with Google" is offered
    /// (`FeatureFlags.isGoogleSignInOffered(for:isConfigured:)`: flag
    /// `googleSignIn`, plus `googlePlaySignIn` for a Play account, a build
    /// with an OAuth client ID).
    var isGoogleSignInAvailable = false
    var credentialMode: AddAccountCredentialMode = .keyFile
    var google = GoogleSignInState()

    var isGoogleSignInMode: Bool {
        isGoogleSignInAvailable && credentialMode == .googleSignIn
    }

    /// The key file form has what the Credentials step needs: the Key ID and
    /// `.p8` key, plus the Issuer ID of a team key (App Store Connect), or the
    /// service account JSON (Firebase, Google Play). Checked for real when
    /// continuing and saving.
    var hasKeyFileCredentials: Bool {
        func filled(_ text: String) -> Bool { !AppStoreConnectKeyFormat.normalizedID(text).isEmpty }
        switch providerType {
        case .apple:
            return filled(privateKeyID) && filled(privateKey) && (appleKeyType == .individual || filled(issuerID))
        case .firebase:   return filled(firebaseJSON)
        case .googlePlay: return filled(googlePlayJSON)
        case .github, .gitlab, .azureDevOps: return false
        }
    }

    /// Anything was entered in a credential field — Issuer ID, Key ID, the
    /// `.p8` key (typed or picked from a file), a service account JSON — or
    /// a Google sign-in got past its start. The account name and the
    /// optional Play developer ID do not count. Only reported as a flag
    /// (`has_input`), never what.
    var hasCredentialInput: Bool {
        func filled(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return filled(issuerID) || filled(privateKeyID) || filled(privateKey)
            || filled(firebaseJSON) || filled(googlePlayJSON)
            || google.step != .idle || google.login != nil
    }

    /// Whether Save can run: a name for the key-file form; something picked
    /// (and, for Play, a name) after signing in with Google.
    var canSave: Bool {
        if isGoogleSignInMode {
            guard google.step == .picking, !google.selectedIds.isEmpty else { return false }
            return providerType != .googlePlay || !accountName.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return !accountName.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var isBusy: Bool {
        isValidating || google.step == .signingIn || google.step == .loading
    }

    /// App Store Connect: an individual API key (chosen on the Method step).
    var isIndividualKey: Bool {
        appleKeyType == .individual
    }

    /// A gentle hint when the imported file's name suggests another Key ID
    /// than the one in the field.
    var keyIDFileNameHint: String? {
        guard let suggested = keyIDFromFileName else { return nil }
        let typed = AppStoreConnectKeyFormat.normalizedID(privateKeyID)
        guard !typed.isEmpty, typed != suggested else { return nil }
        return String(localized: "The file name suggests the Key ID \(suggested). Check that it matches the Key ID above.",
                      comment: "Add App Store Connect account: the imported AuthKey_<Key ID>.p8 file names another Key ID than the one typed. The argument is the Key ID from the file name.")
    }
}

/// How a new Play / Firebase account authenticates (plan G2): the account
/// wizard's "Google account" or "Service account" method.
enum AddAccountCredentialMode: Equatable {
    /// "Sign in with Google": the primary path.
    case googleSignIn
    /// The service account JSON (or, for App Store Connect, the .p8 key): the
    /// advanced path, and the only one when Google sign-in is unavailable.
    case keyFile
}

/// The Google sign-in part of Add Account.
struct GoogleSignInState: Equatable {

    enum Step: Equatable {
        /// Not signed in yet (or the sign-in was cancelled / failed).
        case idle
        /// Google's page is open.
        case signingIn
        /// Listing the Play apps / Firebase projects of the login.
        case loading
        /// The list is shown: pick what to add.
        case picking
    }

    struct Item: Identifiable, Equatable {
        let resource: GoogleAccessibleResource
        /// Already added with this Google login: shown, not selectable.
        let isAlreadyAdded: Bool
        var id: String { resource.id }
    }

    var step: Step = .idle
    var login: GoogleLogin?
    /// The login was new to the device when signed in here.
    var isNewLogin = false
    var items: [Item] = []
    var selectedIds: Set<String> = []
    /// Features left off by unticked checkboxes on the consent page (plan R4).
    var disabledFeatures: [GoogleScopeFeature] = []
    /// The scopes behind `disabledFeatures`, asked again by "Grant Access".
    var missingScopes: [String] = []
    /// A failure to show (sign-in or listing).
    var errorMessage: String?
    /// Information, e.g. a login signed in again whose accounts work again.
    var notice: String?

    var selectableItems: [Item] { items.filter { !$0.isAlreadyAdded } }
    var areAllSelected: Bool {
        let selectable = selectableItems
        return !selectable.isEmpty && selectable.allSatisfy { selectedIds.contains($0.id) }
    }
}

// MARK: - Implementation

@MainActor
final class AddAccountViewModel: AddAccountViewModelProtocol {

    /// Builds the Google Play connection used to validate a new key against the
    /// live service. Injected so tests never hit the network or the Rust core.
    typealias GooglePlayConnectionFactory = (GooglePlayCredentials) -> any GooglePlayAccountConnecting
    /// Validates a new App Store Connect API key against App Store Connect
    /// (through the Rust core). Injected so tests never hit the network.
    typealias AppleCredentialsValidator = @MainActor (AppleCredentials) async throws -> Void

    @Published var uiState: AddAccountUiState

    /// Called after every create attempt (`create_account`, `nil` on
    /// success) and every failed Google sign-in / listing, with why it
    /// failed: the account wizard's `account_wizard_finished` summary.
    var onAttempt: ((AnalyticsFailure?) -> Void)?

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let googlePlayConnectionFactory: GooglePlayConnectionFactory
    private let validateAppleCredentials: AppleCredentialsValidator
    private let analytics: AnalyticsTracking
    private let googleAuth: any GoogleAuthServicing
    private let googleResources: any GoogleResourceListing

    init(
        providerType: ProviderType,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        googlePlayConnectionFactory: @escaping GooglePlayConnectionFactory = { GooglePlayAccountConnection(credentials: $0) },
        appleCredentialsValidator: @escaping AppleCredentialsValidator = { try await AppleAccountConnection(credentials: $0).validateCredentials() },
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        googleResources: (any GoogleResourceListing)? = nil,
        credentialMode: AddAccountCredentialMode? = nil
    ) {
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        self.uiState = AddAccountUiState(providerType: providerType)
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.googlePlayConnectionFactory = googlePlayConnectionFactory
        self.validateAppleCredentials = appleCredentialsValidator
        self.analytics = analytics
        self.googleAuth = googleAuth
        self.googleResources = googleResources ?? GoogleResourceDirectory(tokens: googleAuth)

        let offersGoogle = featureFlags.isGoogleSignInOffered(for: providerType, isConfigured: googleAuth.isConfigured)
            && !GoogleScopeFeature.features(for: providerType).isEmpty
        uiState.isGoogleSignInAvailable = offersGoogle
        // The wizard names the method; Google sign-in only while it is offered.
        switch credentialMode {
        case .keyFile?:      uiState.credentialMode = .keyFile
        case .googleSignIn?: uiState.credentialMode = offersGoogle ? .googleSignIn : .keyFile
        case nil:            uiState.credentialMode = offersGoogle ? .googleSignIn : .keyFile
        }
    }

    func save() async {
        analytics.track(.buttonTap(.save, on: .addAccount))
        let isGoogle = uiState.isGoogleSignInMode
        let outcome: (failure: AnalyticsFailure?, count: Int)
        if isGoogle {
            outcome = await performGoogleSave()
        } else {
            outcome = (await performSave(), 1)
        }
        trackCreateAccount(failure: outcome.failure, googleCount: isGoogle ? outcome.count : nil)
    }

    func privateKeyFileImported(fileName: String) {
        guard uiState.providerType == .apple else { return }
        // The file name is never logged nor sent: it holds the Key ID.
        guard let keyID = AppStoreConnectKeyFormat.keyID(fromFileName: fileName) else {
            uiState.keyIDFromFileName = nil
            return
        }
        uiState.keyIDFromFileName = keyID
        if AppStoreConnectKeyFormat.normalizedID(uiState.privateKeyID).isEmpty {
            uiState.privateKeyID = keyID
            Log.print.info("[AddAccount] Key ID filled in from the imported .p8 file name")
        }
    }

    func checkKeyFileFormat() -> Bool {
        guard let issue = appleKeyIssue() else {
            uiState.keyIssue = nil
            return true
        }
        let failure = reject(issue)
        trackCreateAccount(failure: failure, googleCount: nil)
        return false
    }

    /// One `create_account`, also reported to `onAttempt`. `googleCount`:
    /// the accounts a Google sign-in save added (`nil` for the key-file form).
    private func trackCreateAccount(failure: AnalyticsFailure?, googleCount: Int?) {
        var parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.kind: .string(uiState.providerType.rawValue)]
        if let googleCount {
            // Key-file creates keep their historic parameters (no auth_method).
            parameters[AnalyticsParameterKey.authMethod] = .string(AccountAuthMethod.googleSignIn.analyticsValue)
            if failure == nil {
                parameters[AnalyticsParameterKey.count] = .int(googleCount)
            }
        } else if uiState.providerType == .apple {
            // Whether the key has an Issuer ID, never the key or its IDs.
            let keyType: AnalyticsKeyType = uiState.isIndividualKey ? .individual : .team
            parameters[AnalyticsParameterKey.keyType] = .string(keyType.rawValue)
        }
        if let failure {
            parameters.merge(failure.parameters) { _, new in new }
        }
        analytics.track(.action(
            .createAccount,
            on: .addAccount,
            result: failure == nil ? .success : .failure,
            parameters: parameters
        ))
        onAttempt?(failure)
    }

    /// The first local format problem of the App Store Connect key form;
    /// `nil` when it is fine or the form is not an App Store Connect key.
    private func appleKeyIssue() -> AppStoreConnectKeyIssue? {
        guard uiState.providerType == .apple, !uiState.isGoogleSignInMode else { return nil }
        return AppStoreConnectKeyFormat.issue(
            keyType: uiState.appleKeyType,
            issuerID: uiState.issuerID,
            keyID: uiState.privateKeyID,
            privateKey: uiState.privateKey
        )
    }

    private func reject(_ issue: AppStoreConnectKeyIssue) -> AnalyticsFailure {
        uiState.keyIssue = issue
        uiState.validationError = issue.message
        Log.print.notice("[AddAccount] App Store Connect key rejected locally: \(issue.field.rawValue, privacy: .public)")
        return AnalyticsFailure(category: .validation, field: AnalyticsErrorField(issue.field))
    }

    /// The first local format problem of the Firebase service account key;
    /// `nil` when it is fine or the form is not a Firebase key file.
    private func firebaseKeyIssue() -> FirebaseServiceAccountKeyIssue? {
        guard uiState.providerType == .firebase, !uiState.isGoogleSignInMode else { return nil }
        return FirebaseServiceAccountKeyFormat.issue(in: uiState.firebaseJSON)
    }

    private func reject(_ issue: FirebaseServiceAccountKeyIssue) -> AnalyticsFailure {
        uiState.validationError = issue.message
        Log.print.notice("[AddAccount] Firebase service account key rejected locally: \(issue.code.rawValue, privacy: .public)")
        return issue.analyticsFailure
    }

    /// - Returns: why nothing was saved (for analytics only — the user sees
    ///   `validationError`), or `nil` once the account is saved.
    private func performSave() async -> AnalyticsFailure? {
        guard !uiState.accountName.trimmingCharacters(in: .whitespaces).isEmpty else {
            uiState.validationError = String(localized: "Account name is required.")
            return .validation
        }

        if uiState.providerType == .googlePlay, !GooglePlayDeveloperId.isAcceptable(uiState.googlePlayDeveloperId) {
            let input = uiState.googlePlayDeveloperId
            // The input isn't known to be an ID (it may be any pasted text): private.
            Log.print.error("[AddAccount] Developer ID refused by the normalizer — length: \(input.count, privacy: .public), input: \"\(input)\"")
            uiState.validationError = GooglePlayDeveloperId.invalidMessage
            return .validation
        }

        // Offline format checks of the App Store Connect key, before any
        // network call (and before the duplicate check).
        if let issue = appleKeyIssue() {
            return reject(issue)
        }
        if let issue = firebaseKeyIssue() {
            return reject(issue)
        }

        uiState.isValidating = true
        uiState.validationError = nil
        defer { uiState.isValidating = false }

        do {
            // Check for duplicate credentials
            if let duplicateError = await checkDuplicateCredentials() {
                uiState.validationError = duplicateError
                return .duplicate
            }

            // The role picker is hidden for providers without roles (Google
            // Play): those accounts always keep the default role.
            let account = AccountModel(
                name: uiState.accountName.trimmingCharacters(in: .whitespaces),
                providerType: uiState.providerType,
                role: uiState.providerType.supportsAccountRole ? uiState.role : .unspecified,
                googlePlayDeveloperId: uiState.providerType == .googlePlay
                    ? GooglePlayDeveloperId.normalized(uiState.googlePlayDeveloperId)
                    : nil
            )

            switch uiState.providerType {
            case .apple:
                // Storage format unchanged: the `.p8` base64 body, and an
                // empty Issuer ID for an individual key (the core then signs
                // an individual-key JWT).
                let credentials = AppleCredentials(
                    issuerID: uiState.isIndividualKey ? "" : AppStoreConnectKeyFormat.normalizedID(uiState.issuerID),
                    privateKeyID: AppStoreConnectKeyFormat.normalizedID(uiState.privateKeyID),
                    privateKey: AppStoreConnectKeyFormat.normalizedPrivateKeyBody(uiState.privateKey)
                )

                try await validateAppleCredentials(credentials)

                keychain.setObject(credentials, forKey: "credentials.\(account.id)")

            case .firebase:
                let json = uiState.firebaseJSON.trimmingCharacters(in: .whitespacesAndNewlines)
                // The format was checked above; an unreadable RSA key surfaces
                // here, as an issue (never the framework's raw text).
                let config: FirebaseConfiguration
                do {
                    config = try FirebaseServiceAccountKeyFormat.configuration(fromJSON: json)
                } catch let issue as FirebaseServiceAccountKeyIssue {
                    return reject(issue)
                }
                let provider = BackendEnvironment.firebaseProviders.makeProvider(configuration: config)
                let _ = try await provider.request(FirebaseAPI.v1beta1.projects.get())

                let credentials = FirebaseCredentials(serviceAccountJSON: json)
                keychain.setObject(credentials, forKey: "credentials.\(account.id)")

            case .googlePlay:
                let json = uiState.googlePlayJSON.trimmingCharacters(in: .whitespacesAndNewlines)

                // Offline format check first (empty / malformed / not a service
                // account), then the live check: token exchange + Play Developer
                // Reporting API through the Rust core.
                _ = try GooglePlayServiceAccount(json: json)

                // Storage format unchanged (plan D2): the whole JSON file.
                let credentials = GooglePlayCredentials(serviceAccountJSON: json)
                try await googlePlayConnectionFactory(credentials).validateCredentials()

                keychain.setObject(credentials, forKey: "credentials.\(account.id)")

            case .github, .gitlab, .azureDevOps:
                // Code hosts connect through `CodeHostConnectionViewModel`.
                return AnalyticsFailure(category: .validation)
            }

            do {
                try await storage.save(account, id: account.id)
            } catch {
                uiState.validationError = error.userFacingMessage
                Log.print.error("[AddAccount] Saving the account failed: \(error.localizedDescription)")
                return AnalyticsFailure(error: error, category: .storage)
            }
            uiState.isSaved = true
            AccountsChange.post()
            Log.print.info("[AddAccount] Account saved: \(account.name)")
            return nil

        } catch {
            uiState.validationError = friendlyMessage(for: error)
            Log.print.error("[AddAccount] Validation failed: \(error.localizedDescription)")
            return AnalyticsFailure(error: error)
        }
    }

    // MARK: - Sign in with Google

    func setCredentialMode(_ mode: AddAccountCredentialMode) {
        guard mode != uiState.credentialMode, mode == .keyFile || uiState.isGoogleSignInAvailable else { return }
        analytics.track(.buttonTap(mode == .keyFile ? .useServiceAccount : .useGoogleSignIn, on: .addAccount))
        uiState.credentialMode = mode
        uiState.validationError = nil
    }

    func signInWithGoogle() async {
        guard uiState.isGoogleSignInMode, !uiState.isBusy else { return }
        analytics.track(.buttonTap(.signInWithGoogle, on: .addAccount))
        analytics.track(.action(.googleSignInStarted, on: .addAccount, parameters: kindParameters))

        let previous = uiState.google
        uiState.google.errorMessage = nil
        uiState.google.notice = nil
        uiState.validationError = nil
        uiState.google.step = .signingIn

        do {
            let result = try await googleAuth.signIn(scopes: GoogleOAuthScope.signIn)
            let usable = applyGrant(result)
            trackSignIn(result: usable ? .success : .failure, missingScopeCount: result.missingScopes.count, failure: usable ? nil : AnalyticsFailure(category: .scopeDenied))
            if usable {
                await loadGoogleResources(isReturningLogin: !result.isNewLogin)
            }
        } catch {
            handleSignInError(error, restoring: previous)
        }
    }

    func grantMissingGoogleAccess() async {
        guard let login = uiState.google.login, !uiState.google.missingScopes.isEmpty, !uiState.isBusy else { return }
        analytics.track(.buttonTap(.grantMissingAccess, on: .addAccount))

        let previous = uiState.google
        let wasUsable = previous.step == .picking
        uiState.google.errorMessage = nil
        uiState.google.step = .signingIn

        do {
            let result = try await googleAuth.requestAdditionalScopes(uiState.google.missingScopes, for: login.loginId)
            let missing = googleAuth.missingScopes(GoogleOAuthScope.signIn, for: login.loginId)
            let usable = applyGrant(GoogleSignInResult(
                login: result.login,
                requestedScopes: result.requestedScopes,
                missingScopes: missing,
                isNewLogin: false
            ))
            trackSignIn(result: usable ? .success : .failure, missingScopeCount: missing.count, failure: usable ? nil : AnalyticsFailure(category: .scopeDenied))
            if usable {
                if wasUsable {
                    uiState.google.step = .picking
                    uiState.google.items = previous.items
                    uiState.google.selectedIds = previous.selectedIds
                } else {
                    await loadGoogleResources(isReturningLogin: true)
                }
            }
        } catch {
            handleSignInError(error, restoring: previous)
        }
    }

    func toggleGoogleItem(_ id: String) {
        guard uiState.google.selectableItems.contains(where: { $0.id == id }) else { return }
        if uiState.google.selectedIds.contains(id) {
            uiState.google.selectedIds.remove(id)
        } else {
            uiState.google.selectedIds.insert(id)
        }
    }

    func setAllGoogleItemsSelected(_ selected: Bool) {
        analytics.track(.buttonTap(selected ? .selectAll : .selectNone, on: .addAccount))
        uiState.google.selectedIds = selected ? Set(uiState.google.selectableItems.map(\.id)) : []
    }

    func discardUnsavedGoogleLogin() async {
        guard !uiState.isSaved, uiState.google.isNewLogin, let login = uiState.google.login else { return }
        let all = (try? await storage.fetchAll(AccountModel.self)) ?? []
        guard GoogleLoginReferences.accounts(using: login.loginId, in: all, keychain: keychain).isEmpty else { return }
        Log.print.info("[AddAccount] Closed without saving: signing out the unused Google login")
        await googleAuth.signOut(loginId: login.loginId)
    }

    // MARK: Sign in with Google — private

    private var kindParameters: [String: AnalyticsValue] {
        [AnalyticsParameterKey.kind: .string(uiState.providerType.rawValue)]
    }

    /// One `google_sign_in`; a failure is also reported to `onAttempt`.
    private func trackSignIn(result: AnalyticsResult, missingScopeCount: Int? = nil, failure: AnalyticsFailure? = nil) {
        var parameters = kindParameters
        if let missingScopeCount {
            parameters[AnalyticsParameterKey.missingScopeCount] = .int(missingScopeCount)
        }
        if let failure {
            parameters.merge(failure.parameters) { _, new in new }
        }
        analytics.track(.action(.googleSignIn, on: .addAccount, result: result, parameters: parameters))
        if result == .failure {
            onAttempt?(failure ?? .unknown)
        }
    }

    /// Keeps the login and works out which features the missing scopes turn
    /// off. - Returns: whether the provider can list anything to add.
    private func applyGrant(_ result: GoogleSignInResult) -> Bool {
        let provider = uiState.providerType
        if uiState.google.login?.loginId != result.login.loginId {
            uiState.google.isNewLogin = result.isNewLogin
        }
        uiState.google.login = result.login
        uiState.google.disabledFeatures = GoogleScopeFeature.disabled(by: result.missingScopes, for: provider)
        uiState.google.missingScopes = uiState.google.disabledFeatures.map(\.scope)

        let requiredMissing = GoogleScopeFeature.requiredScopes(for: provider).filter(result.missingScopes.contains)
        guard requiredMissing.isEmpty else {
            Log.print.notice("[AddAccount] Google sign-in without a required scope (\(requiredMissing.count, privacy: .public) missing)")
            uiState.google.step = .idle
            uiState.google.items = []
            uiState.google.selectedIds = []
            uiState.google.errorMessage = String(localized: "Google didn't grant the access StackConnect needs to list your \(provider.displayName) data. Tap Grant Access and keep every checkbox ticked.")
            return false
        }
        if provider == .googlePlay, uiState.accountName.trimmingCharacters(in: .whitespaces).isEmpty {
            uiState.accountName = result.login.email ?? ""
        }
        return true
    }

    private func handleSignInError(_ error: Error, restoring previous: GoogleSignInState) {
        if case GoogleAuthError.cancelled = error {
            Log.print.info("[AddAccount] Google sign-in cancelled")
            uiState.google = previous
            uiState.google.errorMessage = nil
            trackSignIn(result: .cancelled)
            return
        }
        uiState.google = previous
        uiState.google.errorMessage = error.userFacingMessage
        Log.print.error("[AddAccount] Google sign-in failed: \(error.localizedDescription, privacy: .public)")
        trackSignIn(result: .failure, failure: AnalyticsFailure(error: error))
    }

    /// Lists the Play apps / Firebase projects of the login and marks those
    /// already added with it.
    private func loadGoogleResources(isReturningLogin: Bool) async {
        guard let login = uiState.google.login else { return }
        uiState.google.step = .loading

        let resources: [GoogleAccessibleResource]
        do {
            switch uiState.providerType {
            case .googlePlay: resources = try await googleResources.playApps(loginId: login.loginId)
            case .firebase:   resources = try await googleResources.firebaseProjects(loginId: login.loginId)
            case .apple, .github, .gitlab, .azureDevOps:      resources = []
            }
        } catch {
            uiState.google.step = .idle
            uiState.google.errorMessage = error.userFacingMessage
            Log.print.error("[AddAccount] Listing what the Google login can access failed: \(error.localizedDescription, privacy: .public)")
            let failure = AnalyticsFailure(error: error)
            analytics.track(.action(.load, on: .addAccount, result: .failure,
                                    parameters: kindParameters.merging(failure.parameters) { _, new in new }))
            // Nothing can be added from this sign-in: a failed attempt.
            onAttempt?(failure)
            return
        }

        let existing = await existingAccounts(using: login.loginId)
        let added = alreadyAddedIds(by: existing, among: resources)
        uiState.google.items = resources.map { GoogleSignInState.Item(resource: $0, isAlreadyAdded: added.contains($0.id)) }
        uiState.google.selectedIds = Set(uiState.google.selectableItems.map(\.id))
        uiState.google.step = .picking

        if isReturningLogin, !existing.isEmpty {
            uiState.google.notice = String(localized: "You signed in again as \(login.displayName). Accounts already added with this Google account work again.")
        }
        if resources.isEmpty {
            uiState.google.errorMessage = uiState.providerType == .googlePlay
                ? String(localized: "This Google account can't see any Google Play app. Sign in with the account that has access in Play Console.")
                : String(localized: "This Google account can't see any Firebase project. Sign in with the account that has access in the Firebase console.")
        }
    }

    private func existingAccounts(using loginId: String) async -> [AccountModel] {
        let all = (try? await storage.fetchAll(AccountModel.self)) ?? []
        let sameProvider = all.filter { $0.providerType == uiState.providerType }
        return GoogleLoginReferences.accounts(using: loginId, in: sameProvider, keychain: keychain)
    }

    /// Play: what an existing Play account of this login already covers (all
    /// apps when it has no scope). Firebase: the project of each account.
    private func alreadyAddedIds(by accounts: [AccountModel], among resources: [GoogleAccessibleResource]) -> Set<String> {
        var ids = Set<String>()
        for account in accounts {
            for resource in resources where account.allowsApp(bundleId: resource.id) {
                ids.insert(resource.id)
            }
        }
        return ids
    }

    /// Creates the accounts picked after signing in with Google.
    /// - Returns: why nothing was saved (analytics only) and how many accounts were added.
    private func performGoogleSave() async -> (failure: AnalyticsFailure?, count: Int) {
        guard let login = uiState.google.login, uiState.google.step == .picking else {
            uiState.validationError = String(localized: "Sign in with Google first.")
            return (.validation, 0)
        }
        let selected = uiState.google.selectableItems.filter { uiState.google.selectedIds.contains($0.id) }
        guard !selected.isEmpty else {
            uiState.validationError = uiState.providerType == .googlePlay
                ? String(localized: "Select at least one app.")
                : String(localized: "Select at least one project.")
            return (.validation, 0)
        }

        uiState.isValidating = true
        uiState.validationError = nil
        defer { uiState.isValidating = false }

        let accounts: [AccountModel]
        switch uiState.providerType {
        case .googlePlay:
            let name = uiState.accountName.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else {
                uiState.validationError = String(localized: "Account name is required.")
                return (.validation, 0)
            }
            guard GooglePlayDeveloperId.isAcceptable(uiState.googlePlayDeveloperId) else {
                uiState.validationError = GooglePlayDeveloperId.invalidMessage
                return (.validation, 0)
            }
            if let existing = await existingAccounts(using: login.loginId).first {
                // One Play account per Google login: the sync would fetch the
                // same apps twice otherwise.
                uiState.validationError = String(localized: "This Google account is already added as \"\(existing.name)\".")
                return (.duplicate, 0)
            }
            // Everything picked ⇒ no scope, so apps added later in Play Console show up too.
            let everything = selected.count == uiState.google.items.count
            accounts = [AccountModel(
                name: name,
                providerType: .googlePlay,
                appsBundles: everything ? nil : selected.map(\.id).sorted(),
                googlePlayDeveloperId: GooglePlayDeveloperId.normalized(uiState.googlePlayDeveloperId),
                authMethod: .googleSignIn
            )]
        case .firebase:
            // One account per project, named after it: the same shape as a
            // project's service account (plan G5).
            accounts = selected.map { item in
                AccountModel(
                    name: item.resource.title,
                    providerType: .firebase,
                    role: uiState.role,
                    appsBundles: [item.id],
                    authMethod: .googleSignIn
                )
            }
        case .apple, .github, .gitlab, .azureDevOps:
            return (.validation, 0)
        }

        var saved = 0
        for account in accounts {
            switch account.providerType {
            case .googlePlay:
                keychain.setObject(GooglePlayCredentials(googleLoginId: login.loginId), forKey: "credentials.\(account.id)")
            default:
                keychain.setObject(FirebaseCredentials(googleLoginId: login.loginId), forKey: "credentials.\(account.id)")
            }
            do {
                try await storage.save(account, id: account.id)
                saved += 1
            } catch {
                keychain.removeObject(forKey: "credentials.\(account.id)")
                Log.print.error("[AddAccount] Saving a Google sign-in account failed: \(error.localizedDescription)")
                uiState.validationError = error.userFacingMessage
                if saved > 0 { AccountsChange.post() }
                return (AnalyticsFailure(error: error, category: .storage), saved)
            }
        }

        uiState.isSaved = true
        AccountsChange.post()
        Log.print.info("[AddAccount] Added \(saved, privacy: .public) \(self.uiState.providerType.rawValue, privacy: .public) account(s) with Google sign-in")
        return (nil, saved)
    }

    // MARK: - Private

    private func friendlyMessage(for error: Error) -> String {
        switch uiState.providerType {
        case .googlePlay:
            return GooglePlayErrorTranslator.friendlyMessage(for: error)
        case .apple:
            // The key passed the local format checks, so the core's `.Auth`
            // (or a bare 401) means App Store Connect refused it.
            return Self.isAppleKeyRefusal(error) ? Self.appleKeyRefusedMessage(for: uiState.appleKeyType) : error.userFacingMessage
        case .firebase, .github, .gitlab, .azureDevOps:
            return error.userFacingMessage
        }
    }

    /// App Store Connect answered 401 to a well-formed key.
    static func isAppleKeyRefusal(_ error: Error) -> Bool {
        switch error as? StackError {
        case .Auth?:
            return true
        case .Http(let status, _)?:
            return status == 401
        default:
            return false
        }
    }

    /// What to check when App Store Connect refuses a `keyType` key.
    static func appleKeyRefusedMessage(for keyType: AppleAPIKeyType) -> String {
        switch keyType {
        case .team:
            return String(localized: "App Store Connect didn't accept this team API key. Check that:\n• the Key ID matches the downloaded file (AuthKey_<Key ID>.p8);\n• the Issuer ID is the one at the top of the Team Keys page;\n• the key wasn't revoked in App Store Connect;\n• you have the Admin role.",
                          comment: "Add App Store Connect account: App Store Connect refused the team API key (HTTP 401). A list of what to check.")
        case .individual:
            return String(localized: "App Store Connect didn't accept this individual API key. Check that:\n• the Key ID matches the downloaded file (AuthKey_<Key ID>.p8);\n• the key was created in Users and Access › your user › Individual API Key (a team key needs the Team API Key option);\n• the key wasn't revoked in App Store Connect.",
                          comment: "Add App Store Connect account: App Store Connect refused the individual API key (HTTP 401). A list of what to check.")
        }
    }

    private func checkDuplicateCredentials() async -> String? {
        guard let allAccounts = try? await storage.fetchAll(AccountModel.self) else { return nil }
        let sameTypeAccounts = allAccounts.filter { $0.providerType == uiState.providerType }
        let newName = uiState.accountName.trimmingCharacters(in: .whitespaces)

        // Google Play: same service account = same `client_email` (plan D4), so a
        // re-formatted or re-downloaded key of that account is caught too. An
        // unparseable new key is not a duplicate: save() reports why.
        if uiState.providerType == .googlePlay {
            guard let existing = GooglePlayDuplicateAccountFinder.existingAccount(
                matching: uiState.googlePlayJSON,
                in: sameTypeAccounts,
                keychain: keychain
            ) else {
                return nil
            }
            return String(localized: "An account with these credentials already exists: \"\(existing.name)\".")
        }

        for existing in sameTypeAccounts {
            switch uiState.providerType {
            case .apple:
                // Same team key may be registered again under a different name/role.
                // Only block an EXACT duplicate: same private key AND same account name.
                if let creds: AppleCredentials = keychain.object(forKey: "credentials.\(existing.id)"), !creds.isWebSession {
                    // Compared normalized: older items may keep a line break
                    // or a carriage return the form now strips.
                    let newKey = AppStoreConnectKeyFormat.normalizedPrivateKeyBody(uiState.privateKey)
                    let storedKey = AppStoreConnectKeyFormat.normalizedPrivateKeyBody(creds.privateKey)
                    if storedKey == newKey && existing.name == newName {
                        return String(localized: "An account with these credentials already exists: \"\(existing.name)\".")
                    }
                }
            case .firebase:
                if let creds: FirebaseCredentials = keychain.object(forKey: "credentials.\(existing.id)") {
                    let newJSON = uiState.firebaseJSON.trimmingCharacters(in: .whitespacesAndNewlines)
                    if creds.serviceAccountJSON == newJSON {
                        return String(localized: "An account with these credentials already exists: \"\(existing.name)\".")
                    }
                }
            case .googlePlay, .github, .gitlab, .azureDevOps:
                break // Handled above.
            }
        }

        return nil
    }
}
