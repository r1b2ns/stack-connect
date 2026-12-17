import SwiftUI

// MARK: - Factory

@MainActor
struct CodeRepositoryListViewFactory {
    /// The repositories of a GitHub, GitLab or Azure DevOps account.
    static func build(account: AccountModel) -> some View {
        CodeRepositoryListEntry(account: account)
    }
}

// MARK: - Entry

private struct CodeRepositoryListEntry: View {
    @StateObject private var viewModel: CodeRepositoryListViewModel
    @StateObject private var reconnectCoordinator = AccountReconnectCoordinator()

    init(account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeRepositoryListViewModel(account: account))
    }

    var body: some View {
        CodeRepositoryListView(viewModel: viewModel)
            .environmentObject(reconnectCoordinator)
            .accountReconnectWizard(reconnectCoordinator) { await viewModel.reconnectDidFinish() }
    }
}

// MARK: - View

/// Search, default branch, last CI run on it and open pull / merge requests
/// per repository. A row opens the repository's detail. Like an account's
/// app list: favorites on top, swipe (iPhone) or inline buttons (Mac) to
/// favorite and archive, and the archived repositories behind the last row.
struct CodeRepositoryListView<ViewModel: CodeRepositoryListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var reconnectCoordinator: AccountReconnectCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    /// The repository whose "Stop Importing" waits for its confirmation.
    @State private var repositoryToStopImporting: CodeRepository?

    private var state: CodeRepositoryListUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search repositories", comment: "Code host account: placeholder of the repository search.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: state.searchQuery, resultCount: state.filteredRepositories.count, on: .codeRepositoryList)
            .onChange(of: state.searchQuery) { viewModel.searchQueryDidChange() }
            .toolbar {
                // The Feed's bell (flag `codeFeed`) with the unread count.
                ToolbarItem(placement: .topBarTrailing) {
                    CodeFeedToolbarBell(account: state.account)
                }
                StackAccountSettingsToolbarItem(account: state.account, screen: .codeRepositoryList)
            }
            .navigationTitle(state.account.name)
            .trackScreen(.codeRepositoryList)
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .toast(
                isPresented: $viewModel.uiState.showSyncToast,
                message: String(localized: "Syncing repositories…", comment: "Code host account: toast while the repository list refreshes.")
            )
            .toast(message: $viewModel.uiState.toastMessage)
            .alert(
                repositoryToStopImporting.map(NotImportedCodeRepositoriesCopy.stopImportingConfirmTitle) ?? "",
                isPresented: Binding(get: { repositoryToStopImporting != nil }, set: { if !$0 { repositoryToStopImporting = nil } }),
                presenting: repositoryToStopImporting
            ) { repository in
                Button(NotImportedCodeRepositoriesCopy.stopImportingTitle, role: .destructive) {
                    Task { await viewModel.stopImporting(repository) }
                }
                .accessibilityIdentifier("codeRepositoryList.stopImportingConfirm")
                Button(NotImportedCodeRepositoriesCopy.cancel, role: .cancel) {}
            } message: { _ in
                Text(NotImportedCodeRepositoriesCopy.stopImportingConfirmMessage)
            }
    }

    private var isRunningOnMac: Bool {
        ProcessInfo.processInfo.isiOSAppOnMac
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if state.isLoading && state.repositories.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.showsEmptyState {
            buildEmptyState()
                .stackAccountStatusInset(state.accountStatus, action: reconnectAction)
        } else {
            buildList()
        }
    }

    /// "Update Token" (a token gone from the Keychain, or no longer
    /// accepted); `nil` when there is nothing to fix here.
    private var reconnectAction: StackAccountStatusAction? {
        let account = state.account
        return StackAccountStatusAction(reconnect: state.reconnectMethod, on: .codeRepositoryList) {
            reconnectCoordinator.presentReconnect(account)
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if !state.searchQuery.isEmpty {
            ContentUnavailableView.search(text: state.searchQuery)
        } else if let error = state.error {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                if let method = state.reconnectMethod {
                    Button(method.reconnectTitle) {
                        reconnectCoordinator.presentReconnect(state.account)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("codeRepositoryList.updateToken")
                }
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: .codeRepositoryList) {
                    Task { await viewModel.load() }
                }
                if state.archivedCount > 0 {
                    buildArchivedButton()
                }
            }
        } else if state.isEveryRepositoryArchived {
            ContentUnavailableView {
                Label(String(localized: "No Repositories", comment: "Code host account: the token reaches no repository."),
                      systemImage: "folder")
            } description: {
                Text("Every repository of this account is hidden.", comment: "Code host account: empty repository list, the user hid every repository.")
            } actions: {
                // With every repository hidden this is the only way to reach them.
                buildArchivedButton()
            }
        } else {
            ContentUnavailableView {
                Label(String(localized: "No Repositories", comment: "Code host account: the token reaches no repository."),
                      systemImage: "folder")
            } description: {
                Text("This token doesn't reach any repository yet.", comment: "Code host account: empty repository list.")
            }
        }
    }

    private func buildArchivedButton() -> some View {
        StackArchivedAppsButton(
            screen: .codeRepositoryList,
            title: ArchivedCodeRepositoriesCopy.title,
            accessibilityIdentifier: ArchivedCodeRepositoriesCopy.accessibilityIdentifier
        ) {
            homeCoordinator.navigateToArchivedCodeRepositories(state.account)
        }
    }


    private func buildList() -> some View {
        List {
            StackAccountStatusSection(status: state.accountStatus, action: reconnectAction)

            if let error = state.error {
                buildErrorSection(error)
            }

            if state.isDiscoveryEnabled {
                buildDiscoverySections()
            } else {
                buildClassicSections()
            }

            // Last, like the app lists' "Hidden Apps" row (not while
            // searching with discovery: the prototype keeps the results
            // last).
            if !(state.isDiscoveryEnabled && state.isSearchActive) {
                StackArchivedAppsSection(
                    screen: .codeRepositoryList,
                    title: ArchivedCodeRepositoriesCopy.title,
                    accessibilityIdentifier: ArchivedCodeRepositoriesCopy.accessibilityIdentifier
                ) {
                    homeCoordinator.navigateToArchivedCodeRepositories(state.account)
                } extraRows: {
                    if state.showsNotImportedRepositories {
                        buildNotImportedRow()
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// "Not Imported Repositories ›", under "Hidden Repositories".
    private func buildNotImportedRow() -> some View {
        StackTrackedButton(.notImportedRepositories, on: .codeRepositoryList) {
            homeCoordinator.navigateToNotImportedCodeRepositories(state.account)
        } label: {
            StackListRow(
                icon: NotImportedCodeRepositoriesCopy.systemImage,
                iconColor: .blue,
                title: NotImportedCodeRepositoriesCopy.title
            )
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier(NotImportedCodeRepositoriesCopy.accessibilityIdentifier)
    }

    /// Favorites, then the repositories: the list without discovery.
    @ViewBuilder
    private func buildClassicSections() -> some View {
        if !state.favoriteRepositories.isEmpty {
            Section {
                ForEach(state.favoriteRepositories) { repository in
                    buildRepositoryButton(repository)
                }
            } header: {
                Label(StackPinAction.pinnedSectionTitle, systemImage: StackPinAction.pinnedSystemImage)
            } footer: {
                // Every shown repository is a favorite: the host's
                // location goes under this section.
                if state.regularRepositories.isEmpty, let location = state.locationLabel {
                    Text(verbatim: location)
                }
            }
        }

        if !state.regularRepositories.isEmpty {
            Section {
                ForEach(state.regularRepositories) { repository in
                    buildRepositoryButton(repository)
                }
            } header: {
                Text(AccountWizardCopy.shortTitle(of: .items, kind: .repositories))
            } footer: {
                if let location = state.locationLabel {
                    Text(verbatim: location)
                }
            }
        }
    }

    // MARK: - Discovery

    /// Chips, favorites (local), the selected scope's repositories and,
    /// while searching, the results on the whole host.
    @ViewBuilder
    private func buildDiscoverySections() -> some View {
        if state.showsScopes {
            Section {
                StackFilterChips(
                    items: state.availableScopes,
                    selection: state.scope,
                    title: { CodeRepositoryListCopy.chipTitle($0, count: state.count(of: $0)) },
                    onSelect: { viewModel.selectScope($0) },
                    identifier: { "codeRepositoryList.scope.\($0.rawValue)" }
                )
                .accessibilityIdentifier("codeRepositoryList.scopes")
            }
        }

        if !state.favoriteRepositories.isEmpty {
            Section {
                ForEach(state.favoriteRepositories) { repository in
                    buildRepositoryButton(repository)
                }
            } header: {
                Label(StackPinAction.pinnedSectionTitle, systemImage: StackPinAction.pinnedSystemImage)
                    .accessibilityIdentifier("codeRepositoryList.favorites")
            } footer: {
                if let host = state.host {
                    Text(CodeRepositoryListCopy.favoritesFooter(host: host))
                }
            }
        }

        buildScopeSection()

        if state.showsGlobalSearch, let host = state.host {
            buildGlobalSearchSection(host: host)
        }
    }

    /// The selected scope's repositories ("In this account · …" while
    /// searching).
    private func buildScopeSection() -> some View {
        let rows = state.regularRepositories
        return Section {
            if state.isScopeLoading {
                buildLoadingRow()
            } else if rows.isEmpty, let error = state.scopeError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
            } else if rows.isEmpty {
                // Every repository of the scope is a favorite: the favorites
                // section above lists them, nothing to say here.
                if state.isSearchActive || (state.scopeRepositories(state.scope) ?? []).isEmpty {
                    Text(state.isSearchActive ? CodeRepositoryListCopy.noMatch : CodeRepositoryListCopy.emptyScope(state.scope))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeRepositoryList.scopeEmpty")
                }
            } else {
                ForEach(rows) { repository in
                    buildRepositoryButton(repository)
                }
            }
        } header: {
            Text(state.isSearchActive ? CodeRepositoryListCopy.inThisAccount(state.scope) : CodeRepositoryListCopy.sectionTitle(state.scope))
                .accessibilityIdentifier("codeRepositoryList.accountSection")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let host = state.host {
                    Text(CodeRepositoryListCopy.scopeFooter(state.scope, host: host))
                }
                if let location = state.locationLabel {
                    Text(verbatim: location)
                }
            }
        }
    }

    /// "On GitHub" / "On GitLab": the search on the whole host, with its
    /// order.
    private func buildGlobalSearchSection(host: CodeHostKind) -> some View {
        let search = state.globalSearch
        return Section {
            if search.results.isEmpty {
                if search.isLoading || !search.hasLoaded {
                    buildLoadingRow()
                } else if let error = search.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                        .accessibilityIdentifier("codeRepositoryList.globalError")
                } else {
                    Text(CodeRepositoryListCopy.noResults)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeRepositoryList.globalEmpty")
                }
            } else {
                ForEach(search.results) { result in
                    buildResultButton(result)
                }
                if search.nextCursor != nil || (search.isLoading && search.hasLoaded) {
                    buildLoadingRow()
                }
            }
        } header: {
            HStack {
                Text(CodeRepositoryListCopy.globalTitle(host: host, location: state.locationLabel))
                    .accessibilityIdentifier("codeRepositoryList.globalSection")
                Spacer()
                buildSortMenu()
            }
        } footer: {
            Text(CodeRepositoryListCopy.globalFooter(host: host))
        }
    }

    private func buildSortMenu() -> some View {
        Menu {
            ForEach(CodeRepositorySearchSort.allCases, id: \.self) { sort in
                Button {
                    viewModel.setSearchSort(sort)
                } label: {
                    if sort == state.globalSearch.sort {
                        Label(CodeRepositoryListCopy.sortTitle(sort), systemImage: "checkmark")
                    } else {
                        Text(CodeRepositoryListCopy.sortTitle(sort))
                    }
                }
                .accessibilityIdentifier("codeRepositoryList.searchSort.\(sort.rawValue)")
            }
        } label: {
            HStack(spacing: 3) {
                Text(CodeRepositoryListCopy.sortTitle(state.globalSearch.sort))
                Image(systemName: "chevron.down")
                    .imageScale(.small)
            }
            .font(.subheadline)
            .textCase(nil)
        }
        .accessibilityLabel(CodeRepositoryListCopy.sortLabel)
        .accessibilityValue(CodeRepositoryListCopy.sortTitle(state.globalSearch.sort))
        .accessibilityIdentifier("codeRepositoryList.searchSort")
    }

    private func buildResultButton(_ result: CodeDiscoveredRepository) -> some View {
        StackTrackedButton(.repository, on: .codeRepositoryList) {
            homeCoordinator.navigateToCodeRepositoryDetail(repository: result.repository, account: state.account)
        } label: {
            CodeDiscoveredRepositoryRow(result: result, isWatched: state.isWatched(result))
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codeRepositoryList.result.\(result.repository.fullPath)")
        .task { await viewModel.loadMoreSearchResultsIfNeeded(after: result) }
    }

    private func buildLoadingRow() -> some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("codeRepositoryList.loading")
    }

    private func buildRepositoryButton(_ repository: CodeRepository) -> some View {
        StackTrackedButton(.repository, on: .codeRepositoryList) {
            homeCoordinator.navigateToCodeRepositoryDetail(repository: repository, account: state.account)
        } label: {
            CodeRepositoryRow(
                repository: repository,
                summary: state.summaries[repository.id],
                isLoadingSummary: state.loadingSummaryIds.contains(repository.id),
                isArchived: state.isArchived(repository)
            ) {
                if state.isWatched(repository) {
                    CodeRepositoryWatchingIcon()
                }
                if isRunningOnMac, canArchive(repository) {
                    buildInlineArchiveButton(repository)
                }
                buildPinButton(repository)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("codeRepository.\(repository.fullPath)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if canArchive(repository) {
                buildStopImportingButton(repository)
                buildArchiveButton(repository)
            }
            buildFavoriteButton(repository)
        }
        .contextMenu {
            buildFavoriteButton(repository)
            if canArchive(repository) {
                buildArchiveButton(repository)
                Divider()
                buildStopImportingButton(repository)
            }
        }
        .task { await viewModel.loadSummaryIfNeeded(for: repository) }
    }

    // MARK: - Favorite / archive

    /// Only the account's own repositories hide (the archived screen lists
    /// those); a watched or starred one from elsewhere only favorites.
    private func canArchive(_ repository: CodeRepository) -> Bool {
        !state.isDiscoveryEnabled || state.isAccountRepository(repository)
    }

    /// Pin toggle in the row, like the app lists..
    private func buildPinButton(_ repository: CodeRepository) -> some View {
        let isFavorite = state.isFavorite(repository)
        return StackTrackedButton(.favorite, on: .codeRepositoryList) {
            Task { await viewModel.toggleFavorite(repository) }
        } label: {
            Image(systemName: StackPinAction.stateSystemImage(isPinned: isFavorite))
                .font(.caption)
                .foregroundStyle(isFavorite ? AnyShapeStyle(StackPinAction.tint) : AnyShapeStyle(.tertiary))
        }
        .buttonStyle(.borderless)
        .help(StackPinAction.title(isPinned: isFavorite))
        .accessibilityLabel(StackPinAction.title(isPinned: isFavorite))
        .accessibilityIdentifier("codeRepository.favorite.\(repository.fullPath)")
    }

    /// Mac: one-click hide / show in the row (the iPhone swipe action).
    private func buildInlineArchiveButton(_ repository: CodeRepository) -> some View {
        let isArchived = state.isArchived(repository)
        return StackTrackedButton(isArchived ? .unarchive : .archive, on: .codeRepositoryList) {
            Task { await viewModel.toggleArchive(repository) }
        } label: {
            Image(systemName: StackHideAction.systemImage(isHidden: isArchived))
                .foregroundStyle(.gray)
        }
        .buttonStyle(.borderless)
        .help(StackHideAction.title(isHidden: isArchived))
        .accessibilityLabel(StackHideAction.title(isHidden: isArchived))
    }

    private func buildFavoriteButton(_ repository: CodeRepository) -> some View {
        let isFavorite = state.isFavorite(repository)
        return StackTrackedButton(.favorite, on: .codeRepositoryList) {
            Task { await viewModel.toggleFavorite(repository) }
        } label: {
            Label(StackPinAction.title(isPinned: isFavorite),
                  systemImage: StackPinAction.actionSystemImage(isPinned: isFavorite))
        }
        .tint(StackPinAction.tint)
    }

    private func buildArchiveButton(_ repository: CodeRepository) -> some View {
        let isArchived = state.isArchived(repository)
        return StackTrackedButton(isArchived ? .unarchive : .archive, on: .codeRepositoryList) {
            Task { await viewModel.toggleArchive(repository) }
        } label: {
            Label(StackHideAction.title(isHidden: isArchived),
                  systemImage: StackHideAction.systemImage(isHidden: isArchived))
        }
        .tint(.gray)
    }

    /// Takes the repository out of the account's scope, after the alert.
    /// Only the account's own repositories (as hide).
    private func buildStopImportingButton(_ repository: CodeRepository) -> some View {
        StackTrackedButton(.stopImportingRepository, on: .codeRepositoryList) {
            repositoryToStopImporting = repository
        } label: {
            Label(NotImportedCodeRepositoriesCopy.stopImportingTitle, systemImage: NotImportedCodeRepositoriesCopy.stopImportingSystemImage)
        }
        .tint(.red)
        .disabled(state.stoppingImportIds.contains(repository.id))
        .accessibilityIdentifier("codeRepositoryList.stopImporting.\(repository.fullPath)")
    }

    /// A failed sync above a cached list (an expired token, a rate limit).
    private func buildErrorSection(_ error: String) -> some View {
        Section {
            Label(error, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.subheadline)
            if let method = state.reconnectMethod, state.accountStatus == nil {
                Button(method.reconnectTitle) {
                    reconnectCoordinator.presentReconnect(state.account)
                }
                .accessibilityIdentifier("codeRepositoryList.updateToken")
            }
        }
    }
}

// MARK: - Row

/// `{host tile} {name / namespace · branch} ——— {CI pill} {PR count}
/// {archived badge} {accessory} {chevron}`. The accessory holds the list's
/// inline buttons (favorite pin, Mac archive / unarchive).
struct CodeRepositoryRow<Accessory: View>: View {

    let repository: CodeRepository
    let summary: CodeRepositorySummary?
    let isLoadingSummary: Bool
    let isArchived: Bool
    private let accessory: Accessory
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Where the CI pill and the pull request count go.
    enum ExtrasPlacement: Equatable {
        /// After the name, never squeezed: the name and subtitle truncate.
        case trailing
        /// Under the subtitle (accessibility text sizes: beside the name
        /// they'd leave it no room).
        case below

        static func placement(for size: DynamicTypeSize) -> ExtrasPlacement {
            size.isAccessibilitySize ? .below : .trailing
        }
    }

    private var extrasPlacement: ExtrasPlacement { .placement(for: dynamicTypeSize) }

    init(
        repository: CodeRepository,
        summary: CodeRepositorySummary?,
        isLoadingSummary: Bool = false,
        isArchived: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.repository = repository
        self.summary = summary
        self.isLoadingSummary = isLoadingSummary
        self.isArchived = isArchived
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: repository.host.providerType.iconName, color: repository.host.providerType.color, size: 36)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                StackRepositoryName(repository)
                    .font(.body)
                    .fontWeight(.medium)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if extrasPlacement == .below {
                    buildExtras(alignment: .leading)
                        .padding(.top, 2)
                }
            }
            // The trailing CI pill and PR count are `Label`s, and SwiftUI
            // aligns the list separator to a Label's title by default, which
            // started it under the pill. Pin it under the repository name.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }

            Spacer(minLength: 8)

            if extrasPlacement == .trailing {
                buildExtras(alignment: .trailing)
                    .fixedSize()
                    .layoutPriority(1)
            }

            if isArchived {
                Image(systemName: StackHideAction.hiddenSystemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(StackHideAction.hiddenTitle)
            }

            accessory

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }

    /// "northwind-labs · main".
    private var subtitle: String {
        [repository.namespace, repository.defaultBranch]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    @ViewBuilder
    private func buildExtras(alignment: HorizontalAlignment) -> some View {
        if let summary {
            VStack(alignment: alignment, spacing: 4) {
                if let run = summary.latestRun {
                    StackPipelineStatusPill(status: run.status)
                }
                if let count = summary.openPullRequestCount, count > 0, let text = summary.openPullRequestCountText {
                    // An HStack, not a Label (a List row spreads a Label's
                    // icon and title apart).
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.pull")
                        Text(verbatim: text)
                            .lineLimit(1)
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(summary.openPullRequestCountIsLowerBound == true
                        ? Text("\(count)+ open", comment: "VoiceOver: open pull / merge requests of a repository, at least this many (only the first page was read). The placeholder is the count, e.g. 100.")
                        : Text("\(count) open", comment: "VoiceOver: open pull / merge requests of a repository. The placeholder is the count."))
                }
            }
        } else if isLoadingSummary {
            ProgressView()
                .controlSize(.small)
        }
    }
}

extension CodeRepositoryRow where Accessory == EmptyView {
    /// A row without inline buttons.
    init(repository: CodeRepository, summary: CodeRepositorySummary?, isLoadingSummary: Bool = false, isArchived: Bool = false) {
        self.init(repository: repository, summary: summary, isLoadingSummary: isLoadingSummary, isArchived: isArchived) {
            EmptyView()
        }
    }
}
