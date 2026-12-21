import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol AccountWizardViewModelProtocol: ObservableObject {
    associatedtype Connection: AddAccountViewModelProtocol
    associatedtype AppleSignIn: AppleIdSignInViewModelProtocol
    associatedtype CodeHost: CodeHostConnectionViewModelProtocol

    var uiState: AccountWizardUiState { get set }
    /// The key file / Google sign-in engine of the chosen store (API key,
    /// service account, Google account), once on its Credentials step.
    var connection: Connection? { get }
    /// The email and password sign-in (App Store Connect), once on its
    /// Credentials step.
    var appleSignIn: AppleSignIn? { get }
    /// The personal access token engine (GitHub, GitLab, Azure DevOps), once
    /// on its Credentials step.
    var codeHost: CodeHost? { get }

    /// The bottom button of the current step, `nil` when the step has none
    /// (Type: a row tap goes on).
    var primaryTitle: String? { get }
    /// The toolbar's twin of the primary button (same action and state):
    /// "Continue" on Credentials, "Add" / "Import" on Review, the bottom
    /// button's title elsewhere. `nil` when there is no primary button.
    var toolbarPrimaryTitle: String? { get }
    /// Credentials, Items and Review have only the toolbar button; Code
    /// keeps the bottom one too.
    var showsBottomPrimaryButton: Bool { get }
    var canContinue: Bool { get }
    var canGoBack: Bool { get }
    /// Cancel next to Back: only on the App Store Connect API key Credentials
    /// step of a new account (its first Cancel may offer email and password).
    /// Every other step shows Back or Cancel, never both.
    var showsCancelBesideBack: Bool { get }

    /// Type step: picks the kind and goes on.
    func chooseKind(_ kind: AccountWizardKind)
    /// Method step: picks the method and goes on.
    func chooseMethod(_ method: AccountWizardMethod)
    /// The bottom button: Continue, Continue with Google, Verify, Connect,
    /// Import or Sign In Again, depending on the step and method.
    func primaryAction() async
    func goBack()

    /// The Credentials step appeared: the connection guide opens on its own
    /// before the first connection (flag `accountConnectionGuide`).
    func credentialsStepDidAppear()
    /// "How It Works": the connection guide again.
    func showConnectionGuide()
    func dismissConnectionGuide()

    /// Import: the `.scexport` file picked.
    func selectImportFile(_ url: URL)
    /// Import: the file picker closed without a file.
    func importFilePickerCancelled()
    /// Import: the file picker failed.
    func importFilePickerFailed()

    /// Cancel: reports the `button_tap` with `has_input` and `attempts`.
    /// The caller then closes the wizard.
    func cancel()

    /// The App Store Connect API key Credentials step can switch to email
    /// and password in place (flag `appleIdSignIn` ON only).
    var canSwitchToEmailAndPassword: Bool { get }
    /// "No computer nearby? Use email and password": the method becomes
    /// email and password, on its Credentials step, without going back.
    func switchToEmailAndPassword()
    /// The Cancel button. Returns `true` when the caller should close the
    /// wizard now (the `cancel` tap is already reported). On the API key
    /// Credentials step with email and password offered, the first Cancel of
    /// the wizard shows the rescue prompt instead and returns `false`.
    func requestCancel() -> Bool
    /// Rescue prompt: "Use Email and Password".
    func acceptCancelRescue()
    /// Rescue prompt: "Cancel Anyway". Reports the `cancel` tap; the caller
    /// then closes the wizard.
    func declineCancelRescue()
    /// Rescue prompt dismissed without an answer: reports `rescue_dismissed`
    /// once, and nothing if the prompt was already closed by an answer.
    func dismissCancelRescue()
    /// Done screen: "Add Another Account", back to the Type step. Does
    /// nothing when the screen doesn't offer it (reconnect, onboarding).
    func addAnotherAccount()
    /// The wizard is going away: an unfinished sign-in is dropped.
    func discard() async
}

// MARK: - UiState

/// The connection guide over the wizard (flag `accountConnectionGuide`).
enum AccountWizardGuide: String, Identifiable, Equatable {
    /// On its own, before the first connection: Skip / Continue go on to the
    /// credentials, Cancel closes the wizard.
    case firstConnection
    /// From "How It Works": Done closes it.
    case reopened

    var id: String { rawValue }
}

/// The `.scexport` file of an import.
struct AccountWizardImportState: Equatable {
    var fileURL: URL?
    /// Shown on the file row; never the content.
    var fileName: String?
    /// The password the file was encrypted with. Cleared once imported.
    var password = ""
    /// The account name read from the file, once it could be decrypted.
    var fileAccountName: String?
    /// The name to import it under (Review).
    var accountName = ""

    var canDecrypt: Bool { fileURL != nil && !password.isEmpty }
    /// A file was picked or a password typed (`has_input`).
    var hasInput: Bool { fileURL != nil || !password.isEmpty }
    var isDecrypted: Bool { fileAccountName != nil }
}

/// What the done screen says.
struct AccountWizardResult: Equatable {
    /// The store of the accounts, `nil` when unknown.
    let provider: ProviderType?
    /// The accounts added (or the one reconnected).
    let names: [String]
    let isReconnect: Bool
}

struct AccountWizardUiState {
    var config: AccountWizardConfig
    /// Who opened the wizard: the onboarding ends it with a single "OK".
    var origin: AccountWizardOrigin = .standard
    /// The kind chosen on Type, or named by the entry.
    var kind: AccountWizardKindConfig?
    /// The method chosen on Method, or the kind's only one.
    var method: AccountWizardMethod?
    var step: AccountWizardStep
    var isWorking = false
    /// A failure of the wizard itself (import, reconnect). The connection
    /// engines show their own errors.
    var errorMessage: String?
    var result: AccountWizardResult?
    var importFile = AccountWizardImportState()
    /// Flag `accountConnectionGuide`: the guide and "How It Works".
    var isConnectionGuideEnabled = false
    var guide: AccountWizardGuide?
    /// Flag `networkAudit`: the guide's analytics footnote points to the
    /// Audit in Settings.
    var isNetworkAuditEnabled = false
    /// "Don't have a key at hand?": offered once per wizard when cancelling
    /// the API key Credentials step (flag `appleIdSignIn` ON).
    var isShowingCancelRescue = false

    init(config: AccountWizardConfig) {
        self.config = config
        self.kind = config.initialKind
        self.method = config.initialMethod
        self.step = Self.firstStep(for: config)
    }

    static func firstStep(for config: AccountWizardConfig) -> AccountWizardStep {
        // The method is already chosen: past Method, straight to its form.
        if config.startsOnCredentials { return .credentials }
        return AccountWizardFlow.steps(entry: config.entry, kind: config.initialKind, method: config.initialMethod).first ?? .credentials
    }

    var entry: AccountWizardEntry { config.entry }

    var reconnectAccount: AccountModel? {
        if case .reconnect(let account) = config.entry { return account }
        return nil
    }

    var steps: [AccountWizardStep] {
        AccountWizardFlow.steps(entry: config.entry, kind: kind, method: method)
    }

    var stepIndex: Int { steps.firstIndex(of: step) ?? 0 }

    /// The Type step of a `.chooseKind` entry. Back to it, the kind chosen
    /// before is kept (choosing it again keeps what was typed), but nothing
    /// is chosen yet as far as the header goes: neutral tint, shortest path.
    var isChoosingKind: Bool { entry == .chooseKind && step == .type }

    /// The number of steps the header shows. `steps` still drives moving on.
    var stepCount: Int {
        isChoosingKind
            ? AccountWizardFlow.steps(entry: entry, kind: nil, method: nil).count
            : steps.count
    }

    /// The store whose color tints the wizard: none while choosing the kind.
    var tintProvider: ProviderType? {
        isChoosingKind ? nil : provider
    }

    /// 0...1, the current step included.
    var progress: Double {
        guard stepCount > 0 else { return 0 }
        return Double(stepIndex + 1) / Double(stepCount)
    }

    var isFinished: Bool { result != nil }

    /// The done screen's closing button: "OK" in the onboarding, else
    /// "Done" after a reconnect and "View in List" after adding.
    var doneCloseAction: AccountWizardDoneCloseAction {
        if origin == .onboarding { return .ok }
        return result?.isReconnect == true ? .done : .viewInList
    }

    /// "Add Another Account" on the done screen: after adding, outside the
    /// onboarding (there it would restart the wizard instead of going back).
    var offersAddAnother: Bool {
        guard let result, !result.isReconnect else { return false }
        return origin != .onboarding
    }

    /// The store being connected (the import's store is read from its file).
    var provider: ProviderType? {
        reconnectAccount?.providerType ?? kind?.kind.provider
    }

    /// The methods the connection guide describes: the chosen kind's store
    /// methods, in the kind's order (email and password first while flag
    /// `appleIdSignIn` puts it there). Team and individual API keys are one
    /// method for the guide.
    var guideMethods: [AccountConnectionMethod] {
        var methods: [AccountConnectionMethod] = []
        for method in kind?.methods.compactMap(\.connectionMethod) ?? [] where !methods.contains(method) {
            methods.append(method)
        }
        return methods
    }

    /// The method the user picked, once past the Type and Method steps: the
    /// guide then explains only its credential. `nil` before a choice.
    var guideChosenMethod: AccountConnectionMethod? {
        guard step != .type, step != .method, let chosen = method?.connectionMethod,
              guideMethods.contains(chosen) else { return nil }
        return chosen
    }
}

// MARK: - Implementation

/// The one account wizard (plan `unified-accounts.md` §3): every entry point
/// opens it with an `AccountWizardConfig`, and only that config changes.
///
/// It owns the step engine and reuses the existing connection logic behind
/// one Credentials component per `AuthStyle`:
/// - `.configFile`: `AddAccountViewModel` (API key, service account JSON:
///   validated and saved as before) or `AccountImporter` (`.scexport`);
/// - `.credentials`: `AppleIdSignInViewModel` (email, password, two-factor
///   code, teams; signing in again for a reconnect);
/// - `.webSignIn`: `AddAccountViewModel`'s Google sign-in, or
///   `GoogleAccessRecovery` for a reconnect.
@MainActor
final class AccountWizardViewModel: AccountWizardViewModelProtocol {

    typealias ConnectionFactory = @MainActor (ProviderType, AddAccountCredentialMode) -> AddAccountViewModel
    typealias AppleSignInFactory = @MainActor (AppleIdSignInMode) -> AppleIdSignInViewModel
    /// The code host engine of a host; the account when reconnecting.
    typealias CodeHostFactory = @MainActor (CodeHostKind, AccountModel?) -> CodeHostConnectionViewModel
    /// Decrypts a `.scexport` file. - Returns: the account name it holds.
    typealias ImportPreviewer = (URL, String) throws -> String

    @Published var uiState: AccountWizardUiState {
        didSet { session.note(uiState) }
    }
    @Published private(set) var connection: AddAccountViewModel?
    @Published private(set) var appleSignIn: AppleIdSignInViewModel?
    @Published private(set) var codeHost: CodeHostConnectionViewModel?

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    /// The injected tracker wrapped in `AccountWizardAnalyticsTracker`
    /// (`source`, `provider` on the wizard's events).
    private let analytics: AnalyticsTracking
    /// The same tracker, for the view's `\.analytics` (the steps'
    /// `.trackScreen`).
    let wizardAnalytics: AccountWizardAnalyticsTracker
    private let googleAuth: any GoogleAuthServicing
    /// What a Google login can see: checks that a restored account's project
    /// or apps are reachable before linking a fresh login to it.
    private let googleResources: any GoogleResourceListing
    private let connectionGuide: any ConnectionGuideStoring
    private let makeConnection: ConnectionFactory
    private let makeAppleSignIn: AppleSignInFactory
    private let makeCodeHost: CodeHostFactory
    private let previewImport: ImportPreviewer
    private let importer: AccountImporter
    private let requestSync: () -> Void
    private let featureFlags: FeatureFlags
    private var flagCancellables = Set<AnyCancellable>()

    /// The engines already created, per method, so Back keeps what was typed.
    private var connections: [AccountWizardMethod: AddAccountViewModel] = [:]
    private var connectionCancellables = Set<AnyCancellable>()
    private var appleCancellables = Set<AnyCancellable>()
    private var codeHostCancellables = Set<AnyCancellable>()
    /// What `account_wizard_finished` reports when the wizard closes.
    private var session = AccountWizardSession()
    /// The entry the wizard opened with ("Add Another Account" resets it).
    private let openingEntry: AccountWizardEntry
    /// The cancel rescue prompt was shown in this wizard: never twice.
    private var hasOfferedCancelRescue = false

    init(
        entry: AccountWizardEntry,
        origin: AccountWizardOrigin = .standard,
        source: AccountWizardSource? = nil,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        googleResources: (any GoogleResourceListing)? = nil,
        connectionGuide: any ConnectionGuideStoring = ConnectionGuideStore(),
        makeConnection: ConnectionFactory? = nil,
        makeAppleSignIn: AppleSignInFactory? = nil,
        makeCodeHost: CodeHostFactory? = nil,
        previewImport: ImportPreviewer? = nil,
        requestSync: (() -> Void)? = nil,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        let wizardAnalytics = AccountWizardAnalyticsTracker(base: analytics,
                                                            source: AccountWizardSource.resolve(source, origin: origin))
        let config = AccountWizardConfig.make(
            entry: entry,
            featureFlags: featureFlags,
            isGoogleSignInConfigured: googleAuth.isConfigured
        )
        var state = AccountWizardUiState(config: config)
        state.origin = origin
        state.isConnectionGuideEnabled = featureFlags.isEnabled(.accountConnectionGuide)
        state.isNetworkAuditEnabled = featureFlags.isEnabled(.networkAudit)
        self.uiState = state
        self.openingEntry = entry
        self.storage = storage
        self.keychain = keychain
        self.analytics = wizardAnalytics
        self.wizardAnalytics = wizardAnalytics
        self.googleAuth = googleAuth
        self.googleResources = googleResources ?? GoogleResourceDirectory(tokens: googleAuth)
        self.connectionGuide = connectionGuide
        self.featureFlags = featureFlags
        self.importer = AccountImporter(storage: storage, keychain: keychain, featureFlags: featureFlags)
        self.makeConnection = makeConnection ?? { provider, mode in
            AddAccountViewModel(
                providerType: provider,
                storage: storage,
                keychain: keychain,
                analytics: wizardAnalytics,
                featureFlags: featureFlags,
                googleAuth: googleAuth,
                credentialMode: mode
            )
        }
        self.makeAppleSignIn = makeAppleSignIn ?? { mode in
            // Signing in again resumes the code step an automatic sign-in left.
            AppleIdSignInViewModel(
                mode: mode,
                storage: storage,
                keychain: keychain,
                analytics: wizardAnalytics,
                autoReauth: AppleSessionAutoReauthenticator.shared,
                featureFlags: featureFlags
            )
        }
        self.makeCodeHost = makeCodeHost ?? { host, account in
            CodeHostConnectionViewModel(
                host: host,
                reconnectAccount: account,
                storage: storage,
                keychain: keychain,
                analytics: wizardAnalytics
            )
        }
        self.previewImport = previewImport ?? Self.previewImportFile
        self.requestSync = requestSync ?? { _ = SyncService.shared.syncAll(trigger: .foreground, screen: nil) }

        wizardAnalytics.currentProvider = { [weak self] in self?.uiState.kind?.kind.provider }
        Log.print.info("[AccountWizard] Opened: \(entry.id, privacy: .public), origin: \(String(describing: origin), privacy: .public), source: \(wizardAnalytics.source.rawValue, privacy: .public)")
        session.note(uiState)
        if uiState.step == .credentials { prepareCredentials() }

        // Remote Config changed a flag while the wizard is open.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
            .store(in: &flagCancellables)
    }

    // MARK: - Feature Flags

    /// Follows a flag change (Remote Config, live) without pulling the rug
    /// from under the user:
    /// - the connection guide (`accountConnectionGuide`) and the audit
    ///   footnote follow at once (an open guide closes when turned OFF);
    /// - on Type and Method, the kinds and methods offered are rebuilt
    ///   (`googlePlayAccounts`, code host flags, `appleIdSignIn`, Google
    ///   sign-in): a kind or method that disappeared is dropped (a Method
    ///   step whose kind is gone goes back to Type; one left with a single
    ///   method moves on to its form);
    /// - a form already open, a later step, a reconnect and a finished
    ///   wizard keep what they show: the user is mid-connection, and the
    ///   refreshed choices apply if they go back.
    func applyFeatureFlags() {
        uiState.isConnectionGuideEnabled = featureFlags.isEnabled(.accountConnectionGuide)
        uiState.isNetworkAuditEnabled = featureFlags.isEnabled(.networkAudit)
        if !uiState.isConnectionGuideEnabled, uiState.guide != nil {
            uiState.guide = nil
        }
        guard !uiState.entry.isReconnect, !uiState.isFinished, !uiState.isWorking else { return }
        let config = AccountWizardConfig.make(
            entry: uiState.entry,
            featureFlags: featureFlags,
            isGoogleSignInConfigured: googleAuth.isConfigured
        )
        guard config != uiState.config else { return }
        Log.print.info("[AccountWizard] Feature flags changed: kinds and methods rebuilt")
        uiState.config = config

        let refreshedKind = uiState.kind.flatMap { Self.kindConfig(for: $0.kind, in: config) }
        switch uiState.step {
        case .type:
            if refreshedKind == nil, uiState.kind != nil {
                resetEngines()
                uiState.method = nil
            } else if let refreshedKind, let method = uiState.method, !refreshedKind.methods.contains(method) {
                uiState.method = refreshedKind.defaultMethod
            }
            uiState.kind = refreshedKind
        case .method:
            guard let refreshedKind else {
                guard uiState.entry == .chooseKind else { return }
                resetEngines()
                uiState.kind = nil
                uiState.method = nil
                uiState.step = .type
                return
            }
            uiState.kind = refreshedKind
            if let method = uiState.method, !refreshedKind.methods.contains(method) {
                uiState.method = refreshedKind.defaultMethod
            }
            if !uiState.steps.contains(.method) {
                // A single method left: no choice to make, straight to its form.
                uiState.method = refreshedKind.defaultMethod
                uiState.step = .credentials
                prepareCredentials()
            }
        case .credentials, .code, .items, .review:
            // Refresh the kind for Back only when the open flow keeps its shape.
            if let refreshedKind, let method = uiState.method, refreshedKind.methods.contains(method),
               refreshedKind.showsMethodStep == uiState.kind?.showsMethodStep {
                uiState.kind = refreshedKind
            }
        }
    }

    /// `kind` in `config`, as the entry limits it (`.addApiKey`: API keys only).
    private static func kindConfig(for kind: AccountWizardKind, in config: AccountWizardConfig) -> AccountWizardKindConfig? {
        if let initial = config.initialKind, initial.kind == kind { return initial }
        return config.kindConfig(for: kind)
    }

    // MARK: - Bottom button

    var primaryTitle: String? {
        guard !uiState.isFinished else { return nil }
        switch uiState.step {
        case .type, .method:
            // A row tap goes on.
            return nil
        case .items:
            return String(localized: "Continue")
        case .code:
            return String(localized: "Verify")
        case .credentials:
            return credentialsPrimaryTitle
        case .review:
            return uiState.kind?.kind == .importFile
                ? String(localized: "Import Account", comment: "Account wizard: last button of an import.")
                : String(localized: "Connect Account", comment: "Account wizard: last button, adds the account(s).")
        }
    }

    var toolbarPrimaryTitle: String? {
        guard primaryTitle != nil else { return nil }
        switch uiState.step {
        case .credentials:
            return String(localized: "Continue")
        case .review:
            return uiState.kind?.kind == .importFile
                ? String(localized: "Import")
                : String(localized: "Add")
        case .type, .method, .items, .code:
            return primaryTitle
        }
    }

    var showsBottomPrimaryButton: Bool {
        guard primaryTitle != nil else { return false }
        switch uiState.step {
        case .credentials, .items, .review:
            return false
        case .type, .method, .code:
            return true
        }
    }

    private var credentialsPrimaryTitle: String {
        let isReconnect = uiState.entry.isReconnect
        switch uiState.method {
        case .googleSignIn?:
            if isReconnect { return String(localized: "Sign In Again", comment: "Account wizard: reconnects a Google account on Google's page.") }
            return connection?.uiState.google.step == .picking
                ? String(localized: "Continue")
                : String(localized: "Continue with Google", comment: "Account wizard: opens Google's sign-in page.")
        case .scexportFile?:
            return isReconnect
                ? String(localized: "Import Again", comment: "Account wizard: re-imports the file of an expired shared account.")
                : String(localized: "Continue")
        case .accessToken?:
            return isReconnect ? AccountWizardMethod.accessToken.reconnectTitle : String(localized: "Continue")
        default:
            return String(localized: "Continue")
        }
    }

    var canContinue: Bool {
        guard !uiState.isWorking, !uiState.isFinished else { return false }
        switch uiState.step {
        case .type:
            return false
        case .method:
            return uiState.method != nil
        case .credentials:
            return canContinueFromCredentials
        case .code:
            return appleSignIn?.uiState.canSubmitCode ?? false
        case .items:
            return canContinueFromItems
        case .review:
            return canConnect
        }
    }

    private var canContinueFromCredentials: Bool {
        switch uiState.method {
        case .teamApiKey?, .individualApiKey?, .serviceAccount?:
            guard let connection else { return false }
            return !connection.uiState.isBusy && connection.uiState.hasKeyFileCredentials
        case .googleSignIn?:
            if uiState.entry.isReconnect { return true }
            guard let connection else { return false }
            return !connection.uiState.isBusy
        case .appleIdSignIn?:
            return appleSignIn?.uiState.canSignIn ?? false
        case .scexportFile?:
            return uiState.importFile.canDecrypt
        case .accessToken?:
            guard let codeHost else { return false }
            return codeHost.uiState.canValidate && !codeHost.uiState.isBusy
        case nil:
            return false
        }
    }

    private var canContinueFromItems: Bool {
        switch uiState.method {
        case .appleIdSignIn?:
            return appleSignIn?.uiState.canSave ?? false
        case .googleSignIn?:
            guard let google = connection?.uiState.google else { return false }
            return google.step == .picking && !google.selectedIds.isEmpty
        case .accessToken?:
            return codeHost?.uiState.hasSelection ?? false
        default:
            return false
        }
    }

    private var canConnect: Bool {
        switch uiState.method {
        case .teamApiKey?, .individualApiKey?, .serviceAccount?, .googleSignIn?:
            guard let connection else { return false }
            return connection.uiState.canSave && !connection.uiState.isBusy
        case .appleIdSignIn?:
            guard let apple = appleSignIn?.uiState else { return false }
            return apple.canSave
        case .scexportFile?:
            return uiState.importFile.isDecrypted
                && !uiState.importFile.accountName.trimmingCharacters(in: .whitespaces).isEmpty
        case .accessToken?:
            guard let codeHost else { return false }
            return codeHost.uiState.canSave && !codeHost.uiState.isBusy
        case nil:
            return false
        }
    }

    var canGoBack: Bool {
        guard !uiState.isWorking, !uiState.isFinished, uiState.stepIndex > 0 else { return false }
        if uiState.step == .code, appleSignIn?.uiState.isWorking == true { return false }
        return true
    }

    // MARK: - Type and Method

    func chooseKind(_ kind: AccountWizardKind) {
        guard uiState.step == .type, let config = uiState.config.kindConfig(for: kind) else { return }
        analytics.track(.buttonTap(Self.kindButton(for: kind), on: .accountWizardType))
        if uiState.kind?.kind != kind {
            // Another store: nothing typed for the previous one carries over.
            resetEngines()
            uiState.importFile = AccountWizardImportState()
            uiState.method = config.defaultMethod
        }
        uiState.kind = config
        uiState.errorMessage = nil
        advance()
    }

    func chooseMethod(_ method: AccountWizardMethod) {
        guard uiState.step == .method, uiState.kind?.methods.contains(method) == true else { return }
        if let button = AnalyticsButton.wizardMethodButton(for: method) {
            analytics.track(.buttonTap(button, on: .accountWizardMethod))
        }
        uiState.method = method
        uiState.errorMessage = nil
        advance()
    }

    // MARK: - Moving

    func primaryAction() async {
        guard canContinue else { return }
        analytics.track(.buttonTap(.continue, on: uiState.step.analyticsScreen))
        uiState.errorMessage = nil
        switch uiState.step {
        case .type:
            return
        case .method, .items:
            advance()
        case .credentials:
            await continueFromCredentials()
        case .code:
            await appleSignIn?.submitCode()
        case .review:
            await connect()
        }
    }

    func goBack() {
        guard canGoBack else { return }
        analytics.track(.buttonTap(.back, on: uiState.step.analyticsScreen))
        uiState.errorMessage = nil
        let steps = uiState.steps
        let index = uiState.stepIndex
        let current = uiState.step
        let previous = steps[index - 1]

        if uiState.method == .appleIdSignIn {
            switch current {
            case .code:
                // The code belongs to this attempt: start the sign-in over.
                appleSignIn?.startOver()
            case .items:
                // Signed in already: going back means signing in again.
                replaceAppleSignIn()
                uiState.step = .credentials
                return
            default:
                break
            }
        }
        uiState.step = previous
        if previous == .credentials { prepareCredentials() }
    }

    /// The next step of the template (the engine), if any.
    private func advance() {
        let steps = uiState.steps
        guard let index = steps.firstIndex(of: uiState.step), index + 1 < steps.count else { return }
        uiState.step = steps[index + 1]
        if uiState.step == .credentials { prepareCredentials() }
    }

    private func move(to step: AccountWizardStep) {
        guard uiState.steps.contains(step) else { return }
        uiState.step = step
    }

    // MARK: - Credentials

    /// Creates the engine of the chosen method, the first time.
    private func prepareCredentials() {
        guard let method = uiState.method else { return }
        switch method {
        case .teamApiKey, .individualApiKey, .serviceAccount, .googleSignIn:
            guard !uiState.entry.isReconnect, let provider = uiState.kind?.kind.provider else {
                connection = nil
                return
            }
            // Team and individual keys share one form: going back to switch
            // the key kind keeps the Key ID and `.p8` already entered.
            let slot: AccountWizardMethod = method.appleKeyType != nil ? .teamApiKey : method
            let engine: AddAccountViewModel
            if let existing = connections[slot] {
                engine = existing
            } else {
                engine = makeConnection(provider, method == .googleSignIn ? .googleSignIn : .keyFile)
                engine.onAttempt = { [weak self] failure in self?.session.record(failure) }
                connections[slot] = engine
            }
            if let keyType = method.appleKeyType, engine.uiState.appleKeyType != keyType {
                engine.uiState.appleKeyType = keyType
                engine.uiState.keyIssue = nil
            }
            connection = engine
            observe(connection)
        case .appleIdSignIn:
            if appleSignIn == nil { replaceAppleSignIn() }
        case .accessToken:
            guard codeHost == nil, let host = (uiState.reconnectAccount?.providerType ?? uiState.kind?.kind.provider)?.codeHost else { return }
            let engine = makeCodeHost(host, uiState.reconnectAccount)
            engine.onAttempt = { [weak self] failure in self?.session.record(failure) }
            codeHost = engine
            codeHostCancellables.removeAll()
            engine.objectWillChange
                .sink { [weak self] in self?.objectWillChange.send() }
                .store(in: &codeHostCancellables)
        case .scexportFile:
            break
        }
    }

    private func replaceAppleSignIn() {
        appleSignIn?.discard()
        let mode: AppleIdSignInMode
        if let account = uiState.reconnectAccount {
            if let appleId = AppleSessionReferences.reference(of: account, keychain: keychain)?.appleId, !appleId.isEmpty {
                mode = .signInAgain(appleId: appleId)
            } else {
                // Its session reference is gone: the Apple ID is typed
                // (prefilled when unambiguous) and the reference restored.
                Log.print.notice("[AccountWizard] The reconnected account has no Apple ID session reference: asking for the Apple ID")
                mode = .reconnectAccount(accountId: account.id, accountName: account.name)
            }
        } else {
            mode = .addAccounts
        }
        let signIn = makeAppleSignIn(mode)
        signIn.onAttempt = { [weak self] failure in self?.session.record(failure) }
        appleSignIn = signIn
        appleCancellables.removeAll()
        signIn.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &appleCancellables)
        signIn.$uiState
            .map(\.step)
            .removeDuplicates()
            .sink { [weak self] step in self?.appleStepChanged(step) }
            .store(in: &appleCancellables)
    }

    private func observe(_ engine: AddAccountViewModel?) {
        connectionCancellables.removeAll()
        guard let engine else { return }
        engine.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &connectionCancellables)
        engine.$uiState
            .map(\.google.step)
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] step in self?.googleStepChanged(step) }
            .store(in: &connectionCancellables)
    }

    /// The Apple ID sign-in moved on its own (a typed code is submitted as
    /// soon as it is complete, a saved password signs in on appear).
    private func appleStepChanged(_ step: AppleIdSignInUiState.Step) {
        guard uiState.method == .appleIdSignIn, !uiState.isFinished else { return }
        switch step {
        case .credentials, .needsAcknowledgement:
            if uiState.step == .code { uiState.step = .credentials }
        case .code:
            if uiState.step == .credentials { move(to: .code) }
        case .teams:
            if uiState.step == .credentials || uiState.step == .code { move(to: .items) }
        case .finished:
            finish()
        }
    }

    /// Google listed what the login can add: on to the Items step.
    private func googleStepChanged(_ step: GoogleSignInState.Step) {
        guard uiState.method == .googleSignIn, uiState.step == .credentials, step == .picking else { return }
        move(to: .items)
    }

    func credentialsStepDidAppear() {
        guard uiState.step == .credentials, uiState.isConnectionGuideEnabled, !uiState.entry.isReconnect,
              let provider = uiState.provider, provider.category != .code, uiState.kind?.kind != .importFile,
              !connectionGuide.hasShownGuide else { return }
        connectionGuide.markGuideShown()
        uiState.guide = .firstConnection
    }

    func showConnectionGuide() {
        guard uiState.isConnectionGuideEnabled, uiState.guide == nil,
              let provider = uiState.provider, provider.category != .code else { return }
        analytics.track(.buttonTap(.howItWorks, on: uiState.step.analyticsScreen))
        uiState.guide = .reopened
    }

    func dismissConnectionGuide() {
        uiState.guide = nil
    }

    /// The methods the guide describes (`AccountWizardUiState.guideMethods`).
    var guideMethods: [AccountConnectionMethod] {
        uiState.guideMethods
    }

    private func continueFromCredentials() async {
        switch uiState.method {
        case .teamApiKey?, .individualApiKey?, .serviceAccount?:
            // The App Store Connect key's format is checked before leaving
            // the step: a wrong field is named under it, no network call.
            guard connection?.checkKeyFileFormat() ?? true else { return }
            advance()
        case .googleSignIn?:
            if let account = uiState.reconnectAccount {
                await reconnectGoogle(account)
            } else if connection?.uiState.google.step == .picking {
                advance()
            } else {
                await connection?.signInWithGoogle()
            }
        case .appleIdSignIn?:
            await appleSignIn?.signIn()
        case .scexportFile?:
            await decryptImportFile()
        case .accessToken?:
            guard let codeHost else { return }
            if uiState.reconnectAccount != nil {
                if await codeHost.reconnect() { finish() }
            } else if await codeHost.validate() {
                advance()
            }
        case nil:
            return
        }
    }

    // MARK: - Import

    func selectImportFile(_ url: URL) {
        guard uiState.method == .scexportFile else { return }
        analytics.track(.buttonTap(.importFile, on: .accountWizardCredentials))
        guard Self.isSupportedImportFile(url) else {
            // Often an App Store Connect `.p8` key or a service account JSON:
            // the import only takes a StackConnect export file.
            Log.print.notice("[AccountWizard] Unsupported import file picked")
            analytics.track(.action(.pickImportFile, on: .accountWizardCredentials, result: .failure,
                                    parameters: AnalyticsErrorCategory.invalidFile.parameters))
            uiState.importFile.fileURL = nil
            uiState.importFile.fileName = nil
            uiState.importFile.fileAccountName = nil
            uiState.errorMessage = String(localized: "This isn't a StackConnect export file (.scexport). To add an account with an App Store Connect API key (.p8) or a service account JSON, close this and choose the store instead.",
                                          comment: "Account wizard import: the picked file is not a .scexport file.")
            return
        }
        analytics.track(.action(.pickImportFile, on: .accountWizardCredentials, result: .success))
        uiState.importFile.fileURL = url
        uiState.importFile.fileName = url.lastPathComponent
        uiState.importFile.fileAccountName = nil
        uiState.errorMessage = nil
    }

    /// A `.scexport` picked before the wizard opened (the backup import
    /// found one): set once, without a `pick_import_file` (no picker here).
    func preselectImportFile(_ url: URL) {
        guard uiState.method == .scexportFile, uiState.importFile.fileURL == nil,
              Self.isSupportedImportFile(url) else { return }
        uiState.importFile.fileURL = url
        uiState.importFile.fileName = url.lastPathComponent
        uiState.importFile.fileAccountName = nil
    }

    func importFilePickerCancelled() {
        guard uiState.method == .scexportFile else { return }
        analytics.track(.action(.pickImportFile, on: .accountWizardCredentials, result: .cancelled))
    }

    func importFilePickerFailed() {
        guard uiState.method == .scexportFile else { return }
        analytics.track(.action(.pickImportFile, on: .accountWizardCredentials, result: .failure,
                                parameters: AnalyticsErrorCategory.unknown.parameters))
    }

    /// A `.scexport` file, or a file without an extension (a renamed copy).
    /// Anything else (`.p8`, `.json`, …) is not an export.
    static func isSupportedImportFile(_ url: URL) -> Bool {
        let fileExtension = url.pathExtension.lowercased()
        return fileExtension.isEmpty || fileExtension == "scexport"
    }

    private func decryptImportFile() async {
        guard let url = uiState.importFile.fileURL else { return }
        analytics.track(.buttonTap(.decrypt, on: .accountWizardCredentials))
        do {
            let name = try previewImport(url, uiState.importFile.password)
            uiState.importFile.fileAccountName = name
            if uiState.importFile.accountName.trimmingCharacters(in: .whitespaces).isEmpty {
                uiState.importFile.accountName = name
            }
        } catch {
            uiState.errorMessage = error.userFacingMessage
            Log.print.notice("[AccountWizard] The import file couldn't be decrypted")
            let reason = AccountImporter.reason(forDecryptionError: error)
            session.record(AnalyticsFailure(error: error, category: AnalyticsErrorCategory(importReason: reason)))
            return
        }
        if let account = uiState.reconnectAccount {
            // Re-import in place: same id, same name, offline data kept.
            await performImport(customName: account.name, replacing: account)
        } else {
            advance()
        }
    }

    private func performImport(customName: String, replacing account: AccountModel?) async {
        guard let url = uiState.importFile.fileURL else { return }
        analytics.track(.buttonTap(.confirmImport, on: uiState.step.analyticsScreen))
        uiState.isWorking = true
        defer { uiState.isWorking = false }
        let options = AccountImporter.Options(
            expectedProvider: account?.providerType,
            replacingAccountId: account?.id
        )
        let outcome = await importer.importAccount(
            from: url,
            password: uiState.importFile.password,
            customName: customName,
            options: options
        )
        let action: AnalyticsAction = account == nil ? .importAccount : .reimportAccount
        switch outcome {
        case .success(let imported):
            session.record(nil)
            analytics.track(.action(action, on: uiState.step.analyticsScreen, result: .success))
            Log.print.info("[AccountWizard] \(account == nil ? "Imported" : "Re-imported", privacy: .public) a \(imported.providerType.rawValue, privacy: .public) account")
            uiState.importFile.password = ""
            uiState.result = AccountWizardResult(provider: imported.providerType, names: [imported.name], isReconnect: account != nil)
        case .failure(let error):
            let failure = AnalyticsFailure(category: AnalyticsErrorCategory(importReason: error.reason))
            analytics.track(.action(action, on: uiState.step.analyticsScreen, result: .failure,
                                    parameters: failure.parameters))
            session.record(failure)
            uiState.errorMessage = error.message
        }
    }

    /// Reads the account name of a `.scexport` file (the file is decrypted
    /// again when imported, as the import sheets always did).
    static func previewImportFile(url: URL, password: String) throws -> String {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            throw AccountWizardError(message: String(localized: "Failed to read file."))
        }
        let json = try AccountCrypto.decrypt(data: data, password: password)
        guard let jsonData = json.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw AccountWizardError(message: String(localized: "Invalid JSON format."))
        }
        return (dict["name"] as? String) ?? ""
    }

    // MARK: - Reconnect

    private func reconnectGoogle(_ account: AccountModel) async {
        guard let loginId = GoogleLoginReferences.loginId(of: account, keychain: keychain) else {
            // Restored from a backup (personal logins never travel): no login
            // to sign in again with, so link a fresh one to this account.
            await linkNewGoogleLogin(to: account)
            return
        }
        let recovery = GoogleAccessRecovery(
            loginId: loginId,
            providerType: account.providerType,
            auth: googleAuth,
            analytics: analytics,
            screen: .accountWizardCredentials
        )
        let prompt = GoogleAccessPrompt(
            reason: .signInRequired,
            email: GoogleLoginReferences.email(of: account, keychain: keychain)
        )
        uiState.isWorking = true
        let resolved = await recovery.resolve(prompt) { [weak self] update in
            self?.uiState.errorMessage = update.feedback
        }
        uiState.isWorking = false
        guard resolved else { return }
        finish()
    }

    /// Signs in with Google for an account that has no login on this device,
    /// checks the login reaches the account's Firebase project (or Play apps),
    /// then stores the same `credentials.<id>` item Add Account writes. The
    /// account itself (id, name, project, settings) is not touched. Nothing
    /// is stored on a cancel or a failure; a login signed in only for this
    /// attempt is signed out again.
    private func linkNewGoogleLogin(to account: AccountModel) async {
        let provider = account.providerType
        guard provider == .firebase || provider == .googlePlay else { return }
        let kind = [AnalyticsParameterKey.kind: AnalyticsValue.string(provider.rawValue)]
        analytics.track(.buttonTap(.signInAgain, on: .accountWizardCredentials))
        analytics.track(.action(.googleSignInStarted, on: .accountWizardCredentials, parameters: kind))
        uiState.errorMessage = nil
        uiState.isWorking = true
        defer { uiState.isWorking = false }

        let result: GoogleSignInResult
        do {
            result = try await googleAuth.signIn(scopes: GoogleOAuthScope.signIn)
        } catch {
            if case GoogleAuthError.cancelled = error {
                Log.print.info("[AccountWizard] Google sign-in for a restored account cancelled")
                analytics.track(.action(.googleSignIn, on: .accountWizardCredentials, result: .cancelled, parameters: kind))
                return
            }
            Log.print.error("[AccountWizard] Google sign-in for a restored account failed: \(error.localizedDescription, privacy: .public)")
            analytics.track(.action(.googleSignIn, on: .accountWizardCredentials, result: .failure,
                                    parameters: kind.merging(AnalyticsErrorCategory.parameters(for: error)) { _, new in new }))
            uiState.errorMessage = error.userFacingMessage
            return
        }

        let loginId = result.login.loginId
        if let problem = await reachabilityProblem(of: account, loginId: loginId, missingScopes: result.missingScopes) {
            analytics.track(.action(.googleSignIn, on: .accountWizardCredentials, result: .failure,
                                    parameters: kind.merging(problem.category.parameters) { _, new in new }))
            await signOutIfUnused(result)
            uiState.errorMessage = problem.message
            return
        }

        switch provider {
        case .googlePlay:
            keychain.setObject(GooglePlayCredentials(googleLoginId: loginId), forKey: "credentials.\(account.id)")
        default:
            keychain.setObject(FirebaseCredentials(googleLoginId: loginId), forKey: "credentials.\(account.id)")
        }
        Log.print.info("[AccountWizard] Linked a Google login to a restored \(provider.rawValue, privacy: .public) account")
        analytics.track(.action(.googleSignIn, on: .accountWizardCredentials, result: .success, parameters: kind.merging([
            AnalyticsParameterKey.missingScopeCount: .int(result.missingScopes.count)
        ]) { _, new in new }))
        AccountsChange.post()
        finish()
    }

    /// Why the new login can't serve `account`, or `nil` when it can: a
    /// required scope left unticked, or a project / apps the Google account
    /// can't see (another Google account was picked).
    private func reachabilityProblem(of account: AccountModel, loginId: String, missingScopes: [String]) async -> (message: String, category: AnalyticsErrorCategory)? {
        let provider = account.providerType
        guard GoogleScopeFeature.requiredScopes(for: provider).allSatisfy({ !missingScopes.contains($0) }) else {
            let message = String(localized: "Google didn't grant the access StackConnect needs. Tap Sign In Again and keep every checkbox ticked.",
                                 comment: "Account wizard: linking a Google sign-in to an account restored from a backup, a required permission was left unticked on Google's page.")
            return (message, .scopeDenied)
        }
        let resources: [GoogleAccessibleResource]
        do {
            resources = provider == .googlePlay
                ? try await googleResources.playApps(loginId: loginId)
                : try await googleResources.firebaseProjects(loginId: loginId)
        } catch {
            Log.print.error("[AccountWizard] Listing what the new Google login can access failed: \(error.localizedDescription, privacy: .public)")
            return (error.userFacingMessage, AnalyticsErrorCategory(connectionError: error))
        }
        let ids = Set(resources.map(\.id))
        let wanted = account.appsBundles ?? []
        let reachable = wanted.isEmpty ? !ids.isEmpty : wanted.contains(where: ids.contains)
        guard !reachable else { return nil }
        Log.print.notice("[AccountWizard] The new Google login can't reach the restored account's \(provider.rawValue, privacy: .public) resources")
        let message = provider == .googlePlay
            ? String(localized: "This Google account can't see this account's Google Play apps. Sign in with the Google account that has access to them.",
                     comment: "Account wizard: linking a Google sign-in to a Google Play account restored from a backup, but the Google account picked has no access to its apps.")
            : String(localized: "This Google account can't open this account's Firebase project. Sign in with the Google account that has access to it.",
                     comment: "Account wizard: linking a Google sign-in to a Firebase account restored from a backup, but the Google account picked has no access to its project.")
        return (message, .forbidden)
    }

    /// Signs out a login that was new on this device and is used by no account.
    private func signOutIfUnused(_ result: GoogleSignInResult) async {
        guard result.isNewLogin else { return }
        let all = (try? await storage.fetchAll(AccountModel.self)) ?? []
        guard GoogleLoginReferences.accounts(using: result.login.loginId, in: all, keychain: keychain).isEmpty else { return }
        await googleAuth.signOut(loginId: result.login.loginId)
    }

    // MARK: - Review

    private func connect() async {
        switch uiState.method {
        case .teamApiKey?, .individualApiKey?, .serviceAccount?, .googleSignIn?:
            guard let connection else { return }
            let names = pendingConnectionNames(connection.uiState)
            await connection.save()
            if connection.uiState.isSaved {
                uiState.result = AccountWizardResult(provider: connection.uiState.providerType, names: names, isReconnect: false)
            }
        case .appleIdSignIn?:
            await appleSignIn?.save()
        case .scexportFile?:
            await performImport(customName: uiState.importFile.accountName, replacing: nil)
        case .accessToken?:
            guard let codeHost else { return }
            let name = codeHost.uiState.accountName.trimmingCharacters(in: .whitespaces)
            await codeHost.save()
            if codeHost.uiState.isSaved {
                uiState.result = AccountWizardResult(provider: codeHost.uiState.host.providerType, names: [name], isReconnect: false)
            }
        case nil:
            return
        }
    }

    /// The names of the accounts a save adds: one per Firebase project
    /// picked after a Google sign-in, the typed name otherwise.
    private func pendingConnectionNames(_ state: AddAccountUiState) -> [String] {
        if state.isGoogleSignInMode, state.providerType == .firebase {
            return state.google.selectableItems
                .filter { state.google.selectedIds.contains($0.id) }
                .map(\.resource.title)
        }
        return [state.accountName.trimmingCharacters(in: .whitespaces)]
    }

    /// The Apple ID sign-in finished (accounts added) or a reconnect worked.
    private func finish() {
        guard !uiState.isFinished else { return }
        if let account = uiState.reconnectAccount {
            Log.print.info("[AccountWizard] Reconnected a \(account.providerType.rawValue, privacy: .public) account")
            uiState.result = AccountWizardResult(provider: account.providerType, names: [account.name], isReconnect: true)
            requestSync()
            return
        }
        let teams = appleSignIn?.uiState.selectableTeams
            .filter { appleSignIn?.uiState.selectedTeamIds.contains($0.id) == true }
            .map(\.team.name) ?? []
        uiState.result = AccountWizardResult(provider: .apple, names: teams, isReconnect: false)
    }

    // MARK: - Done and closing

    func addAnotherAccount() {
        guard uiState.offersAddAnother else { return }
        analytics.track(.buttonTap(.addAnotherAccount, on: .accountWizardDone))
        resetEngines()
        let config = AccountWizardConfig(entry: .chooseKind, kinds: uiState.config.kinds)
        var state = AccountWizardUiState(config: config)
        state.origin = uiState.origin
        state.isConnectionGuideEnabled = uiState.isConnectionGuideEnabled
        state.isNetworkAuditEnabled = uiState.isNetworkAuditEnabled
        uiState = state
    }

    func cancel() {
        analytics.track(.buttonTap(.cancel, on: uiState.step.analyticsScreen,
                                   parameters: session.cancelParameters(hasInput: hasInput)))
    }

    // MARK: - Email and password from the API key form

    /// App Store Connect with email and password offered (flag
    /// `appleIdSignIn` ON), on an API key's Credentials step of a new account.
    var canSwitchToEmailAndPassword: Bool {
        guard isNewApiKeyCredentialsStep, uiState.kind?.offersEmailAndPassword == true,
              !uiState.isWorking else { return false }
        return true
    }

    /// The App Store Connect API key Credentials step of a new account: the
    /// step whose Cancel may offer email and password, so Cancel stays there
    /// next to Back. The one source for both.
    private var isNewApiKeyCredentialsStep: Bool {
        uiState.step == .credentials && uiState.method?.appleKeyType != nil
            && !uiState.entry.isReconnect && !uiState.isFinished
    }

    var showsCancelBesideBack: Bool {
        canGoBack && isNewApiKeyCredentialsStep
    }

    func switchToEmailAndPassword() {
        guard canSwitchToEmailAndPassword else { return }
        analytics.track(.buttonTap(.switchToEmailPassword, on: .accountWizardCredentials))
        moveToEmailAndPassword()
    }

    func requestCancel() -> Bool {
        if canSwitchToEmailAndPassword, !hasOfferedCancelRescue {
            hasOfferedCancelRescue = true
            uiState.isShowingCancelRescue = true
            analytics.track(.action(.rescueShown, on: .accountWizardCredentials))
            Log.print.info("[AccountWizard] Offered email and password on cancel")
            return false
        }
        cancel()
        return true
    }

    func acceptCancelRescue() {
        uiState.isShowingCancelRescue = false
        guard canSwitchToEmailAndPassword else { return }
        analytics.track(.buttonTap(.rescueAccepted, on: .accountWizardCredentials))
        moveToEmailAndPassword()
    }

    func declineCancelRescue() {
        uiState.isShowingCancelRescue = false
        cancel()
    }

    func dismissCancelRescue() {
        // The alert's binding setter can also run after a button's action,
        // which already closed the prompt (and tracked its answer): report
        // only a prompt still on screen.
        guard uiState.isShowingCancelRescue else { return }
        uiState.isShowingCancelRescue = false
        analytics.track(.action(.rescueDismissed, on: .accountWizardCredentials))
    }

    /// Email and password's Credentials step, in place of the API key's. The
    /// key typed so far stays in its engine (Back to Method, then a key
    /// kind, finds it again).
    private func moveToEmailAndPassword() {
        Log.print.info("[AccountWizard] Switched from an API key to email and password")
        uiState.errorMessage = nil
        uiState.method = .appleIdSignIn
        uiState.step = .credentials
        connection = nil
        connectionCancellables.removeAll()
        prepareCredentials()
    }

    /// Anything was entered in this wizard session: in any connection
    /// engine (Back keeps them, so a store left behind still counts), the
    /// Apple ID sign-in or the import.
    var hasInput: Bool {
        connections.values.contains { $0.uiState.hasCredentialInput }
            || appleSignIn?.uiState.hasCredentialInput == true
            || codeHost?.uiState.hasCredentialInput == true
            || uiState.importFile.hasInput
    }

    func discard() async {
        reportFinished()
        for engine in connections.values {
            await engine.discardUnsavedGoogleLogin()
        }
        appleSignIn?.discard()
        if !uiState.isFinished {
            Log.print.info("[AccountWizard] Closed before the end")
        }
    }

    private func resetEngines() {
        connectionCancellables.removeAll()
        appleCancellables.removeAll()
        codeHostCancellables.removeAll()
        codeHost = nil
        let engines = Array(connections.values)
        connections = [:]
        connection = nil
        appleSignIn?.discard()
        appleSignIn = nil
        // A Google login signed in for a store left behind is signed out.
        Task {
            for engine in engines { await engine.discardUnsavedGoogleLogin() }
        }
    }

    // MARK: - Analytics

    /// `account_wizard_finished`, once per wizard: the one event that says
    /// whether a person who opened Add Account ended up with an account, and
    /// if not, how far they got and why their last attempt failed. Not sent
    /// for a reconnect (no account is created).
    private func reportFinished() {
        guard !session.isReported, !openingEntry.isReconnect else { return }
        session.isReported = true
        analytics.track(session.event)
    }

    private static func kindButton(for kind: AccountWizardKind) -> AnalyticsButton {
        switch kind {
        case .provider(let provider): return .providerButton(for: provider)
        case .importFile:             return .importAccount
        }
    }
}

// MARK: - Error

/// A wizard failure with its user-facing message.
struct AccountWizardError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Analytics screens

extension AccountWizardStep {
    var analyticsScreen: AnalyticsScreen {
        switch self {
        case .type:        return .accountWizardType
        case .method:      return .accountWizardMethod
        case .credentials: return .accountWizardCredentials
        case .code:        return .accountWizardCode
        case .items:       return .accountWizardItems
        case .review:      return .accountWizardReview
        }
    }
}
