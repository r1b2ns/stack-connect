import SwiftUI

// MARK: - Factory

@MainActor
struct StackProjectItemPickerViewFactory {
    /// "Link Items", pushed in the project editor. The editor makes the view
    /// model (it owns the selection the picker edits).
    static func build(makeViewModel: @escaping () -> StackProjectItemPickerViewModel) -> some View {
        StackProjectItemPickerEntry(makeViewModel: makeViewModel)
    }
}

// MARK: - Entry

private struct StackProjectItemPickerEntry: View {
    @StateObject private var viewModel: StackProjectItemPickerViewModel

    init(makeViewModel: @escaping () -> StackProjectItemPickerViewModel) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
    }

    var body: some View {
        StackProjectItemPickerView(viewModel: viewModel)
    }
}

// MARK: - View

/// Every linkable item of every account, one section per account (App Store
/// Connect, Google Play, Firebase, then the code hosts), searchable, with a
/// checkmark per selected item.
struct StackProjectItemPickerView<ViewModel: StackProjectItemPickerViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: StackProjectItemPickerUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "Link Items", comment: "Projects: opens the picker of the apps, Firebase projects and repositories to link to a project."))
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(.projectItemPicker)
            .searchable(
                text: $viewModel.uiState.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search apps, projects and repositories", comment: "Projects: placeholder of the search field of the Link Items picker.")
            )
            .trackSearch(query: state.query, resultCount: state.visibleSections.reduce(0) { $0 + $1.candidates.count }, on: .projectItemPicker)
            .task { await viewModel.load() }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if !state.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.showsNoAccounts {
            ContentUnavailableView(
                String(localized: "No Accounts", comment: "Projects: the Link Items picker has no account to list items from."),
                systemImage: "person.crop.circle.badge.plus",
                description: Text("Add an account first: its apps, Firebase projects or repositories can then be linked.",
                                  comment: "Projects: the Link Items picker has no account to list items from.")
            )
        } else if state.showsNoResults {
            ContentUnavailableView.search(text: state.query.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            buildList()
        }
    }

    private func buildList() -> some View {
        List {
            ForEach(state.visibleSections) { section in
                Section {
                    buildSectionContent(section)
                } header: {
                    Label {
                        Text(verbatim: section.title)
                    } icon: {
                        Image(systemName: section.provider.iconName)
                            .foregroundStyle(section.provider.color)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func buildSectionContent(_ section: StackProjectCandidateSection) -> some View {
        switch section.state {
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("Loading…", comment: "Projects: a Firebase account's projects are loading in the Link Items picker.")
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button(String(localized: "Try Again")) {
                    Task { await viewModel.retry(accountId: section.account.id) }
                }
            }
        case .loaded:
            if section.candidates.isEmpty {
                Text(Self.emptyHint(for: section.provider))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(section.candidates) { candidate in
                    buildRow(candidate, provider: section.provider)
                }
            }
        }
    }

    private func buildRow(_ candidate: StackProjectCandidate, provider: ProviderType) -> some View {
        Button {
            viewModel.toggle(candidate.item)
        } label: {
            StackSelectableRow(
                title: candidate.title,
                subtitle: candidate.detail == candidate.title ? nil : candidate.detail,
                isSelected: state.isSelected(candidate.item)
            ) {
                StackProjectItemIcon(provider: provider, iconURL: candidate.iconURL, size: 32)
            }
        }
        .accessibilityIdentifier("projectPicker.item")
        .accessibilityAddTraits(state.isSelected(candidate.item) ? .isSelected : [])
    }

    /// Nothing cached for the account yet: how to get its items.
    static func emptyHint(for provider: ProviderType) -> String {
        switch provider {
        case .apple, .googlePlay:
            return String(localized: "No apps saved for this account yet. Open it once from Accounts to load its apps.",
                          comment: "Projects: Link Items picker, an App Store Connect or Google Play account without a saved app list.")
        case .firebase:
            return String(localized: "No Firebase projects found for this account.",
                          comment: "Projects: Link Items picker, a Firebase account without projects.")
        case .github, .gitlab, .azureDevOps:
            return String(localized: "No repositories saved for this account yet. Open it once from Accounts to load its repositories.",
                          comment: "Projects: Link Items picker, a code host account without a saved repository list.")
        }
    }
}
