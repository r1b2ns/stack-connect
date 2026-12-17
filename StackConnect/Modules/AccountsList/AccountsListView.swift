import SwiftUI

// MARK: - Factory

@MainActor
struct AccountsListViewFactory {
    /// The one accounts list (Home's accounts card, Settings › Accounts, the
    /// split view's "Add Account" item, which opens the wizard right away
    /// with `initialEntry`).
    static func build(initialEntry: AccountWizardEntry? = nil) -> some View {
        AccountsListEntry(initialEntry: initialEntry)
    }
}

// MARK: - Entry

private struct AccountsListEntry: View {
    @StateObject private var coordinator: AccountsListCoordinator
    @StateObject private var viewModel = AccountsListViewModel()

    init(initialEntry: AccountWizardEntry?) {
        _coordinator = StateObject(wrappedValue: AccountsListCoordinator(initialEntry: initialEntry))
    }

    var body: some View {
        AccountsListView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// A grouped list in the iOS Settings style, one section per store,
/// searchable under the large title. "Add Account" and "Import StackConnect
/// Export File" on top, swipe to delete; a row opens the
/// account's content (its gear opens the account settings).
struct AccountsListView<ViewModel: AccountsListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: AccountsListCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var listing: AccountsListingState { viewModel.uiState.listing }

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "Accounts"))
            .navigationBarTitleDisplayMode(.large)
            .trackScreen(.accountsList)
            .searchable(
                text: $viewModel.uiState.listing.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search accounts", comment: "Accounts lists: placeholder of the search field.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: listing.query, resultCount: listing.visibleCount, on: .accountsList)
            .toolbar { buildToolbar() }
            .task {
                await viewModel.loadAccounts()
                coordinator.presentInitialEntryIfNeeded()
            }
            // The re-import deep link (expired imported account).
            .onReceive(ReimportRouter.shared.$pending.compactMap { $0 }) { request in
                ReimportRouter.shared.pending = nil
                Task {
                    if let entry = await viewModel.reconnectEntry(forAccountId: request.accountId) {
                        coordinator.presentWizard(entry)
                    }
                }
            }
            .fullScreenCover(item: $coordinator.wizardEntry) { entry in
                AccountWizardViewFactory.build(entry: entry, source: .accountsList) {
                    coordinator.dismissWizard()
                }
            }
            // The swipe's "Delete" asks first, like the account settings:
            // the deletion (and its app-blocking screen) starts only once
            // confirmed. Attached to the screen, presenting the account
            // (SwiftUI resets the binding before the confirm action runs).
            .stackConfirmationAlert(
                presenting: viewModel.uiState.pendingDeletion,
                confirmation: Self.deleteConfirmation(for:),
                isPresented: Binding(
                    get: { viewModel.uiState.showDeleteConfirmation },
                    set: { if !$0 { viewModel.cancelDelete() } }
                )
            ) { account in
                Task { await viewModel.deleteAccount(account) }
            }
            .alert(
                String(localized: "Account Expired"),
                isPresented: Binding(
                    get: { coordinator.expiredAccount != nil },
                    set: { if !$0 { coordinator.expiredAccount = nil } }
                ),
                presenting: coordinator.expiredAccount
            ) { account in
                StackTrackedButton(String(localized: "Re-import File"), button: .reimport, on: .accountsList) {
                    coordinator.presentWizard(.reconnect(account))
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .accountsList, role: .cancel) {}
            } message: { account in
                Text("The account \"\(account.name)\" has expired. Re-import its file to keep using it.")
            }
    }

    /// The same words as the account settings' "Delete Account".
    static func deleteConfirmation(for account: AccountModel) -> StackConfirmation {
        StackConfirmation(
            title: String(localized: "Delete Account"),
            message: String(localized: "Are you sure you want to delete \"\(account.name)\"? This action cannot be undone."),
            confirmTitle: String(localized: "Delete"),
            isDestructive: true,
            confirmIdentifier: "accountsList.confirmDelete"
        )
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !listing.hasLoaded && listing.accounts.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if listing.showsNoResults {
            AccountsNoResultsView(query: listing.query) {
                viewModel.clearSearch()
            }
        } else {
            buildList()
        }
    }

    private func buildList() -> some View {
        List {
            if viewModel.uiState.showsFirstAccountPrompt {
                buildFirstAccountPrompt()
            }

            if viewModel.uiState.showsTopRows {
                buildAddSection()
            }

            StackAccountGroupsSections(
                groups: listing.visibleGroups,
                isExpanded: { listing.isExpanded($0) },
                onSetExpanded: { group, expanded in
                    viewModel.setGroup(group.id, expanded: expanded)
                }
            ) { account in
                buildRow(account)
            }

            if viewModel.uiState.showsNoAccountsNote {
                Section {
                    Text("No accounts yet. Add one, or import a file exported from another device.",
                         comment: "Settings › Accounts: shown under the add buttons when there are no accounts.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// No account yet, flag `appleIdSignIn` ON: the Home's call to action
    /// ("Connect Your Accounts"), in place of the "No accounts yet" note.
    private func buildFirstAccountPrompt() -> some View {
        Section {
            StackFirstAccountCTA {
                coordinator.presentWizard(viewModel.addFirstAccount())
            }
            .listRowBackground(Color.clear)
        }
    }

    private func buildAddSection() -> some View {
        Section {
            // Not under the first-account card: it would duplicate it.
            if viewModel.uiState.showsAddAccountRow {
                StackTrackedButton(.addAccount, on: .accountsList) {
                    coordinator.presentWizard(.chooseKind)
                } label: {
                    StackListRow(icon: "plus", iconColor: .blue, title: String(localized: "Add Account"))
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("accountsList.addAccount")
            }

            StackTrackedButton(.importAccount, on: .accountsList) {
                coordinator.presentWizard(.kind(.importFile))
            } label: {
                StackListRow(
                    icon: "square.and.arrow.down",
                    iconColor: .gray,
                    title: String(localized: "Import StackConnect Export File", comment: "Settings › Accounts: opens the account wizard on the import of a .scexport file exported from another device.")
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("accountsList.importFile")
        }
    }

    private func buildRow(_ account: AccountModel) -> some View {
        StackTrackedButton(.account, on: .accountsList) {
            open(account)
        } label: {
            StackAccountRow(account: account, status: listing.accountStatuses[account.id])
        }
        .foregroundStyle(.primary)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                viewModel.requestDelete(account)
            } label: {
                Label(String(localized: "Delete"), systemImage: "trash")
            }
        }
    }

    private func open(_ account: AccountModel) {
        switch viewModel.destination(for: account) {
        case .content(let route):
            homeCoordinator.push(route)
        case .expired(let account):
            coordinator.presentExpiredAlert(for: account)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.add, on: .accountsList) {
                coordinator.presentWizard(.chooseKind)
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(String(localized: "Add Account"))
        }
    }
}

// MARK: - No results

/// The empty search result of the accounts list, with a way out.
struct AccountsNoResultsView: View {
    let query: String
    let onClear: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label {
                Text("No accounts for “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”",
                     comment: "Accounts lists: the search found nothing. The placeholder is the search text.")
            } icon: {
                Image(systemName: "magnifyingglass")
            }
        } description: {
            Text("Search by account name, store or how it's connected.",
                 comment: "Accounts lists: hint under an empty search result.")
        } actions: {
            Button(String(localized: "Clear Search", comment: "Accounts lists: clears the search field.")) {
                onClear()
            }
        }
    }
}

// MARK: - ProviderType + Identifiable

extension ProviderType: Identifiable {
    var id: String { rawValue }
}
