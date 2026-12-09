import SwiftUI

/// The store app a new project starts from, pushed from the wizard's
/// identity step: the App Store and Google Play apps by account, searchable.
/// Picking one goes back to the identity step.
struct ProjectWizardOriginPicker<ViewModel: ProjectWizardViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.dismiss) private var dismiss

    private var state: ProjectWizardUiState { viewModel.uiState }

    var body: some View {
        List {
            if state.filteredOriginSections.isEmpty {
                Text(String(localized: "No results for \"\(state.originSearchText)\"", comment: "Project wizard: no item matches the search."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.filteredOriginSections) { section in
                    buildSection(section)
                }
            }
        }
        .navigationTitle(String(localized: "Choose an App", comment: "Project wizard: row that opens the list of store apps a project can start from."))
        .navigationBarTitleDisplayMode(.inline)
        .stackSearchable(
            text: $viewModel.uiState.originSearchText,
            prompt: String(localized: "Search apps"),
            resultCount: state.filteredOriginSections.reduce(0) { $0 + $1.candidates.count },
            on: .projectWizardOrigin
        )
        .trackScreen(.projectWizardOrigin)
    }

    private func buildSection(_ section: ProjectLinkCandidateSection) -> some View {
        Section {
            ForEach(section.candidates) { candidate in
                buildRow(candidate)
            }
        } header: {
            Label(section.title, systemImage: section.service.systemImage)
        }
    }

    private func buildRow(_ candidate: ProjectLinkCandidate) -> some View {
        Button {
            Task { await viewModel.selectOrigin(candidate.item) }
            dismiss()
        } label: {
            StackSelectableRow(
                title: candidate.title,
                subtitle: candidate.detail,
                isSelected: state.origin == candidate.item
            ) {
                ProjectItemIcon(service: candidate.item.service, iconURL: candidate.iconURL)
            }
        }
        .accessibilityIdentifier("projectWizard.originCandidate")
    }
}
