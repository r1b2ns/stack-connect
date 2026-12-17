import SwiftUI

// MARK: - Factory

@MainActor
struct ProjectMoveIntoGroupViewFactory {
    /// The "Move Existing Project…" sheet of one group. `makeViewModel` runs
    /// once, when the sheet appears; `onClose` runs once the projects moved
    /// (or the user cancelled).
    static func build(
        makeViewModel: @autoclosure @escaping () -> ProjectMoveIntoGroupViewModel,
        onClose: @escaping () -> Void
    ) -> some View {
        ProjectMoveIntoGroupEntry(makeViewModel: makeViewModel, onClose: onClose)
    }
}

// MARK: - Entry

private struct ProjectMoveIntoGroupEntry: View {
    @StateObject private var viewModel: ProjectMoveIntoGroupViewModel
    let onClose: () -> Void

    init(makeViewModel: @escaping () -> ProjectMoveIntoGroupViewModel, onClose: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        self.onClose = onClose
    }

    var body: some View {
        ProjectMoveIntoGroupSheet(viewModel: viewModel, onClose: onClose)
    }
}

// MARK: - View

/// A bottom sheet (medium / large): the projects outside the group, each
/// with where it is now, a checkmark per picked one, a search field, and
/// "Move" that brings the picked ones into the group.
struct ProjectMoveIntoGroupSheet<ViewModel: ProjectMoveIntoGroupViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onClose: () -> Void

    private var state: ProjectMoveIntoGroupUiState { viewModel.uiState }

    var body: some View {
        NavigationStack {
            buildContent()
                .navigationTitle(state.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { buildToolbar() }
                .stackSearchable(
                    text: $viewModel.uiState.query,
                    prompt: StackProjectGroupCopy.searchProjects,
                    resultCount: state.visibleCandidates.count,
                    on: .projectMoveIntoGroup
                )
        }
        .trackScreen(.projectMoveIntoGroup)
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
        if state.showsNoResults {
            ContentUnavailableView.search(text: StackSearch.normalized(state.query))
        } else {
            buildList()
        }
    }

    private func buildList() -> some View {
        List {
            Section {
                ForEach(state.visibleCandidates) { candidate in
                    buildCandidateRow(candidate)
                }
            } footer: {
                Text(StackProjectGroupCopy.moveIntoFooter)
            }
        }
        .listStyle(.insetGrouped)
        .disabled(state.isSaving)
    }

    private func buildCandidateRow(_ candidate: ProjectMoveIntoGroupCandidate) -> some View {
        let isSelected = state.selectedIds.contains(candidate.id)
        return StackTrackedButton(.select, on: .projectMoveIntoGroup) {
            viewModel.toggle(candidate.id)
        } label: {
            HStack(spacing: 12) {
                StackProjectIconView(tile: candidate.tile, size: 28)
                    .accessibilityHidden(true)
                StackChoiceRowLabel(title: candidate.name, subtitle: candidate.currentPlace, isSelected: isSelected)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("projects.moveIntoGroup.row")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(String(localized: "Cancel"), action: onClose)
                .accessibilityIdentifier("projects.moveIntoGroup.cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
            StackTrackedButton(.done, on: .projectMoveIntoGroup) {
                Task { await viewModel.moveSelected() }
            } label: {
                Text(StackProjectGroupCopy.move)
            }
            .disabled(!state.canMove)
            .accessibilityIdentifier("projects.moveIntoGroup.move")
        }
    }
}
