import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

/// The widget editing (`WidgetCustomizing`) works on the Home's own list,
/// saved in preferences: add, remove, reorder; one Firebase Analytics widget
/// per kind and project.
@MainActor
protocol HomeViewModelProtocol: WidgetCustomizing {
    var uiState: HomeUiState { get set }
    func loadDashboard() async
    func triggerSync()
    func refresh() async
    func dismissPendingAgreements(accountId: String)
    /// Looks up the account's Account Holder and publishes `uiState.agreementShare`
    /// with a prefilled request to accept the pending agreements. Always produces a
    /// payload — falling back to a generic message when the Account Holder can't be
    /// determined — so the share sheet opens either way.
    func prepareAgreementShare(accountId: String) async
    /// The user tapped the "support the project" card: tracks it and retires the
    /// card for good. Navigation to the tip jar is the View's job.
    func openTipCard()
    /// The user closed the "support the project" card: tracks it and retires the
    /// card for good.
    func dismissTipCard()
    /// The no-accounts call to action's button: tracks it and returns the
    /// account wizard entry to open (`FirstAccountPrompt.entry`). Presenting
    /// the wizard is the View's job (via `HomeCoordinator`).
    @discardableResult
    func addFirstAccount() -> AccountWizardEntry
    /// The "sign in again" banner's button: with one expired sign-in, starts
    /// it right away (`signInAgain(_:)`); with several, opens the list.
    func startSignInAgain() async
    /// Signs in again to one expired sign-in (`ExpiredSignIn.id`): the Apple
    /// ID sign-in screens for an Apple ID session, Google's page for a Google
    /// login.
    func signInAgain(_ signInId: String) async
    /// Re-reads the expired sign-ins from the status stores.
    func reloadExpiredSignIns() async
    /// The Apple ID sign-in of `uiState.appleSignInAgainId` finished.
    func appleSignInAgainFinished()
    /// Closes the sign-in-again sheet (list or Apple ID sign-in).
    func closeSignInAgainSheet()
    /// The banner's close button: hides it until the next launch, or until
    /// another account's sign-in expires.
    func dismissSignInAgainBanner()
}

// MARK: - UiState

struct HomeUiState {
    /// The Accounts card (Summary style), which opens the unified accounts
    /// list (Home shows it only with flag `projects` OFF), and the source of
    /// the no-accounts empty state.
    var accountsSummary: AccountsSummary = .empty
    /// The accounts were read from storage at least once (keeps the
    /// no-accounts empty state from flashing before the first load).
    var hasLoadedAccounts = false
    /// Flag `projects`: the Projects card, which replaces the Accounts card
    /// (moved to the projects list). Follows
    /// the flag live (Remote Config).
    var isProjectsEnabled = false
    /// The Projects tab flag (`FeatureFlags.showsProjectsTab`). Follows the
    /// flags live (Remote Config).
    var isProjectsTabEnabled = false
    /// The compact tab bar is the root layout (iPhone, a narrow window);
    /// `false` in the split view (iPad, Mac), which has a Projects sidebar
    /// item instead of a tab and stays as it is. Set by `AppRootView` on
    /// every size-class change.
    var usesTabBarLayout = true
    /// How many projects are stored (the Projects card's count).
    var projectCount = 0
    var widgets: [any HomeWidget] = []
    /// The Firebase projects a Firebase Analytics widget can pin (Customize
    /// Widgets), sorted by name.
    var firebaseWidgetProjects: [HomeWidgetFirebaseTarget] = []
    /// At least one Firebase account is stored (Customize Widgets explains
    /// why the Firebase widgets can't be added yet).
    var hasFirebaseAccounts = false
    var isLoading = false
    var syncState = SyncState()
    var expiredAccount: AccountModel?
    var showExpiredAlert = false
    var expiringSoonAccount: AccountModel?
    var showExpiringSoonAlert = false
    var pendingAgreementsAccounts: [AccountModel] = []
    /// Accounts whose Account Holder lookup is in flight (drives the share button's
    /// loading/disabled state, per account).
    var preparingAgreementShareAccountIds: Set<String> = []
    /// Non-nil while the "ask the Account Holder" share sheet should be shown.
    /// Cleared by the View when the share sheet is dismissed.
    var agreementShare: AgreementSharePayload?
    /// The one-time "support the project" card (rules in `TipJarPromptService`).
    var showTipCard = false

    // MARK: Sign in again

    /// Every personal sign-in (Apple ID session, Google login) that expired,
    /// with its accounts. Kept even while the banner is dismissed.
    var expiredSignIns: [ExpiredSignIn] = []
    /// The "sign in again" banner is visible.
    var showSignInAgainBanner = false
    /// The sheet shown over the Home, if any.
    var signInAgainSheet: HomeSignInAgainSheet?
    /// In the `.choose` sheet: the Apple ID whose sign-in is pushed.
    var appleSignInAgainId: String?
    /// Sign-ins whose Google page is open (`ExpiredSignIn.id`).
    var workingSignInIds: Set<String> = []
    /// Why the last attempt of a sign-in didn't work, per `ExpiredSignIn.id`.
    var signInAgainFeedback: [String: String] = [:]
    /// Apple ID sign-ins (`ExpiredSignIn.id`) whose automatic sign-in waits
    /// for the code Apple sent, with where it went: the banner asks for the
    /// code instead of a new sign-in.
    var awaitingCodeSignIns: [String: AppleSessionCodeDestination] = [:]
    /// The Apple IDs (normalized) an automatic sign-in is renewing right now,
    /// in the order they started: the "Reconnecting Apple ID …" tip, shown for as long as
    /// the attempt runs (apart from the sync line).
    var reconnectingAppleIds: [String] = []
    /// "Apple account reconnected", once an automatic sign-in succeeded.
    var toastMessage: ToastMessage?

    /// No account yet: the Home shows the "Connect Your Accounts" empty
    /// state instead of the Accounts card.
    var showsAddAccountEmptyState: Bool { hasLoadedAccounts && accountsSummary.total == 0 }

    /// The "Connect Your Accounts" card is the Home's only content (no
    /// sync line, reconnecting tip, sign-in-again or agreements banner, tip
    /// card or configured widget): the Home centers it in the visible area
    /// (the List's overlay) instead of a row right under the large title.
    var showsCenteredFirstAccountPrompt: Bool {
        showsAddAccountEmptyState
            && !syncState.isSyncing
            && reconnectingAppleIds.isEmpty
            && !(showSignInAgainBanner && !expiredSignIns.isEmpty)
            && pendingAgreementsAccounts.isEmpty
            && !showTipCard
            && widgets.isEmpty
    }

    /// The tab bar has a Projects tab (flag `projectsTab`, compact layout
    /// only): the tab replaces the Home's Projects card, and the Accounts
    /// card comes back to the Home (the tab's list shows none).
    var hasProjectsTab: Bool { isProjectsTabEnabled && usesTabBarLayout }

    /// The Accounts card (Summary style) on the Home: while flag `projects`
    /// is OFF, or while the Projects tab exists. Otherwise (flag `projects`
    /// ON, no tab) it lives at the top of the projects list (Home's Projects
    /// card) instead. Never in place of the "Connect Your Accounts" empty
    /// state.
    var showsAccountsCard: Bool { (!isProjectsEnabled || hasProjectsTab) && !showsAddAccountEmptyState }

    /// The Projects card: flag `projects` ON and at least one account
    /// stored (a project only groups items of stored accounts). The Accounts
    /// card is reached through it. Never while the Projects tab exists: the
    /// tab replaces it.
    var showsProjects: Bool { isProjectsEnabled && !hasProjectsTab && hasLoadedAccounts && !showsAddAccountEmptyState }

    /// The "No widgets yet / Add Widgets" card: shown when no widget is
    /// configured, except while the no-accounts empty state is up (widgets
    /// show nothing without an account, and the card would compete with the
    /// Add Account call to action). Configured widgets are never hidden.
    var showsWidgetsEmptyState: Bool { widgets.isEmpty && !showsAddAccountEmptyState }

    /// The total number of accounts that need a new sign-in.
    var expiredAccountCount: Int { expiredSignIns.reduce(0) { $0 + $1.accounts.count } }
}

/// The sheet the "sign in again" banner opens.
enum HomeSignInAgainSheet: Identifiable, Equatable {
    /// The Apple ID sign-in screens for that Apple ID (one expired sign-in).
    case apple(appleId: String)
    /// The list of expired sign-ins to choose from.
    case choose

    var id: String {
        switch self {
        case .apple(let appleId): return "apple:\(appleId)"
        case .choose: return "choose"
        }
    }
}

/// One-shot request to present the share sheet asking an account's Account Holder
/// to accept its pending App Store Connect agreements.
struct AgreementSharePayload: Identifiable, Equatable {
    /// Unique per tap, so sharing the same account twice still re-presents.
    let id = UUID()
    let accountId: String
    let message: AgreementShareMessage
}

// MARK: - Implementation

@MainActor
final class HomeViewModel: HomeViewModelProtocol {

    /// Resolves the team-members source for an account, or `nil` when it has no
    /// usable credentials. Injected so tests never hit the network or the keychain.
    typealias TeamUsersFetcherFactory = (AccountModel) -> (any TeamUsersFetching)?

    @Published var uiState = HomeUiState()

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let preferences: KeyStorable
    private let syncService: SyncService
    private let teamUsersFetcherFactory: TeamUsersFetcherFactory
    private let analytics: AnalyticsTracking
    private let tipCard: TipJarCardPresenting
    private let featureFlags: FeatureFlags
    private let signInExpiry: ExpiredSignInResolving
    private let googleAuth: (any GoogleAuthServicing)?
    private let notificationCenter: NotificationCenter
    private let autoReauth: (any AppleSessionAutoReauthenticating)?
    private let statusResolver: AccountStatusResolving
    /// The Firebase Analytics widgets' snapshot (read and refreshed).
    private let firebaseWidgets: FirebaseAnalyticsWidgetRefreshing
    /// Holds the screen-start sync while the app is in the background (a
    /// silent push launch builds the scene there): it runs once the app
    /// becomes active, so the push's bounded run isn't replaced by it.
    private let foregroundGate: ForegroundWorkGating
    /// The projects, for the Projects card's count (flag `projects`).
    private let projectStore: StackProjectStoring
    private var cancellables = Set<AnyCancellable>()

    /// Preferences key of the dashboard layout (also seeded by the DEBUG fake data mode).
    static let widgetsStorageKey = "home.widget.configurations"

    /// Accounts already warned about upcoming expiration this session (avoids repeat alerts).
    private var warnedAccountIds: Set<String> = []

    /// Pending-agreements banners dismissed this session (re-appear next launch if still flagged).
    private var dismissedAgreementAccountIds: Set<String> = []

    /// Accounts whose expired sign-in was on screen when the user closed the
    /// "sign in again" banner. In memory only, on purpose: this ViewModel
    /// lives for the app run (owned by `AppRootViewFactory`), so the banner
    /// stays closed across tabs and layouts, and is back on the next launch.
    /// An account that expires after the close shows the banner again; one
    /// that recovers is forgotten, so expiring again later shows it too.
    private var dismissedSignInAccountIds: Set<String> = []

    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        preferences: KeyStorable = UserDefaultsStorable(),
        syncService: SyncService = .shared,
        teamUsersFetcherFactory: TeamUsersFetcherFactory? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        tipCard: TipJarCardPresenting = TipJarPromptService.shared,
        featureFlags: FeatureFlags = .shared,
        signInExpiry: ExpiredSignInResolving? = nil,
        googleAuth: (any GoogleAuthServicing)? = nil,
        notificationCenter: NotificationCenter = .default,
        autoReauth: (any AppleSessionAutoReauthenticating)? = nil,
        statusResolver: AccountStatusResolving? = nil,
        firebaseWidgets: FirebaseAnalyticsWidgetRefreshing? = nil,
        flagChanges: AnyPublisher<Void, Never>? = nil,
        foregroundGate: ForegroundWorkGating? = nil,
        projectStore: StackProjectStoring? = nil
    ) {
        self.foregroundGate = foregroundGate ?? ForegroundWorkGate(notificationCenter: notificationCenter)
        self.autoReauth = autoReauth
        self.storage = storage ?? SwiftDataStorable.shared
        self.featureFlags = featureFlags
        self.analytics = analytics
        self.tipCard = tipCard
        let signInExpiry = signInExpiry ?? ExpiredSignInResolver(keychain: keychain)
        self.signInExpiry = signInExpiry
        self.statusResolver = statusResolver ?? AccountStatusResolver(keychain: keychain, signInExpiry: signInExpiry, autoReauth: autoReauth)
        self.googleAuth = googleAuth
        self.notificationCenter = notificationCenter
        self.keychain = keychain
        self.preferences = preferences
        self.syncService = syncService
        self.firebaseWidgets = firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(
            storage: self.storage, keychain: keychain, googleAuth: googleAuth
        )
        // Default: the account's real App Store Connect connection, built from its
        // keychain credentials (same path as `UserAccessViewModel`).
        self.teamUsersFetcherFactory = teamUsersFetcherFactory ?? { [keychain] account in
            guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(account.id)") else {
                return nil
            }
            return AppleAccountConnection(credentials: credentials)
        }

        self.projectStore = projectStore ?? StackProjectStore.store(for: storage ?? SwiftDataStorable.shared, notificationCenter: notificationCenter)
        uiState.isProjectsEnabled = featureFlags.isEnabled(.projects)
        uiState.isProjectsTabEnabled = featureFlags.showsProjectsTab
        loadWidgetConfigurations()

        syncService.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newState in
                guard let self else { return }
                let previousTimestamp = self.uiState.syncState.lastSyncedAt
                self.uiState.syncState = newState
                if newState.lastSyncedAt != previousTimestamp {
                    Task { await self.loadDashboard() }
                }
            }
            .store(in: &cancellables)

        tipCard.isCardVisiblePublisher
            .removeDuplicates()
            .sink { [weak self] isVisible in
                guard let self else { return }
                // `tip_card_shown` once each time the card appears.
                if isVisible && !self.uiState.showTipCard {
                    self.analytics.track(.action(.tipCardShown, on: .home))
                }
                self.uiState.showTipCard = isVisible
            }
            .store(in: &cancellables)

        // An Apple ID session or a Google login expired or works again: the
        // banner, and the account status chips of the widget rows.
        notificationCenter.publisher(for: .signInStatusDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task {
                    await self?.reloadExpiredSignIns()
                    await self?.reloadWidgets()
                }
            }
            .store(in: &cancellables)

        // The Keychain may be readable again (device unlocked, app active): a
        // banner resolved while it couldn't be read is computed again. The
        // widgets refresh their own status chips on the same signal.
        AccountStatusService.keychainMayBeReadable(notificationCenter: notificationCenter)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                Task { await self?.reloadExpiredSignIns() }
            }
            .store(in: &cancellables)

        autoReauth?.events
            .sink { [weak self] event in self?.autoReauthEvent(event) }
            .store(in: &cancellables)

        // A project was created or deleted: the Projects card's count.
        notificationCenter.publisher(for: .stackProjectsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadProjectCount() }
            }
            .store(in: &cancellables)

        // The onboarding's profile replaced the widget layout.
        notificationCenter.publisher(for: .homeWidgetsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.loadWidgetConfigurations()
                Task {
                    await self.reloadWidgets()
                    await self.refreshFirebaseWidgets()
                }
            }
            .store(in: &cancellables)

        // The wizard or Settings added, imported or deleted accounts.
        notificationCenter.publisher(for: .accountsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.reloadAccountsSummary() }
            }
            .store(in: &cancellables)

        // Remote Config changed a flag: the Projects card and the widgets
        // that read a flag when loading (Running Pipelines' code hosts)
        // follow in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                // The Projects card appears or disappears in place.
                let projectsWasEnabled = self.uiState.isProjectsEnabled
                self.uiState.isProjectsEnabled = self.featureFlags.isEnabled(.projects)
                // The Projects tab replaces the Projects card in place.
                let projectsTab = self.featureFlags.showsProjectsTab
                if projectsTab != self.uiState.isProjectsTabEnabled {
                    self.uiState.isProjectsTabEnabled = projectsTab
                }
                Task {
                    if !projectsWasEnabled && self.uiState.isProjectsEnabled {
                        await self.reloadProjectCount()
                    }
                    await self.reloadWidgets()
                }
            }
            .store(in: &cancellables)
    }

    /// The root layout changed (size class): the compact tab bar or the
    /// split view. The Projects tab only exists in the tab bar, so the
    /// Projects / Accounts cards follow (`HomeUiState.hasProjectsTab`).
    func setUsesTabBarLayout(_ usesTabBar: Bool) {
        guard uiState.usesTabBarLayout != usesTabBar else { return }
        uiState.usesTabBarLayout = usesTabBar
    }

    /// The screen-start sync (Home, Today, the split dashboard). Deferred
    /// until the app is active when it is in the background.
    func triggerSync() {
        foregroundGate.runInForeground("Home foreground sync") { [weak self] in
            self?.syncService.syncAll(trigger: .foreground, screen: .home)
        }
    }

    /// Pull-to-refresh. Tracked as a `refresh` action with the sync outcome.
    func refresh() async {
        await syncService.syncAll(trigger: .manual, screen: .home).value
        await loadDashboard()
        analytics.track(.action(.refresh, on: .home, result: syncService.state.lastError == nil ? .success : .failure))
    }

    func loadDashboard() async {
        uiState.isLoading = true
        await reloadWidgets()
        await checkExpiredAccounts()
        await reloadProjectCount()
        uiState.isLoading = false

        // Network, throttled per project: after the local content is up.
        await refreshFirebaseWidgets()
    }

    // MARK: - Account Expiration

    private func checkExpiredAccounts() async {
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        if let expired = accounts.first(where: { $0.isExpired }) {
            uiState.expiredAccount = expired
            uiState.showExpiredAlert = true
        } else if let expiringSoon = accounts.first(where: { $0.isExpiringSoon && !warnedAccountIds.contains($0.id) }) {
            warnedAccountIds.insert(expiringSoon.id)
            uiState.expiringSoonAccount = expiringSoon
            uiState.showExpiringSoonAlert = true
        }

        updateAccountsSummary(with: accounts)

        // Reuse the same fetch — no extra round-trip — to surface pending-agreements banners.
        uiState.pendingAgreementsAccounts = accounts.filter {
            $0.providerType == .apple
                && $0.hasPendingAgreements
                && !dismissedAgreementAccountIds.contains($0.id)
        }
        applyExpiredSignIns(signInExpiry.expiredSignIns(in: accounts))
    }

    // MARK: - Accounts summary

    /// The Projects card's count; nothing read while flag `projects` is OFF.
    func reloadProjectCount() async {
        guard uiState.isProjectsEnabled else { return }
        do {
            uiState.projectCount = try await projectStore.projects().count
        } catch {
            Log.print.error("[Home] Failed to count projects: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func reloadAccountsSummary() async {
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        updateAccountsSummary(with: accounts)
        // A Firebase account added or deleted changes the projects to pin.
        let snapshot = await firebaseWidgets.syncProjects(pinned: pinnedFirebaseProjects)
        // Widgets saved without a project (the onboarding's preset) pin the
        // first project as soon as one is known, without waiting for the
        // next dashboard load.
        if hasUnpinnedFirebaseWidgets && !snapshot.projects.isEmpty {
            await refreshFirebaseWidgets()
        }
    }

    private func updateAccountsSummary(with accounts: [AccountModel]) {
        uiState.accountsSummary = AccountsSummary(
            accounts: accounts,
            statuses: statusResolver.statuses(for: accounts)
        )
        uiState.hasLoadedAccounts = true
    }

    // MARK: - Sign In Again

    /// Re-reads the expired sign-ins (a status store changed).
    func reloadExpiredSignIns() async {
        await reloadExpiredSignIns(revealing: nil)
    }

    /// - Parameter signInId: an expired sign-in whose banner shows again
    ///   even if it was closed.
    private func reloadExpiredSignIns(revealing signInId: String?) async {
        let accounts = (try? await storage.fetchAll(AccountModel.self)) ?? []
        let signIns = signInExpiry.expiredSignIns(in: accounts)
        if let signInId, let revealed = signIns.first(where: { $0.id == signInId }) {
            dismissedSignInAccountIds.subtract(revealed.accounts.map(\.id))
        }
        applyExpiredSignIns(signIns)
    }

    private func applyExpiredSignIns(_ allSignIns: [ExpiredSignIn]) {
        // An Apple ID signing in again on its own is no banner (its chips say
        // "Reconnecting…"); one waiting for its code asks for it.
        var signIns: [ExpiredSignIn] = []
        var awaitingCode: [String: AppleSessionCodeDestination] = [:]
        var reconnecting: [String] = []
        for signIn in allSignIns {
            guard case .appleId(let appleId) = signIn.provider, let state = autoReauth?.state(for: appleId) else {
                signIns.append(signIn)
                continue
            }
            switch state {
            case .reconnecting:
                reconnecting.append(AppleSessionKeychainStore.normalized(appleId))
                continue
            case .awaitingCode(let destination):
                awaitingCode[signIn.id] = destination
                signIns.append(signIn)
            }
        }
        uiState.awaitingCodeSignIns = awaitingCode
        uiState.expiredSignIns = signIns
        syncReconnectingAppleIds(adding: reconnecting)
        let ids = Set(signIns.map(\.id))
        uiState.workingSignInIds.formIntersection(ids)
        uiState.signInAgainFeedback = uiState.signInAgainFeedback.filter { ids.contains($0.key) }

        let expiredAccountIds = Set(signIns.flatMap { $0.accounts.map(\.id) })
        // A recovered account forgets the close: expiring again shows the banner.
        dismissedSignInAccountIds.formIntersection(expiredAccountIds)
        uiState.showSignInAgainBanner = !expiredAccountIds.subtracting(dismissedSignInAccountIds).isEmpty

        // Nothing left to choose from: close the list (never the Apple ID
        // sign-in in progress, which closes itself when it finishes).
        if signIns.isEmpty, uiState.signInAgainSheet == .choose, uiState.appleSignInAgainId == nil {
            uiState.signInAgainSheet = nil
        }
    }

    func startSignInAgain() async {
        let signIns = uiState.expiredSignIns
        if signIns.count == 1, let only = signIns.first {
            await signInAgain(only.id)
        } else if !signIns.isEmpty {
            analytics.track(.buttonTap(.chooseSignInAgain, on: .home))
            uiState.appleSignInAgainId = nil
            uiState.signInAgainSheet = .choose
        }
    }

    func signInAgain(_ signInId: String) async {
        guard let signIn = uiState.expiredSignIns.first(where: { $0.id == signInId }),
              !uiState.workingSignInIds.contains(signInId) else { return }
        switch signIn.provider {
        case .appleId(let appleId):
            // The sheet resumes the automatic sign-in's code step on its own.
            let button: AnalyticsButton = uiState.awaitingCodeSignIns[signInId] == nil ? .signInAgain : .enterCode
            analytics.track(.buttonTap(button, on: .home))
            if uiState.signInAgainSheet == .choose {
                uiState.appleSignInAgainId = appleId
            } else {
                uiState.signInAgainSheet = .apple(appleId: appleId)
            }
        case .google(let loginId):
            await signInToGoogleAgain(signIn, loginId: loginId)
        }
    }

    /// Google's page for the same Google user (`GoogleAccessRecovery`, which
    /// tracks the tap and the outcome). On success `GoogleAuthService` records
    /// the login as working again (`.signInStatusDidChange`); the list is
    /// re-read right away and the accounts sync again.
    private func signInToGoogleAgain(_ signIn: ExpiredSignIn, loginId: String) async {
        let recovery = GoogleAccessRecovery(
            loginId: loginId,
            providerType: signIn.accounts.first?.providerType ?? .googlePlay,
            auth: googleAuth,
            analytics: analytics,
            screen: .home
        )
        let prompt = GoogleAccessPrompt(reason: .signInRequired, email: signIn.login)
        let resolved = await recovery.resolve(prompt) { update in
            if update.isWorking {
                self.uiState.workingSignInIds.insert(signIn.id)
            } else {
                self.uiState.workingSignInIds.remove(signIn.id)
            }
            self.uiState.signInAgainFeedback[signIn.id] = update.feedback
        }
        uiState.workingSignInIds.remove(signIn.id)
        guard resolved else { return }
        uiState.signInAgainFeedback[signIn.id] = nil
        await reloadExpiredSignIns()
        triggerSync()
    }

    func appleSignInAgainFinished() {
        // `AppleIdSignInViewModel` already cleared the session's expiry.
        if uiState.signInAgainSheet == .choose, uiState.expiredSignIns.count > 1 {
            uiState.appleSignInAgainId = nil
        } else {
            uiState.signInAgainSheet = nil
            uiState.appleSignInAgainId = nil
        }
        Task {
            await reloadExpiredSignIns()
            triggerSync()
        }
    }

    func closeSignInAgainSheet() {
        uiState.signInAgainSheet = nil
        uiState.appleSignInAgainId = nil
    }

    /// The Apple IDs of the "reconnecting" tip after a reload: keeps the
    /// ones the events added, adds the attempts already running when this
    /// ViewModel subscribed (`adding`), and drops any the reauthenticator no
    /// longer runs.
    private func syncReconnectingAppleIds(adding appleIds: [String]) {
        var ids = uiState.reconnectingAppleIds
        for appleId in appleIds where !ids.contains(appleId) {
            ids.append(appleId)
        }
        ids.removeAll { autoReauth?.state(for: $0) != .reconnecting }
        if ids != uiState.reconnectingAppleIds {
            uiState.reconnectingAppleIds = ids
        }
    }

    /// The automatic Apple ID sign-in: the "reconnecting" tip while it runs,
    /// and a toast once it succeeded (the reauthenticator then syncs the
    /// accounts). Apple
    /// sending a code shows the banner again, even if it was closed: the
    /// code waits for the user.
    private func autoReauthEvent(_ event: AppleSessionAutoReauthEvent) {
        switch event {
        case .started(let appleId):
            let id = AppleSessionKeychainStore.normalized(appleId)
            if !uiState.reconnectingAppleIds.contains(id) {
                uiState.reconnectingAppleIds.append(id)
            }
        case .finished(let appleId, let outcome):
            let id = AppleSessionKeychainStore.normalized(appleId)
            uiState.reconnectingAppleIds.removeAll { $0 == id }
            if outcome == .done {
                uiState.toastMessage = ToastMessage(
                    String(localized: "Apple account reconnected", comment: "Home toast once the app signed in again on its own to an expired Apple ID."),
                    icon: "checkmark.circle.fill"
                )
                // The accounts sync from `AppleSessionAutoReauthenticator`
                // (a follow-up run), not from here.
            }
            let revealed = outcome == .needsCode ? ExpiredSignIn.id(of: .appleId(appleId)) : nil
            Task { await reloadExpiredSignIns(revealing: revealed) }
        }
    }

    func dismissSignInAgainBanner() {
        analytics.track(.buttonTap(.dismissSignInAgainBanner, on: .home))
        dismissedSignInAccountIds.formUnion(uiState.expiredSignIns.flatMap { $0.accounts.map(\.id) })
        uiState.showSignInAgainBanner = false
    }

    // MARK: - Pending Agreements

    func dismissPendingAgreements(accountId: String) {
        analytics.track(.buttonTap(.dismissAgreementsBanner, on: .home))
        dismissedAgreementAccountIds.insert(accountId)
        uiState.pendingAgreementsAccounts.removeAll { $0.id == accountId }
    }

    func prepareAgreementShare(accountId: String) async {
        analytics.track(.buttonTap(.shareAgreementsRequest, on: .home))
        // Ignore re-taps while this account's lookup is still running.
        guard !uiState.preparingAgreementShareAccountIds.contains(accountId),
              let account = uiState.pendingAgreementsAccounts.first(where: { $0.id == accountId }) else { return }

        uiState.preparingAgreementShareAccountIds.insert(accountId)
        defer { uiState.preparingAgreementShareAccountIds.remove(accountId) }

        // Fetched on every tap on purpose (no caching): users aren't persisted and
        // the Account Holder can change.
        let accountHolder = await fetchAccountHolder(for: account)
        uiState.agreementShare = AgreementSharePayload(
            accountId: accountId,
            message: AgreementShareMessage.make(teamName: account.name, accountHolder: accountHolder)
        )
        analytics.track(.action(
            .shareAgreementsRequest,
            on: .home,
            result: .success,
            parameters: [AnalyticsParameterKey.hasAccountHolder: .bool(accountHolder != nil)]
        ))
    }

    /// Returns the team member holding the `ACCOUNT_HOLDER` role, or `nil` when it
    /// can't be determined. Failures are logged, never surfaced: Apple may answer
    /// `/v1/users` with 403 `PLA_NOT_ACCEPTED` while agreements are pending, or the
    /// API key may lack permission to list users — the caller then shares the
    /// generic message instead.
    private func fetchAccountHolder(for account: AccountModel) async -> UserModel? {
        guard let fetcher = teamUsersFetcherFactory(account) else {
            Log.print.error("[Home] No credentials for account \(account.id); sharing the generic agreements request")
            return nil
        }
        do {
            let users = try await fetcher.fetchUsers()
            guard let accountHolder = users.first(where: { $0.roles.contains(UserRoleCatalog.accountHolder) }) else {
                Log.print.info("[Home] No Account Holder among \(users.count) users of account \(account.id); sharing the generic agreements request")
                return nil
            }
            return accountHolder
        } catch {
            Log.print.error("[Home] Account Holder lookup failed for account \(account.id): \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Tip Card

    func openTipCard() {
        analytics.track(.buttonTap(.openTipCard, on: .home))
        retireTipCard()
    }

    func dismissTipCard() {
        analytics.track(.buttonTap(.dismissTipCard, on: .home))
        retireTipCard()
    }

    // MARK: - Empty State

    @discardableResult
    func addFirstAccount() -> AccountWizardEntry {
        Log.print.info("[Home] Connect an Account tapped from the no-accounts empty state")
        analytics.track(.buttonTap(.homeEmptyAddAccount, on: .home))
        return FirstAccountPrompt.entry
    }

    private func retireTipCard() {
        uiState.showTipCard = false
        tipCard.retireCard()
    }

    // MARK: - Widgets

    func addWidget(_ kind: HomeWidgetKind) {
        guard !kind.requiresFirebaseProject,
              !uiState.widgets.contains(where: { $0.kind == kind }) else { return }
        analytics.track(.action(.addWidget, on: .customizeWidgets, parameters: [AnalyticsParameterKey.kind: .string(kind.rawValue)]))
        let config = HomeWidgetConfiguration(kind: kind)
        let widget = HomeWidgetRegistry.make(for: config, storage: storage, firebaseWidgets: firebaseWidgets, featureFlags: featureFlags)
        uiState.widgets.append(widget)
        saveWidgetConfigurations()
        Task { await widget.load() }
    }

    func addFirebaseWidget(_ kind: HomeWidgetKind, project: HomeWidgetFirebaseTarget) {
        guard kind.requiresFirebaseProject,
              !uiState.widgets.contains(where: { $0.kind == kind && $0.configuration.firebaseProject?.id == project.id })
        else { return }
        analytics.track(.action(.addWidget, on: .customizeWidgets, parameters: [AnalyticsParameterKey.kind: .string(kind.rawValue)]))
        let config = HomeWidgetConfiguration(kind: kind, firebaseProject: project)
        let widget = HomeWidgetRegistry.make(for: config, storage: storage, firebaseWidgets: firebaseWidgets, featureFlags: featureFlags)
        uiState.widgets.append(widget)
        saveWidgetConfigurations()
        Log.print.info("[Home] Added \(kind.rawValue, privacy: .public) widget for a Firebase project")
        Task {
            await widget.load()
            // A newly pinned project gets its numbers right away.
            await refreshFirebaseWidgets()
        }
    }

    func loadFirebaseWidgetProjects() async {
        let snapshot = await firebaseWidgets.syncProjects(pinned: pinnedFirebaseProjects)
        uiState.firebaseWidgetProjects = snapshot.projects.map(HomeWidgetFirebaseTarget.init)
        uiState.hasFirebaseAccounts = (snapshot.firebaseAccountCount ?? 0) > 0 || !snapshot.projects.isEmpty
    }

    /// The projects pinned by the Home's Firebase Analytics widgets.
    private var pinnedFirebaseProjects: [HomeWidgetFirebaseTarget] {
        uiState.widgets.compactMap { $0.configuration.firebaseProject }
    }

    /// Refreshes the pinned projects' numbers (throttled), then redraws the
    /// Firebase Analytics widgets from the snapshot.
    func refreshFirebaseWidgets() async {
        if hasUnpinnedFirebaseWidgets {
            let snapshot = await firebaseWidgets.syncProjects(pinned: pinnedFirebaseProjects)
            pinUnpinnedFirebaseWidgets(to: snapshot.projects.first)
        }
        await firebaseWidgets.refresh(pinned: pinnedFirebaseProjects)
        for widget in uiState.widgets where widget.kind.requiresFirebaseProject {
            await widget.load()
        }
    }

    /// Firebase widgets saved without a project (the onboarding's preset).
    private var hasUnpinnedFirebaseWidgets: Bool {
        uiState.widgets.contains { $0.kind.requiresFirebaseProject && $0.configuration.firebaseProject == nil }
    }

    /// Pins `project` (the first Firebase project known) to every Firebase
    /// widget saved without one; nothing while no project is known.
    private func pinUnpinnedFirebaseWidgets(to project: FirebaseAnalyticsWidgetProject?) {
        guard let project else { return }
        var pinned = 0
        for index in uiState.widgets.indices {
            let widget = uiState.widgets[index]
            guard widget.kind.requiresFirebaseProject, widget.configuration.firebaseProject == nil else { continue }
            var configuration = widget.configuration
            configuration.firebaseProject = HomeWidgetFirebaseTarget(project)
            uiState.widgets[index] = HomeWidgetRegistry.make(for: configuration, storage: storage,
                                                             firebaseWidgets: firebaseWidgets, featureFlags: featureFlags)
            pinned += 1
        }
        guard pinned > 0 else { return }
        saveWidgetConfigurations()
        Log.print.info("[Home] Pinned the first Firebase project to \(pinned) widgets")
    }

    var widgetCustomization: WidgetCustomizationState {
        WidgetCustomizationState(
            widgets: uiState.widgets.map(\.configuration),
            firebaseProjects: uiState.firebaseWidgetProjects,
            hasFirebaseAccounts: uiState.hasFirebaseAccounts,
            screen: .customizeWidgets
        )
    }

    func removeWidget(id: UUID) {
        if let kind = uiState.widgets.first(where: { $0.id == id })?.kind {
            analytics.track(.action(.removeWidget, on: .customizeWidgets, parameters: [AnalyticsParameterKey.kind: .string(kind.rawValue)]))
        }
        uiState.widgets.removeAll { $0.id == id }
        saveWidgetConfigurations()
    }

    func moveWidgets(from source: IndexSet, to destination: Int) {
        analytics.track(.action(.reorderWidgets, on: .customizeWidgets))
        uiState.widgets.move(fromOffsets: source, toOffset: destination)
        saveWidgetConfigurations()
    }

    /// Kinds not on the Home yet; the Firebase Analytics kinds always (one
    /// widget per project).
    func availableWidgetKinds() -> [HomeWidgetKind] {
        let active = Set(uiState.widgets.map { $0.kind })
        return HomeWidgetKind.allCases.filter {
            $0.requiresFirebaseProject || !active.contains($0)
        }
    }

    private func loadWidgetConfigurations() {
        let configurations: [HomeWidgetConfiguration] = preferences.object(forKey: Self.widgetsStorageKey)
            ?? HomeWidgetRegistry.defaultConfigurations
        uiState.widgets = configurations.map { config in
            HomeWidgetRegistry.make(for: config, storage: storage, firebaseWidgets: firebaseWidgets, featureFlags: featureFlags)
        }
    }

    private func saveWidgetConfigurations() {
        let configurations = uiState.widgets.map { $0.configuration }
        preferences.setObject(configurations, forKey: Self.widgetsStorageKey)
    }

    private func reloadWidgets() async {
        for widget in uiState.widgets {
            await widget.load()
        }
    }
}
