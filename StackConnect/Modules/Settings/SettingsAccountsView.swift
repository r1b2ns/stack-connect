import SwiftUI

// MARK: - Factory

@MainActor
struct SettingsAccountsViewFactory {
    static func build() -> some View {
        SettingsAccountsEntry()
    }
}

// MARK: - Entry

private struct SettingsAccountsEntry: View {
    @StateObject private var coordinator = SettingsAccountsCoordinator()
    @StateObject private var viewModel = SettingsAccountsViewModel()

    var body: some View {
        SettingsAccountsView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Settings › Accounts (plan `unified-accounts.md` §4): search, "Add account"
/// and "Import .scexport file", a per-store "Add", rows that open the account
/// detail, and "Delete all accounts" at the bottom.
struct SettingsAccountsView<ViewModel: SettingsAccountsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: SettingsAccountsCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var listing: AccountsListingState { viewModel.uiState.listing }

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "Accounts"))
            .trackScreen(.settingsAccounts)
            .searchable(
                text: $viewModel.uiState.listing.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search accounts", comment: "Accounts lists: placeholder of the search field.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: listing.query, resultCount: listing.visibleCount, on: .settingsAccounts)
            .toolbar { buildToolbar() }
            .task { await viewModel.loadAccounts() }
            .fullScreenCover(item: $coordinator.wizardEntry) { entry in
                AccountWizardViewFactory.build(entry: entry) {
                    coordinator.dismissWizard()
                }
            }
            .alert(
                String(localized: "Delete All Accounts"),
                isPresented: $viewModel.uiState.showDeleteAllConfirmation
            ) {
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .settingsAccounts, role: .cancel) {}
                Button(String(localized: "Delete All"), role: .destructive) {
                    Task {
                        await viewModel.deleteAllAccounts()
                        homeCoordinator.popToRoot()
                    }
                }
            } message: {
                Text(String(localized: "This will permanently delete all accounts, apps, versions, and credentials from the app. This action cannot be undone."))
            }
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

            if !listing.isSearching {
                buildAddSection()
            }

            StackAccountGroupsSections(
                groups: listing.visibleGroups,
                onAdd: { provider in
                    // The Code section with several hosts on: choose first.
                    coordinator.presentWizard(provider.map { .kind(.provider($0)) } ?? .chooseKind)
                },
                addableProviders: viewModel.uiState.addableProviders,
                isExpanded: { listing.isExpanded($0) },
                onSetExpanded: { group, expanded in
                    viewModel.setGroup(group.id, expanded: expanded)
                }
            ) { account in
                buildRow(account)
            }

            if listing.accounts.isEmpty && !viewModel.uiState.showsFirstAccountPrompt {
                Section {
                    Text("No accounts yet. Add one, or import a file exported from another device.",
                         comment: "Settings › Accounts: shown under the add buttons when there are no accounts.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            if !listing.accounts.isEmpty && !listing.isSearching {
                buildDeleteAllSection()
            }
        }
    }

    /// No account yet, flag `appleIdSignIn` ON: the Home's call to action
    /// (email and password first), in place of the "No accounts yet" note.
    private func buildFirstAccountPrompt() -> some View {
        Section {
            StackFirstAccountCTA(prompt: viewModel.uiState.firstAccountPrompt) { action in
                coordinator.presentWizard(viewModel.addFirstAccount(action))
            }
            .listRowBackground(Color.clear)
        }
    }

    private func buildAddSection() -> some View {
        Section {
            // Not under the first-account card: it would duplicate it.
            if viewModel.uiState.showsAddAccountRow {
                StackTrackedButton(.addAccount, on: .settingsAccounts) {
                    coordinator.presentWizard(.chooseKind)
                } label: {
                    StackListRow(icon: "plus", iconColor: .blue, title: String(localized: "Add Account"))
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("settingsAccounts.addAccount")
            }

            StackTrackedButton(.importAccount, on: .settingsAccounts) {
                coordinator.presentWizard(.kind(.importFile))
            } label: {
                StackListRow(
                    icon: "square.and.arrow.down",
                    iconColor: .gray,
                    title: String(localized: "Import StackConnect Export File", comment: "Settings › Accounts: opens the account wizard on the import of a .scexport file exported from another device.")
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("settingsAccounts.importFile")
        }
    }

    private func buildRow(_ account: AccountModel) -> some View {
        StackTrackedButton(.account, on: .settingsAccounts) {
            homeCoordinator.navigateToAccountDetail(account)
        } label: {
            StackAccountRow(account: account, status: listing.accountStatuses[account.id])
        }
        .foregroundStyle(.primary)
    }

    private func buildDeleteAllSection() -> some View {
        Section {
            StackTrackedButton(.deleteAllAccounts, on: .settingsAccounts, role: .destructive) {
                viewModel.uiState.showDeleteAllConfirmation = true
            } label: {
                Label(String(localized: "Delete All Accounts"), systemImage: "trash.fill")
            }
        } footer: {
            Text("Removes every account, its apps and its credentials from this device.",
                 comment: "Settings › Accounts: footer of Delete All Accounts.")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.add, on: .settingsAccounts) {
                coordinator.presentWizard(.chooseKind)
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(String(localized: "Add Account"))
        }
    }
}

// MARK: - ProviderType + Identifiable

extension ProviderType: Identifiable {
    var id: String { rawValue }
}
