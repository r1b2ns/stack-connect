import SwiftUI
import TipKit

// MARK: - Factory

@MainActor
struct ProjectsListViewFactory {
    /// The projects list: Home's Projects card and the
    /// split view's Projects item.
    static func build() -> some View {
        ProjectsListEntry()
    }

    /// The projects list as the root of the compact Projects tab: its own `NavigationStack`, driven by `coordinator`
    /// (owned by `RootTabCoordinator`), so a project, the accounts list and
    /// every screen reached from them push on this tab's stack. No Accounts
    /// card: the Home shows it while the tab exists.
    static func buildTabRoot(coordinator: HomeCoordinator) -> some View {
        ProjectsTabRoot(coordinator: coordinator)
    }
}

// MARK: - Entry

private struct ProjectsListEntry: View {
    @StateObject private var coordinator = ProjectsListCoordinator()
    @StateObject private var viewModel: ProjectsListViewModel

    /// `isTabRoot`: the Projects tab's root (no Accounts card).
    init(isTabRoot: Bool = false) {
        _viewModel = StateObject(wrappedValue: ProjectsListViewModel(isTabRoot: isTabRoot))
    }

    var body: some View {
        ProjectsListView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - Tab Root

private struct ProjectsTabRoot: View {
    @ObservedObject var coordinator: HomeCoordinator

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            ProjectsListEntry(isTabRoot: true)
                .homeNavigationDestinations()
        }
        .pushSubscriptionGate(coordinator)
        .environmentObject(coordinator)
    }
}

// MARK: - View

/// The Accounts card, then every project, searchable under the large title;
/// "+" creates one, swipe deletes (after a confirmation), a row opens the
/// project. As the Projects tab's root (`uiState.isTabRoot`) there is no
/// Accounts card.
struct ProjectsListView<ViewModel: ProjectsListViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: ProjectsListCoordinator
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.analytics) private var analytics

    private let rowActionsTip = ProjectsRowActionsTip()

    private var state: ProjectsListUiState { viewModel.uiState }

    /// No swipe on a Mac: the app lists skip their swipe tip there too.
    private var isRunningOnMac: Bool {
        ProcessInfo.processInfo.isiOSAppOnMac
    }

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
            .task {
                await viewModel.load()
                viewModel.presentIntroIfNeeded()
            }
            .sheet(isPresented: introBinding, onDismiss: introDidDismiss) {
                ProjectsIntroSheet(
                    intro: state.intro,
                    primaryButton: state.introPrimaryButton,
                    onSelectPage: { page in withAnimation { viewModel.showIntroPage(page) } },
                    onPrimary: { withAnimation { viewModel.introPrimaryAction() } },
                    onSkip: { viewModel.skipIntro() }
                )
            }
            .sheet(item: $coordinator.editorMode) { mode in
                StackProjectEditorViewFactory.build(mode: mode) { saved in
                    coordinator.dismissEditor()
                    if let saved, mode.isCreate {
                        homeCoordinator.navigateToProject(id: saved.id)
                    }
                }
            }
            .sheet(item: $coordinator.movingRow) { row in
                ProjectMoveToGroupViewFactory.build(makeViewModel: viewModel.makeMoveToGroupViewModel(for: row)) {
                    coordinator.dismissMove()
                }
            }
            .sheet(item: $coordinator.movingIntoGroup) { group in
                ProjectMoveIntoGroupViewFactory.build(makeViewModel: viewModel.makeMoveIntoGroupViewModel(for: group)) {
                    coordinator.dismissMoveExisting()
                }
            }
            .sheet(isPresented: $coordinator.isReorderingGroups) {
                ProjectsListGroupReorderSheet(groups: state.projectGroups) { orderedIds in
                    coordinator.dismissReorderGroups()
                    Task { await viewModel.moveGroups(orderedIds: orderedIds) }
                } onCancel: {
                    coordinator.dismissReorderGroups()
                }
            }
            .stackNameEntryAlert(
                presenting: coordinator.groupNamePrompt,
                prompt: \.prompt,
                isPresented: Binding(
                    get: { coordinator.groupNamePrompt != nil },
                    set: { if !$0 { coordinator.dismissGroupNamePrompt() } }
                ),
                transform: StackProject.cappedName
            ) { prompt, name in
                coordinator.dismissGroupNamePrompt()
                Task { await saveGroupName(name, for: prompt) }
            }
            .toast(message: $viewModel.uiState.toastMessage)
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
    /// "Create First Project" the editor opens, as the empty state's "Create
    /// Project" does.
    private func introDidDismiss() {
        guard viewModel.introDidDismiss() == .createProject else { return }
        coordinator.presentCreate()
    }

    private func saveGroupName(_ name: String, for prompt: ProjectsListGroupNamePrompt) async {
        switch prompt {
        case .create(let row):
            await viewModel.createGroup(named: name, moving: row)
        case .rename(let group):
            await viewModel.renameGroup(group, to: name)
        }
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

    /// No project yet: the Accounts card stays at the top, the "Create
    /// Project" empty state fills the rest of the screen under it.
    private func buildEmptyState() -> some View {
        List {
            buildAccountsSection()
            Section {
                buildCreateProjectEmptyState()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func buildCreateProjectEmptyState() -> some View {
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
            buildAccountsSection()
            buildRowActionsTip()
            ForEach(state.sections) { section in
                buildSection(section)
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
        // On the List for the same reasons as the project's confirmation.
        .stackConfirmationAlert(
            presenting: state.pendingGroupDelete,
            confirmation: ProjectsListUiState.deleteGroupConfirmation(for:),
            isPresented: Binding(
                get: { viewModel.uiState.pendingGroupDelete != nil },
                set: { if !$0 { viewModel.cancelDeleteGroup() } }
            )
        ) { group in
            Task { await viewModel.confirmDeleteGroup(group) }
        }
    }

    // MARK: - Accounts

    /// The Accounts card (Summary style, the one Settings shows): opens the
    /// unified accounts list, every store grouped and searchable. First
    /// section, above the projects; hidden while searching and as the
    /// Projects tab's root (the Home shows it then).
    @ViewBuilder
    private func buildAccountsSection() -> some View {
        if state.showsAccountsCard {
            Section {
                StackTrackedButton(.accounts, on: .projects) {
                    homeCoordinator.navigateToAccountsList()
                } label: {
                    StackAccountsSummaryView(summary: state.accountsSummary)
                }
                .foregroundStyle(.primary)
                // UI tests: opens the accounts list.
                .accessibilityIdentifier("projects.accounts")
            }
        }
    }

    // MARK: - Tip

    /// "Move or Delete Projects": swipe or press and hold a row. Above the
    /// projects, as the app lists' swipe tip; closed with its "×" or gone
    /// once a row action is used (`viewModel.rowActionUsed()`).
    @ViewBuilder
    private func buildRowActionsTip() -> some View {
        if state.showsRowActionsTip && !isRunningOnMac {
            TipView(rowActionsTip)
                .listRowBackground(Color(.secondarySystemGroupedBackground))
                .padding(.zero)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .accessibilityIdentifier("projects.tip.rowActions")
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func buildSection(_ section: ProjectsListSection) -> some View {
        if let title = section.title {
            Section {
                buildSectionRows(section)
            } header: {
                buildSectionHeader(section, title: title)
            }
        } else {
            Section {
                buildSectionRows(section)
            }
        }
    }

    @ViewBuilder
    private func buildSectionRows(_ section: ProjectsListSection) -> some View {
        if section.rows.isEmpty, let group = state.projectGroups.first(where: { $0.id == section.groupId }) {
            buildEmptyGroupRow(group)
        }
        ForEach(section.rows) { row in
            buildRow(row)
        }
    }

    /// An empty group: "No projects in this group" and "Add Project", which
    /// creates a project in the group, or (projects exist elsewhere) offers
    /// that or moving existing ones into it.
    @ViewBuilder
    private func buildEmptyGroupRow(_ group: StackProjectGroup) -> some View {
        let identifier = "projects.group.\(group.id.uuidString).addProject"
        Group {
            switch state.addToGroupOptions(for: group.id) {
            case .newProject:
                StackPlaceholderRow(
                    message: StackProjectGroupCopy.emptyGroup,
                    actionTitle: StackProjectGroupCopy.addProject,
                    systemImage: "plus",
                    actionIdentifier: identifier,
                    action: {
                        analytics.track(.buttonTap(.createProject, on: .projects))
                        coordinator.presentCreate(inGroup: group.id)
                    }
                )
            case .newOrMoveExisting:
                StackPlaceholderRow(
                    message: StackProjectGroupCopy.emptyGroup,
                    actionTitle: StackProjectGroupCopy.addProject,
                    systemImage: "plus",
                    actionIdentifier: identifier,
                    menu: { buildAddToGroupMenu(group) }
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projects.group.empty")
    }

    @ViewBuilder
    private func buildAddToGroupMenu(_ group: StackProjectGroup) -> some View {
        StackTrackedButton(.createProject, on: .projects) {
            coordinator.presentCreate(inGroup: group.id)
        } label: {
            Label(StackProjectGroupCopy.newProject, systemImage: StackProjectCopy.systemImage)
        }
        .accessibilityIdentifier("projects.group.\(group.id.uuidString).newProject")
        StackTrackedButton(.moveExistingProjects, on: .projects) {
            coordinator.presentMoveExisting(into: group)
        } label: {
            Label(StackProjectGroupCopy.moveExistingProject, systemImage: "folder")
        }
        .accessibilityIdentifier("projects.group.\(group.id.uuidString).moveExisting")
    }

    @ViewBuilder
    private func buildSectionHeader(_ section: ProjectsListSection, title: String) -> some View {
        if let group = state.projectGroups.first(where: { $0.id == section.groupId }) {
            StackMenuSectionHeader(
                title: title,
                menuAccessibilityLabel: StackProjectGroupCopy.groupOptions,
                headerIdentifier: "projects.group.header",
                menuIdentifier: "projects.group.menu"
            ) {
                StackTrackedButton(.edit, on: .projects) {
                    coordinator.presentRename(group)
                } label: {
                    Label(StackProjectGroupCopy.renameEllipsis, systemImage: "pencil")
                }
                .accessibilityIdentifier("projects.group.rename")
                StackTrackedButton(.delete, on: .projects, role: .destructive) {
                    viewModel.requestDeleteGroup(group)
                } label: {
                    Label(StackProjectGroupCopy.deleteGroup, systemImage: "trash")
                }
                .accessibilityIdentifier("projects.group.delete")
            }
        } else {
            Text(title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("projects.group.header")
        }
    }

    /// A project: tap opens it; swipe left or press and hold offers the
    /// same "Delete" and "Move" (VoiceOver lists the swipe actions as custom
    /// actions, and the menu under "Show Context Menu").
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
                deleteFromRowAction(row)
            } label: {
                buildDeleteLabel()
            }
            .tint(.red)
            .accessibilityIdentifier("projects.delete")

            Button {
                moveFromRowAction(row)
            } label: {
                buildMoveLabel()
            }
            .tint(.indigo)
            .accessibilityIdentifier("projects.move")
        }
        // Press and hold: the floating menu, as on Now's board. The lifted
        // preview is a rounded card around the row, padded out to the cell's
        // margins (the label alone sits inside them, so a shape on its own
        // bounds clipped the icon and the chevron).
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16, style: .continuous).inset(by: -12))
        .contextMenu {
            Button {
                moveFromRowAction(row)
            } label: {
                buildMoveLabel()
            }
            .accessibilityIdentifier("projects.menu.move")
            // Destructive in the menu (red), unlike the swipe: the menu
            // closes before the confirmation, nothing animates the row out.
            Button(role: .destructive) {
                deleteFromRowAction(row)
            } label: {
                buildDeleteLabel()
            }
            .accessibilityIdentifier("projects.menu.delete")
        }
    }

    /// "Move", the row's swipe action and menu item.
    private func buildMoveLabel() -> some View {
        Label(StackProjectGroupCopy.move, systemImage: "folder")
    }

    /// "Delete", the row's swipe action and menu item.
    private func buildDeleteLabel() -> some View {
        Label(String(localized: "Delete"), systemImage: "trash")
    }

    /// A row's "Move" (swipe or menu): the Move to Group sheet.
    private func moveFromRowAction(_ row: ProjectsListRow) {
        viewModel.rowActionUsed()
        coordinator.presentMove(row)
    }

    /// A row's "Delete" (swipe or menu): the confirmation first.
    private func deleteFromRowAction(_ row: ProjectsListRow) {
        viewModel.rowActionUsed()
        viewModel.requestDelete(row)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Menu {
                StackTrackedButton(.add, on: .projects) {
                    coordinator.presentCreate()
                } label: {
                    Label(StackProjectGroupCopy.newProject, systemImage: StackProjectCopy.systemImage)
                }
                .accessibilityIdentifier("projects.newProject")
                StackTrackedButton(.create, on: .projects) {
                    coordinator.presentNewGroup()
                } label: {
                    Label(StackProjectGroupCopy.newGroup, systemImage: "folder.badge.plus")
                }
                .accessibilityIdentifier("projects.newGroup")
                if state.projectGroups.count >= 2 {
                    Button {
                        coordinator.presentReorderGroups()
                    } label: {
                        Label(StackProjectGroupCopy.reorderGroups, systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityIdentifier("projects.reorderGroups")
                }
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(StackProjectGroupCopy.addMenu)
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
            StackProjectIconView(tile: row.tile)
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
