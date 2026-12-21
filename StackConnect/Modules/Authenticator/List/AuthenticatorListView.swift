import SwiftUI

// MARK: - Factory

@MainActor
struct AuthenticatorListViewFactory {

    /// The codes list as the root of the compact Authenticator tab: its own
    /// `NavigationStack`, driven by `coordinator` (owned by `RootTabCoordinator`).
    static func buildTabRoot(coordinator: HomeCoordinator) -> some View {
        AuthenticatorTabRoot(coordinator: coordinator)
    }

    /// The codes list inside a column the caller owns (the split view's middle
    /// column): pushes go through the `HomeCoordinator` of the environment.
    static func build() -> some View {
        AuthenticatorListEntry()
    }
}

// MARK: - Tab Root

private struct AuthenticatorTabRoot: View {
    @ObservedObject var coordinator: HomeCoordinator

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            AuthenticatorListEntry()
                .homeNavigationDestinations()
        }
        .pushSubscriptionGate(coordinator)
        .environmentObject(coordinator)
    }
}

// MARK: - Entry

private struct AuthenticatorListEntry: View {
    @StateObject private var viewModel = AuthenticatorListViewModel()
    @StateObject private var coordinator = AuthenticatorCoordinator()
    @StateObject private var ticker = AuthenticatorTicker()

    var body: some View {
        AuthenticatorListView(viewModel: viewModel, ticker: ticker)
            .environmentObject(coordinator)
    }
}

// MARK: - View

struct AuthenticatorListView<ViewModel: AuthenticatorListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @ObservedObject var ticker: AuthenticatorTicker
    @EnvironmentObject private var coordinator: AuthenticatorCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.editMode) private var editMode

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "Authenticator", comment: "Authenticator tab title and screen title."))
            .toolbar { buildToolbar() }
            .stackSearchable(
                text: $viewModel.uiState.searchText,
                prompt: String(localized: "Search codes", comment: "Authenticator list: search field prompt."),
                resultCount: viewModel.uiState.filteredAccounts.count,
                on: .authenticator
            )
            .sheet(item: $coordinator.sheet) { sheet in
                switch sheet {
                case .add(let start):
                    AuthenticatorAddViewFactory.build(start: start) {
                        coordinator.dismissSheet()
                    } onImport: { count in
                        coordinator.dismissSheet()
                        viewModel.didImport(count: count)
                    }
                }
            }
            .alert(
                String(localized: "Rename Code", comment: "Authenticator: title of the alert that renames a code."),
                isPresented: buildRenameAlertBinding()
            ) {
                buildRenameFields()
            }
            .alert(
                String(localized: "Authenticator", comment: "Authenticator tab title and screen title."),
                isPresented: buildErrorBinding(),
                presenting: viewModel.uiState.errorMessage
            ) { _ in
                Button(String(localized: "OK")) {}
            } message: { message in
                Text(message)
            }
            .toast(message: $viewModel.uiState.toastMessage, duration: 2)
            .task {
                await viewModel.load()
                viewModel.presentIntroIfNeeded()
            }
            .sheet(isPresented: introBinding, onDismiss: introDidDismiss) {
                AuthenticatorIntroSheet(
                    intro: viewModel.uiState.intro,
                    primaryButton: viewModel.uiState.introPrimaryButton,
                    onSelectPage: { page in withAnimation { viewModel.showIntroPage(page) } },
                    onPrimary: { withAnimation { viewModel.introPrimaryAction() } },
                    onSkip: { viewModel.skipIntro() }
                )
            }
            .onAppear { ticker.start() }
            .onDisappear { ticker.stop() }
            .trackScreen(.authenticator)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !viewModel.uiState.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.uiState.accounts.isEmpty {
            buildEmptyState()
        } else if viewModel.uiState.sections.isEmpty {
            ContentUnavailableView.search(text: viewModel.uiState.searchText)
        } else {
            buildList()
        }
    }

    private func buildList() -> some View {
        List {
            buildSharedCountdown()
            ForEach(viewModel.uiState.sections) { section in
                Section {
                    ForEach(section.accounts) { account in
                        buildRow(account)
                    }
                    .onDelete { offsets in
                        if let index = offsets.first {
                            viewModel.requestDelete(section.accounts[index])
                        }
                    }
                    .onMove(perform: viewModel.uiState.isSearching ? nil : { source, destination in
                        Task { await viewModel.move(in: section.kind, from: source, to: destination) }
                    })
                } header: {
                    if let title = section.kind.title {
                        Text(title)
                    }
                }
            }
        }
        .accessibilityIdentifier("authenticator.list")
    }

    /// One countdown above the sections for the most common period: a plain
    /// status line (no card), outside the sections so Edit mode never offers
    /// to move or delete it.
    @ViewBuilder
    private func buildSharedCountdown() -> some View {
        if let period = viewModel.uiState.sharedCountdownPeriod {
            Section {
                AuthenticatorSharedCountdown(period: period, ticker: ticker)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
            }
            .listSectionSpacing(.compact)
        }
    }

    private func buildRow(_ account: AuthenticatorAccount) -> some View {
        AuthenticatorCodeRow(
            account: account,
            linkedAccountName: viewModel.uiState.linkedAccountName(of: account),
            ticker: ticker,
            isMasked: { date in
                viewModel.uiState.isLocked || viewModel.isMasked(account, at: date)
            },
            showsCountdown: viewModel.uiState.showsOwnCountdown(account),
            opensOnTap: editMode?.wrappedValue.isEditing != true,
            onOpen: { openDetail(of: account) },
            onCopy: { viewModel.copyCode(of: account) }
        )
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // Red tint, not `role: .destructive`: that role removes the row
            // at once, and with it the confirmation anchored to the row.
            Button {
                viewModel.requestDelete(account)
            } label: {
                Label(String(localized: "Delete"), systemImage: "trash")
            }
            .tint(.red)
            buildRenameButton(account)
                .tint(.orange)
        }
        .contextMenu {
            Button {
                viewModel.copyCode(of: account)
            } label: {
                Label(String(localized: "Copy Code", comment: "Authenticator: copy the current code."), systemImage: "doc.on.doc")
            }
            Button {
                homeCoordinator.navigateToAuthenticator(.account(id: account.id))
            } label: {
                Label(String(localized: "Details", comment: "Authenticator list: swipe action that opens a code's detail."), systemImage: "info.circle")
            }
            buildRenameButton(account)
            Button(role: .destructive) {
                viewModel.requestDelete(account)
            } label: {
                Label(String(localized: "Delete"), systemImage: "trash")
            }
        }
        // Anchored to the row (swipe, context menu or Edit's delete all ask
        // for this row): on iOS 26 the dialog is a popover pointing at the
        // view it is attached to, not at the whole list.
        .stackConfirmationDialog(
            AuthenticatorDeleteCopy.confirmation(account.displayTitle),
            isPresented: buildDeleteConfirmationBinding(of: account),
            onConfirm: { Task { await viewModel.delete(account) } }
        )
    }

    private func buildRenameButton(_ account: AuthenticatorAccount) -> some View {
        Button {
            viewModel.requestRename(account)
        } label: {
            Label(String(localized: "Rename", comment: "Authenticator list: action that renames a code (service and account)."), systemImage: "pencil")
        }
    }

    private func openDetail(of account: AuthenticatorAccount) {
        if let route = viewModel.detailRoute(forTapOn: account, isEditing: editMode?.wrappedValue.isEditing == true) {
            homeCoordinator.navigateToAuthenticator(route)
        }
    }

    @ViewBuilder
    private func buildRenameFields() -> some View {
        TextField(String(localized: "Service", comment: "Authenticator form: the service a code signs in to (e.g. GitHub)."), text: buildRenameBinding(\.issuer))
            .textInputAutocapitalization(.words)
        TextField(String(localized: "Account", comment: "Authenticator form: the login at the service (e-mail or user name)."), text: buildRenameBinding(\.accountName))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        Button(String(localized: "Save")) {
            // Read now: closing the alert clears the pending rename.
            guard let draft = viewModel.uiState.pendingRename else { return }
            Task { await viewModel.confirmRename(draft) }
        }
        .disabled(viewModel.uiState.pendingRename?.canSave != true)
        Button(String(localized: "Cancel"), role: .cancel) {
            viewModel.cancelRename()
        }
    }

    private func buildEmptyState() -> some View {
        ContentUnavailableView {
            Label(String(localized: "No Codes Yet", comment: "Authenticator empty state title."), systemImage: "lock.shield")
        } description: {
            Text(String(localized: "Add the two-factor codes you use to sign in to your developer accounts and other services.", comment: "Authenticator empty state message."))
        } actions: {
            Button {
                coordinator.presentAdd(.scan)
            } label: {
                Label(String(localized: "Scan QR Code", comment: "Authenticator: add a code by scanning its QR code."), systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(.borderedProminent)

            Button {
                coordinator.presentAdd(.manual)
            } label: {
                Label(String(localized: "Enter Setup Key", comment: "Authenticator: add a code by typing its setup key."), systemImage: "keyboard")
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if !viewModel.uiState.accounts.isEmpty && !viewModel.uiState.isLocked {
                EditButton()
            }
        }
        // Only Edit and Add: the Authenticator settings live in Settings › Authenticator.
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                coordinator.presentAdd()
            } label: {
                Label(String(localized: "Add Code", comment: "Authenticator list: toolbar button that adds a code."), systemImage: "plus")
            }
            .disabled(viewModel.uiState.isLocked)
            .accessibilityIdentifier("authenticator.add")
        }
    }

    // MARK: - Intro

    /// The intro sheet; a swipe down resets it through `closeIntro()`.
    private var introBinding: Binding<Bool> {
        Binding(
            get: { viewModel.uiState.intro.isPresented },
            set: { if !$0 { viewModel.closeIntro() } }
        )
    }

    /// The intro is gone (Skip, its last button or a swipe down): seen; after
    /// "Add First Code" the Add sheet opens, as the toolbar's "Add Code" does.
    private func introDidDismiss() {
        guard viewModel.introDidDismiss() == .addCode else { return }
        coordinator.presentAdd()
    }

    // MARK: - Bindings

    /// Presented on `account`'s row only; also written after Delete Code
    /// closed it: only a dismissal of the confirmation still asked cancels.
    private func buildDeleteConfirmationBinding(of account: AuthenticatorAccount) -> Binding<Bool> {
        Binding(
            get: { viewModel.uiState.isConfirmingDelete(of: account) },
            set: { if !$0, viewModel.uiState.isConfirmingDelete(of: account) { viewModel.cancelDelete() } }
        )
    }

    private func buildRenameAlertBinding() -> Binding<Bool> {
        Binding(
            get: { viewModel.uiState.pendingRename != nil },
            set: { if !$0 { viewModel.cancelRename() } }
        )
    }

    private func buildRenameBinding(_ field: WritableKeyPath<AuthenticatorRenameDraft, String>) -> Binding<String> {
        Binding(
            get: { viewModel.uiState.pendingRename?[keyPath: field] ?? "" },
            set: { viewModel.uiState.pendingRename?[keyPath: field] = $0 }
        )
    }

    private func buildErrorBinding() -> Binding<Bool> {
        Binding(
            get: { viewModel.uiState.errorMessage != nil },
            set: { if !$0 { viewModel.uiState.errorMessage = nil } }
        )
    }
}
