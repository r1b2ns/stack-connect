import SwiftUI

// MARK: - Factory

@MainActor
struct ProjectsListViewFactory {
    /// The projects list (flag `projects`): Home's Projects card and the
    /// split view's Projects item.
    static func build() -> some View {
        ProjectsListEntry()
    }
}

// MARK: - Entry

private struct ProjectsListEntry: View {
    @StateObject private var coordinator = ProjectsListCoordinator()
    @StateObject private var viewModel = ProjectsListViewModel()

    var body: some View {
        ProjectsListView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Every project, searchable under the large title; "+" creates one, swipe
/// deletes (after a confirmation), a row opens the project.
struct ProjectsListView<ViewModel: ProjectsListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: ProjectsListCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.analytics) private var analytics

    private var state: ProjectsListUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .navigationTitle(StackProjectCopy.title)
            .navigationBarTitleDisplayMode(.large)
            .trackScreen(.projects)
            .searchable(
                text: $viewModel.uiState.query,
                placement: .navigationBarDrawer(displayMode: .automatic),
                prompt: String(localized: "Search projects", comment: "Projects list: placeholder of the search field.")
            )
            .trackSearch(query: state.query, resultCount: state.visibleRows.count, on: .projects)
            .toolbar { buildToolbar() }
            .task { await viewModel.load() }
            .sheet(item: $coordinator.editorMode) { mode in
                StackProjectEditorViewFactory.build(mode: mode) { saved in
                    coordinator.dismissEditor()
                    if let saved, case .create = mode {
                        homeCoordinator.navigateToProject(id: saved.id)
                    }
                }
            }
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !state.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.showsEmptyState {
            buildEmptyState()
        } else if state.showsNoResults {
            ContentUnavailableView.search(text: state.query.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            buildList()
        }
    }

    private func buildEmptyState() -> some View {
        StackEmptyStateView(
            systemImage: StackProjectCopy.systemImage,
            title: String(localized: "No Projects Yet", comment: "Projects list: empty state title."),
            message: String(localized: "Group the apps, Firebase projects and repositories of one product to find them all in one place.",
                            comment: "Projects list: empty state message."),
            actionTitle: String(localized: "Create Project", comment: "Projects list: empty state button that creates the first project.")
        ) {
            analytics.track(.buttonTap(.createProject, on: .projects))
            coordinator.presentCreate()
        }
        .accessibilityIdentifier("projects.createProject")
    }

    private func buildList() -> some View {
        List {
            ForEach(state.visibleRows) { row in
                buildRow(row)
            }
        }
        .listStyle(.insetGrouped)
        // On the List, not the row: the row's cell is reconfigured when the
        // swipe closes or the rows reload, which dismissed a row-anchored
        // dialog before "Delete Project" could be tapped. The pending project
        // lives in the view model, so a redraw can't drop it either.
        //
        // "Delete Project" gets the row the alert presented: SwiftUI resets
        // the binding (clearing `pendingDelete`) before the button's action
        // runs, so reading the view model's pending row there found nil.
        .stackConfirmationAlert(
            presenting: state.pendingDelete,
            confirmation: ProjectsListUiState.deleteConfirmation(for:),
            isPresented: Binding(
                get: { viewModel.uiState.pendingDelete != nil },
                set: { if !$0 { viewModel.cancelDelete() } }
            )
        ) { row in
            Task { await viewModel.confirmDelete(row) }
        }
    }

    private func buildRow(_ row: ProjectsListRow) -> some View {
        StackTrackedButton(.project, on: .projects) {
            homeCoordinator.navigateToProject(id: row.id)
        } label: {
            ProjectsListRowView(row: row)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("projects.row")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // No `.destructive` role: in a swipe action it makes the List
            // animate the row out at once, as if deleted, before the user
            // confirms. Red tint keeps the look.
            Button {
                viewModel.requestDelete(row)
            } label: {
                Label(String(localized: "Delete"), systemImage: "trash")
            }
            .tint(.red)
            .accessibilityIdentifier("projects.delete")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.add, on: .projects) {
                coordinator.presentCreate()
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(String(localized: "New Project", comment: "Projects: title of the sheet that creates a project."))
            .accessibilityIdentifier("projects.add")
        }
    }
}

// MARK: - Row

/// A project in the list: `{tile} {name / N items} [chips per store] ——— {chevron}`.
struct ProjectsListRowView: View {

    let row: ProjectsListRow

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: StackProjectCopy.systemImage, color: row.color?.color ?? StackProjectCopy.color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(row.name)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(StackProjectCopy.itemCount(row.itemCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !row.groups.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(row.groups) { group in
                            StackCountChip(iconName: group.kind.iconName, color: group.kind.color, count: group.count)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: Self.groupsAccessibilityLabel(row.groups)))
                }
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "App Store Connect: 1, Code: 2".
    static func groupsAccessibilityLabel(_ groups: [ProjectsListGroupCount]) -> String {
        groups
            .map { "\($0.kind.title): \($0.count)" }
            .formatted(.list(type: .and, width: .narrow))
    }
}
