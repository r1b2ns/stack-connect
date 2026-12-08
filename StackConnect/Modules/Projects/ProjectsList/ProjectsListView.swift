import SwiftUI

// MARK: - Factory

@MainActor
struct ProjectsListViewFactory {

    /// The projects list as the root of the compact Projects tab: its own
    /// `NavigationStack`, driven by `coordinator` (owned by `RootTabCoordinator`).
    static func buildTabRoot(coordinator: HomeCoordinator) -> some View {
        ProjectsTabRoot(coordinator: coordinator)
    }

    /// The projects list inside a column the caller owns (the split view's
    /// middle column): pushes go through the `HomeCoordinator` of the
    /// environment, so a project opens as the detail column's root.
    static func build() -> some View {
        ProjectsListEntry()
    }
}

// MARK: - Tab Root

private struct ProjectsTabRoot: View {
    @ObservedObject var coordinator: HomeCoordinator

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            ProjectsListEntry()
                .homeNavigationDestinations()
        }
        .environmentObject(coordinator)
    }
}

// MARK: - Entry

private struct ProjectsListEntry: View {
    @StateObject private var viewModel = ProjectsListViewModel()
    @StateObject private var coordinator = ProjectsListCoordinator()

    var body: some View {
        ProjectsListView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

struct ProjectsListView<ViewModel: ProjectsListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: ProjectsListCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    /// A notice handed over by a deep link (`ProjectsListNoticeRouter`).
    @State private var notice: ToastMessage?

    private var state: ProjectsListUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "Projects", comment: "Projects tab title and screen title."))
            .navigationBarTitleDisplayMode(.large)
            .toolbar { buildToolbar() }
            .stackSearchable(
                text: $viewModel.uiState.searchText,
                prompt: String(localized: "Search projects", comment: "Projects list: search field prompt."),
                resultCount: state.filteredItems.count,
                on: .projects
            )
            .sheet(item: $coordinator.sheet) { sheet in
                buildSheet(sheet)
            }
            .task { await viewModel.load() }
            // Separate, so the list never waits for the suggestions.
            .task { await viewModel.loadSuggestions() }
            .trackScreen(.projects)
            .toast(message: $notice, duration: 4)
            // A project link to a project that is gone lands here with a notice.
            .onReceive(ProjectsListNoticeRouter.shared.$pending.compactMap { $0 }) { _ in
                if let pending = ProjectsListNoticeRouter.shared.consume() {
                    notice = ToastMessage(pending.message, icon: pending.systemImage)
                }
            }
    }

    @ViewBuilder
    private func buildSheet(_ sheet: ProjectsListSheet) -> some View {
        switch sheet {
        case .create:
            buildWizard(group: nil)
        case .createFrom(let group):
            buildWizard(group: group)
        case .suggestions:
            ProjectSuggestionsSheet(
                groups: state.unlinkedGroups,
                onSelect: { coordinator.presentCreate(from: $0) },
                onClose: { coordinator.dismissSheet() }
            )
        }
    }

    private func buildWizard(group: SuggestionGroup?) -> some View {
        ProjectWizardViewFactory.build(mode: .create, group: group) { createdId in
            coordinator.dismissSheet()
            if let createdId {
                homeCoordinator.navigateToProjects(.project(id: createdId))
            }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !state.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.items.isEmpty {
            buildEmptyState()
        } else if state.filteredItems.isEmpty {
            ContentUnavailableView.search(text: state.searchText)
        } else {
            buildList()
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if state.showsSuggestionsCard {
            VStack(spacing: 0) {
                buildEmptyStateMessage()
                buildSuggestionsCard()
                    .padding()
            }
        } else {
            buildEmptyStateMessage()
        }
    }

    private func buildEmptyStateMessage() -> some View {
        StackEmptyStateView(
            systemImage: "square.grid.2x2",
            title: String(localized: "No Projects Yet", comment: "Projects list: empty state title."),
            message: String(localized: "A project groups the apps and Firebase projects of one product, from any of your accounts, in one place. Nothing is copied: a project only points at what your accounts already have.", comment: "Projects list: empty state message explaining what a project is."),
            actionTitle: String(localized: "Create Project", comment: "Projects: button that opens the new project wizard.")
        ) {
            coordinator.presentCreate()
        }
        .accessibilityIdentifier("projects.empty")
    }

    private func buildList() -> some View {
        List {
            ForEach(state.filteredItems) { item in
                buildCard(item)
            }
            .onMove(perform: state.isSearching ? nil : { source, destination in
                Task { await viewModel.move(from: source, to: destination) }
            })

            if state.showsSuggestionsCard {
                Section {
                    buildSuggestionsCard()
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }

            if let error = state.errorMessage {
                AccountWizardErrorSection(message: error)
            }
        }
        .accessibilityIdentifier("projects.list")
    }

    /// "N apps without a project": opens the suggestions sheet.
    private func buildSuggestionsCard() -> some View {
        StackDashedCard(
            systemImage: "sparkles",
            title: state.suggestionsCardTitle,
            message: String(localized: "Same bundle ID or name in different accounts", comment: "Projects list: caption of the card suggesting projects for apps that belong to no project."),
            actionTitle: String(localized: "See suggestions", comment: "Projects list: button of the apps-without-a-project card that opens the suggestions.")
        ) {
            coordinator.presentSuggestions()
        }
        .accessibilityIdentifier("projects.suggestionsCard")
    }

    private func buildCard(_ item: ProjectsListItem) -> some View {
        Button {
            homeCoordinator.navigateToProjects(.project(id: item.id))
        } label: {
            HStack(spacing: 12) {
                ProjectIconView(name: item.name, color: item.color)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.linkCountText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !item.services.isEmpty {
                        ProjectServiceBadges(services: item.services)
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("projects.card")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if state.items.count > 1 {
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                coordinator.presentCreate()
            } label: {
                Label(String(localized: "Create Project", comment: "Projects: button that opens the new project wizard."), systemImage: "plus")
            }
            .accessibilityIdentifier("projects.create")
        }
    }
}
