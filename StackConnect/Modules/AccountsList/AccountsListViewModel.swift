import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol AccountsListViewModelProtocol: ObservableObject {
    var uiState: AccountsListUiState { get set }
    func loadAccounts() async
    /// The row's swipe "Delete": asks for confirmation first. Nothing is
    /// deleted and no cover shows until it is confirmed.
    func requestDelete(_ account: AccountModel)
    /// The confirmation was dismissed (Cancel): nothing happens.
    func cancelDelete()
    /// The confirmation accepted: deletes `account` behind the app-blocking
    /// account deletion screen (`AccountDeletionPresenting`), then reloads.
    func deleteAccount(_ account: AccountModel) async
    func clearSearch()
    /// Expands or collapses a store section (tap on its header) and saves
    /// it. Ignored while searching: every section is open then.
    func setGroup(_ groupId: String, expanded: Bool)
    /// The wizard entry that reconnects the account `accountId` (re-import
    /// deep link), or `nil` when it is gone or can't be reconnected.
    func reconnectEntry(forAccountId accountId: String) async -> AccountWizardEntry?
    /// The no-accounts call to action's button (shown with flag
    /// `appleIdSignIn` ON): tracks it and returns the account wizard entry to
    /// open (`FirstAccountPrompt.entry`). Presenting the wizard is the View's
    /// job (via `AccountsListCoordinator`).
    @discardableResult
    func addFirstAccount() -> AccountWizardEntry
    /// Where a tapped row goes: the account's content, or the "Account
    /// Expired" alert for an expired imported account.
    func destination(for account: AccountModel) -> AccountsListDestination
}

// MARK: - UiState

struct AccountsListUiState {
    /// The groups (one per store with stored accounts, whatever the flags),
    /// the search and the statuses.
    var listing = AccountsListingState()
    /// Flag `appleIdSignIn`: the screen shows the no-accounts call to action
    /// only while it is ON (its copy is the same either way). Set by the
    /// ViewModel.
    var isFirstAccountPromptEnabled = false
    /// The account the swipe's "Delete" asks to confirm, `nil` otherwise.
    var pendingDeletion: AccountModel?
    var showDeleteConfirmation = false

    /// "Add Account" and "Import StackConnect Export File" above the groups:
    /// hidden while searching (the list is the search result then).
    var showsTopRows: Bool {
        !listing.isSearching
    }

    /// No account yet (once loaded, not searching) and flag `appleIdSignIn`
    /// ON: the same call to action as the empty Home, on top of the list.
    var showsFirstAccountPrompt: Bool {
        isFirstAccountPromptEnabled
            && listing.hasLoaded && listing.accounts.isEmpty && !listing.isSearching
    }

    /// The "Add Account" row. Hidden while the first-account call to action
    /// is shown: the card already adds an account.
    var showsAddAccountRow: Bool {
        showsTopRows && !showsFirstAccountPrompt
    }

    /// The "No accounts yet" note under the top rows (no card to say it).
    var showsNoAccountsNote: Bool {
        listing.hasLoaded && listing.accounts.isEmpty && !listing.isSearching && !showsFirstAccountPrompt
    }
}

/// Where a row of the accounts list goes.
enum AccountsListDestination: Equatable {
    /// The account's content (apps, projects or repositories).
    case content(HomeRoute)
    /// An expired imported account: the "Account Expired" alert (Re-import).
    case expired(AccountModel)
}

// MARK: - Implementation

/// The one accounts list (Home's accounts card and Settings › Accounts): a
/// grouped list for every store, with search, "Add Account" / "Import",
/// swipe to delete, and rows that open the account's content.
@MainActor
final class AccountsListViewModel: AccountsListViewModelProtocol {

    @Published var uiState = AccountsListUiState()

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let featureFlags: FeatureFlags
    private let statusProvider: AccountStatusProviding
    private let collapseStore: AccountGroupCollapseStoring
    private let deletion: AccountDeletionPresenting
    private var cancellables = Set<AnyCancellable>()

    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        statusProvider: AccountStatusProviding? = nil,
        collapseStore: AccountGroupCollapseStoring = AccountGroupCollapseStore(),
        notificationCenter: NotificationCenter = .default,
        flagChanges: AnyPublisher<Void, Never>? = nil,
        deletion: AccountDeletionPresenting? = nil
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.deletion = deletion ?? AccountDeletionSession.shared
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.featureFlags = featureFlags
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)
        self.collapseStore = collapseStore
        uiState.listing.collapsedGroupIds = collapseStore.collapsedGroupIds()
        applyFeatureFlags()

        // Remote Config changed a flag: the first account prompt follows
        // in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
            .store(in: &cancellables)

        // A sign-in expired or works again, or a sync flagged/cleared
        // agreements; or the wizard / the account settings added, imported,
        // reconnected or removed accounts.
        self.statusProvider.changes
            .merge(with: notificationCenter.publisher(for: .accountsDidChange).map { _ in () }.receive(on: DispatchQueue.main))
            .sink { [weak self] in
                Task { await self?.loadAccounts() }
            }
            .store(in: &cancellables)
    }

    /// The flag-driven state: whether the first account prompt shows.
    private func applyFeatureFlags() {
        uiState.isFirstAccountPromptEnabled = featureFlags.isEnabled(.appleIdSignIn)
    }

    func loadAccounts() async {
        uiState.listing.isLoading = true
        defer {
            uiState.listing.isLoading = false
            uiState.listing.hasLoaded = true
        }
        do {
            uiState.listing.apply(try await AccountsListingSnapshot.load(storage: storage, statusProvider: statusProvider))
        } catch {
            Log.print.error("[AccountsList] Failed to load accounts: \(error.localizedDescription)")
        }
    }

    func clearSearch() {
        uiState.listing.query = ""
    }

    func setGroup(_ groupId: String, expanded: Bool) {
        guard uiState.listing.setGroup(groupId, expanded: expanded) else { return }
        collapseStore.saveCollapsedGroupIds(uiState.listing.collapsedGroupIds)
    }

    func requestDelete(_ account: AccountModel) {
        analytics.track(.buttonTap(.delete, on: .accountsList))
        uiState.pendingDeletion = account
        uiState.showDeleteConfirmation = true
    }

    func cancelDelete() {
        uiState.showDeleteConfirmation = false
        uiState.pendingDeletion = nil
    }

    /// Removes the account with its apps, versions, reply templates and
    /// Keychain credentials (`AccountCascadeDeleter`) behind the account
    /// deletion screen, then reloads.
    func deleteAccount(_ account: AccountModel) async {
        analytics.track(.buttonTap(.confirmDelete, on: .accountsList))
        uiState.showDeleteConfirmation = false
        uiState.pendingDeletion = nil
        let storage = storage
        let keychain = keychain
        let report = await deletion.deleteAccount(account) { progress in
            try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain, progress: progress)
        }
        // Another deletion was running: nothing happened, nothing to report.
        guard !report.wasIgnored else { return }
        if report.succeeded {
            Log.print.info("[AccountsList] Deleted account and related data: \(account.name)")
        } else {
            Log.print.error("[AccountsList] Failed to delete account")
        }
        analytics.track(.action(
            .deleteAccount,
            on: .accountsList,
            result: report.succeeded ? .success : .failure,
            parameters: AnalyticsParameterKey.accountDeletionParameters(kind: account.providerType, report: report)
        ))
        await loadAccounts()
    }

    func reconnectEntry(forAccountId accountId: String) async -> AccountWizardEntry? {
        guard let account: AccountModel = try? await storage.fetch(AccountModel.self, id: accountId),
              AccountWizardConfig.canReconnect(account) else { return nil }
        return .reconnect(account)
    }

    @discardableResult
    func addFirstAccount() -> AccountWizardEntry {
        Log.print.info("[AccountsList] Connect an Account tapped from the no-accounts call to action")
        analytics.track(.buttonTap(.addAccount, on: .accountsList))
        return FirstAccountPrompt.entry
    }

    func destination(for account: AccountModel) -> AccountsListDestination {
        Self.destination(for: account)
    }

    /// Every provider opens its own content screen; an expired imported
    /// account stays locked until its file is imported again.
    static func destination(for account: AccountModel) -> AccountsListDestination {
        guard !account.isExpired else { return .expired(account) }
        switch account.providerType {
        case .apple:      return .content(.appList(account))
        case .googlePlay: return .content(.googlePlayAppList(account))
        case .firebase:   return .content(.firebaseProjectList(account))
        case .github, .gitlab, .azureDevOps: return .content(.codeRepositoryList(account))
        }
    }
}
