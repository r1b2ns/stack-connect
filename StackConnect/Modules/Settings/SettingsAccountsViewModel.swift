import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol SettingsAccountsViewModelProtocol: ObservableObject {
    var uiState: SettingsAccountsUiState { get set }
    func loadAccounts() async
    func clearSearch()
    /// Expands or collapses a store section (tap on its header) and saves
    /// it. Ignored while searching: every section is open then.
    func setGroup(_ groupId: String, expanded: Bool)
    /// "Delete all accounts" confirmed: every stored account (Google Play included, whatever the flag), with its data.
    func deleteAllAccounts() async
    /// A button of the no-accounts call to action (flag `appleIdSignIn` ON):
    /// tracks it and returns the account wizard entry to open. Presenting
    /// the wizard is the View's job (via `SettingsAccountsCoordinator`).
    @discardableResult
    func addFirstAccount(_ action: FirstAccountAction) -> AccountWizardEntry
}

// MARK: - UiState

struct SettingsAccountsUiState {
    /// The groups (one per store with stored accounts, whatever the flags),
    /// the search and the statuses.
    var listing = AccountsListingState()
    /// The stores whose group header offers "Add" (no Google Play while
    /// `googlePlayAccounts` is OFF: its stored accounts still list). Set by
    /// the ViewModel.
    var addableProviders: Set<ProviderType> = []
    var showDeleteAllConfirmation = false
    /// What the no-accounts call to action offers. Set by the ViewModel.
    var firstAccountPrompt = FirstAccountPrompt(offersEmailAndPassword: false)

    /// No account yet (once loaded, not searching) and flag `appleIdSignIn`
    /// ON: the same call to action as the empty Home, on top of the list.
    /// With the flag OFF the screen stays as it was (no card).
    var showsFirstAccountPrompt: Bool {
        firstAccountPrompt.offersEmailAndPassword
            && listing.hasLoaded && listing.accounts.isEmpty && !listing.isSearching
    }

    /// The "Add Account" row above the groups. Hidden while the first-account
    /// call to action is shown: the card already adds an account. Flag OFF
    /// or with accounts: always there (except while searching, like the
    /// whole add section).
    var showsAddAccountRow: Bool {
        !showsFirstAccountPrompt
    }
}

// MARK: - Implementation

/// Settings › Accounts (plan `unified-accounts.md` §4): search, add or import
/// an account, a per-store "Add", rows that open the account, and "Delete all
/// accounts" at the bottom.
@MainActor
final class SettingsAccountsViewModel: SettingsAccountsViewModelProtocol {

    @Published var uiState = SettingsAccountsUiState()

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let statusProvider: AccountStatusProviding
    private let collapseStore: AccountGroupCollapseStoring
    private let featureFlags: FeatureFlags
    private var cancellables = Set<AnyCancellable>()

    init(
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        statusProvider: AccountStatusProviding? = nil,
        collapseStore: AccountGroupCollapseStoring = AccountGroupCollapseStore(),
        notificationCenter: NotificationCenter = .default,
        flagChanges: AnyPublisher<Void, Never>? = nil
    ) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.keychain = keychain
        self.analytics = analytics
        self.statusProvider = statusProvider ?? AccountStatusService(storage: storage, keychain: keychain)
        self.collapseStore = collapseStore
        self.featureFlags = featureFlags
        uiState.listing.collapsedGroupIds = collapseStore.collapsedGroupIds()
        applyFeatureFlags()

        // Remote Config changed a flag: the "Add" buttons and the first
        // account prompt follow in place.
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in self?.applyFeatureFlags() }
            .store(in: &cancellables)

        // A sign-in expired or works again, a sync flagged/cleared agreements,
        // or the wizard / the detail added or removed accounts.
        self.statusProvider.changes
            .merge(with: notificationCenter.publisher(for: .accountsDidChange).map { _ in () }.receive(on: DispatchQueue.main))
            .sink { [weak self] in
                Task { await self?.loadAccounts() }
            }
            .store(in: &cancellables)
    }

    /// The flag-driven state: which stores take new accounts, and how the
    /// first account prompt offers to connect.
    private func applyFeatureFlags() {
        uiState.firstAccountPrompt = FirstAccountPrompt(featureFlags: featureFlags)
        uiState.addableProviders = Set(featureFlags.providersForNewAccounts)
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
            Log.print.error("[SettingsAccounts] Failed to load accounts: \(error.localizedDescription)")
        }
    }

    func clearSearch() {
        uiState.listing.query = ""
    }

    func setGroup(_ groupId: String, expanded: Bool) {
        guard uiState.listing.setGroup(groupId, expanded: expanded) else { return }
        collapseStore.saveCollapsedGroupIds(uiState.listing.collapsedGroupIds)
    }

    @discardableResult
    func addFirstAccount(_ action: FirstAccountAction) -> AccountWizardEntry {
        Log.print.info("[SettingsAccounts] \(action.rawValue, privacy: .public) tapped from the no-accounts call to action")
        analytics.track(.buttonTap(Self.emptyStateButton(for: action), on: .settingsAccounts))
        return action.entry
    }

    private static func emptyStateButton(for action: FirstAccountAction) -> AnalyticsButton {
        switch action {
        case .addAccount:       return .addAccount
        case .emailAndPassword: return .accountsEmptyEmailPassword
        case .apiKey:           return .accountsEmptyApiKey
        case .otherAccount:     return .accountsEmptyOtherAccount
        }
    }

    func deleteAllAccounts() async {
        analytics.track(.buttonTap(.confirmDeleteAllAccounts, on: .settingsAccounts))
        do {
            // Every stored account is listed (flags only gate adding new
            // ones), so "Delete All" deletes every stored account.
            let allAccounts: [AccountModel] = try await storage.fetchAll(AccountModel.self)

            // Each account is deleted independently: one failing must not stop the others.
            var failedCount = 0
            for account in allAccounts {
                do {
                    try await AccountCascadeDeleter.delete(account, storage: storage, keychain: keychain)
                } catch {
                    failedCount += 1
                    Log.print.error("[SettingsAccounts] Failed to delete account \(account.name): \(error.localizedDescription)")
                }
            }

            Log.print.info("[SettingsAccounts] Deleted all accounts and related data (\(allAccounts.count) accounts)")
            analytics.track(.action(
                .deleteAllAccounts,
                on: .settingsAccounts,
                result: failedCount == 0 ? .success : .failure,
                parameters: [
                    AnalyticsParameterKey.count: .int(allAccounts.count),
                    AnalyticsParameterKey.failedCount: .int(failedCount)
                ]
            ))
        } catch {
            Log.print.error("[SettingsAccounts] Failed to delete all accounts: \(error.localizedDescription)")
            analytics.track(.action(.deleteAllAccounts, on: .settingsAccounts, result: .failure))
        }
        await loadAccounts()
    }
}
