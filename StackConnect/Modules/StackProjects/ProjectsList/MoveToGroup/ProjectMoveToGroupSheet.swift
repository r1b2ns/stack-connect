import SwiftUI

// MARK: - Factory

@MainActor
struct ProjectMoveToGroupViewFactory {
    /// The "Move to Group" sheet of one project. `makeViewModel` runs once,
    /// when the sheet appears; `onClose` runs once the project moved (or the
    /// user cancelled).
    static func build(
        makeViewModel: @autoclosure @escaping () -> ProjectMoveToGroupViewModel,
        onClose: @escaping () -> Void
    ) -> some View {
        ProjectMoveToGroupEntry(makeViewModel: makeViewModel, onClose: onClose)
    }
}

// MARK: - Entry

private struct ProjectMoveToGroupEntry: View {
    @StateObject private var viewModel: ProjectMoveToGroupViewModel
    let onClose: () -> Void

    init(makeViewModel: @escaping () -> ProjectMoveToGroupViewModel, onClose: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        self.onClose = onClose
    }

    var body: some View {
        ProjectMoveToGroupSheet(viewModel: viewModel, onClose: onClose)
    }
}

// MARK: - View

/// A bottom sheet (medium / large): No Group and the groups (the project's
/// current place checked), a search field, "+" for a new group, and an empty
/// state that creates the first one.
struct ProjectMoveToGroupSheet<ViewModel: ProjectMoveToGroupViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onClose: () -> Void

    @Environment(\.analytics) private var analytics

    private var state: ProjectMoveToGroupUiState { viewModel.uiState }

    var body: some View {
        NavigationStack {
            buildContent()
                .navigationTitle(StackProjectGroupCopy.moveToGroup)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { buildToolbar() }
                .stackSearchable(
                    text: $viewModel.uiState.query,
                    prompt: StackProjectGroupCopy.searchGroups,
                    resultCount: state.visibleChoices.count,
                    on: .projectMoveToGroup,
                    isEnabled: state.allowsSearch
                )
                .stackNameEntryAlert(
                    presenting: state.newGroupPrompt,
                    prompt: { $0 },
                    isPresented: Binding(
                        get: { viewModel.uiState.isNamingGroup },
                        set: { if !$0 { viewModel.cancelNewGroup() } }
                    ),
                    transform: StackProject.cappedName
                ) { _, name in
                    Task { await viewModel.createGroup(named: name) }
                }
        }
        .trackScreen(.projectMoveToGroup)
        .task { await viewModel.load() }
        .onChange(of: state.isFinished) { _, isFinished in
            if isFinished { onClose() }
        }
        .toast(message: $viewModel.uiState.toastMessage)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if state.showsEmptyState {
            buildEmptyState()
        } else if state.showsNoResults {
            ContentUnavailableView.search(text: StackSearch.normalized(state.query))
        } else {
            buildList()
        }
    }

    private func buildEmptyState() -> some View {
        StackEmptyStateView(
            systemImage: "folder.badge.plus",
            title: StackProjectGroupCopy.noGroupsTitle,
            message: StackProjectGroupCopy.noGroupsMessage,
            actionTitle: StackProjectGroupCopy.createGroup,
            identifier: "projects.moveToGroup.empty",
            buttonIdentifier: "projects.moveToGroup.createGroup"
        ) {
            analytics.track(.buttonTap(.create, on: .projectMoveToGroup))
            viewModel.requestNewGroup()
        }
    }

    private func buildList() -> some View {
        List {
            Section {
                ForEach(state.visibleChoices) { choice in
                    buildChoiceRow(choice)
                }
            } header: {
                Text(verbatim: state.projectName)
            }
        }
        .listStyle(.insetGrouped)
        .disabled(state.isSaving)
    }

    private func buildChoiceRow(_ choice: ProjectMoveToGroupChoice) -> some View {
        StackTrackedButton(.select, on: .projectMoveToGroup) {
            Task { await viewModel.select(choice.groupId) }
        } label: {
            StackChoiceRowLabel(title: choice.title, icon: choice.groupId == nil ? "tray" : "folder",
                                isSelected: choice.isCurrent)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(choice.isCurrent ? .isSelected : [])
        .accessibilityIdentifier("projects.moveToGroup.row")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(String(localized: "Cancel"), action: onClose)
                .accessibilityIdentifier("projects.moveToGroup.cancel")
        }
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.create, on: .projectMoveToGroup) {
                viewModel.requestNewGroup()
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(StackProjectGroupCopy.newGroup)
            .accessibilityIdentifier("projects.moveToGroup.newGroup")
            .disabled(state.isSaving)
        }
    }
}
