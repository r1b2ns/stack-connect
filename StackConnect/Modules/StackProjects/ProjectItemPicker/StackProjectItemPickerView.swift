import SwiftUI

// MARK: - Factory

/// How the picker is shown: its leading button and how it closes.
enum StackProjectItemPickerPresentation {
    /// Pushed in the project editor's stack: a Back button (pops).
    case pushed
    /// The root of its own sheet (the project screen's "Link Items"): a
    /// Cancel button (dismisses the sheet).
    case modal
}

@MainActor
struct StackProjectItemPickerViewFactory {
    /// "Link Items", pushed in the project editor. The editor makes the view
    /// model (its Done hands the selection to the editor's draft).
    static func build(makeViewModel: @escaping () -> StackProjectItemPickerViewModel) -> some View {
        StackProjectItemPickerEntry(presentation: .pushed, makeViewModel: makeViewModel)
    }

    /// "Link Items" as a sheet of its own (from the project screen); its
    /// Done saves the selection to the project.
    static func buildModal(makeViewModel: @escaping () -> StackProjectItemPickerViewModel) -> some View {
        NavigationStack {
            StackProjectItemPickerEntry(presentation: .modal, makeViewModel: makeViewModel)
        }
        .stackFormSheet()
    }
}

// MARK: - Entry

private struct StackProjectItemPickerEntry: View {
    @StateObject private var coordinator = StackProjectItemPickerCoordinator()
    @StateObject private var viewModel: StackProjectItemPickerViewModel
    let presentation: StackProjectItemPickerPresentation

    init(presentation: StackProjectItemPickerPresentation, makeViewModel: @escaping () -> StackProjectItemPickerViewModel) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        self.presentation = presentation
    }

    var body: some View {
        StackProjectItemPickerView(viewModel: viewModel, presentation: presentation)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Every linkable item of every account, one section per account (App Store
/// Connect, Google Play, Firebase, then the code hosts), searchable, with a
/// checkmark per selected item. Selection changes apply only on Done; Back
/// (or Cancel) drops them, asking first when there are any.
struct StackProjectItemPickerView<ViewModel: StackProjectItemPickerViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    var presentation: StackProjectItemPickerPresentation = .pushed
    @EnvironmentObject private var coordinator: StackProjectItemPickerCoordinator
    @Environment(\.dismiss) private var dismiss

    private var state: StackProjectItemPickerUiState { viewModel.uiState }

    var body: some View {
        buildContent()
            .navigationTitle(String(localized: "Link Items", comment: "Projects: opens the picker of the apps, Firebase projects and repositories to link to a project."))
            .navigationBarTitleDisplayMode(.inline)
            // The custom Back asks before dropping changes; hiding the system
            // one also turns off the swipe-back gesture, which can't ask.
            .navigationBarBackButtonHidden(presentation == .pushed)
            .interactiveDismissDisabled(state.hasChanges)
            .toolbar { buildToolbar() }
            .alert(
                String(localized: "Discard Changes?", comment: "Projects: title of the alert when leaving the Link Items picker with selection changes not applied with Done."),
                isPresented: Binding(
                    get: { viewModel.uiState.isConfirmingDiscard },
                    // SwiftUI writes `false` here before the tapped button's
                    // action runs: only close the alert. Each button says
                    // what it did (Keep Editing is tracked by its own action,
                    // not by this reset, which also follows Discard).
                    set: { if !$0 && viewModel.uiState.isConfirmingDiscard { viewModel.uiState.isConfirmingDiscard = false } }
                )
            ) {
                Button(String(localized: "projectPicker.discard", defaultValue: "Discard",
                              comment: "Projects: alert button that leaves the Link Items picker without applying the selection changes."),
                       role: .destructive) {
                    viewModel.discardChanges()
                    dismiss()
                }
                .accessibilityIdentifier("projectPicker.discard")
                Button(String(localized: "Keep Editing", comment: "Projects: alert button that stays in the Link Items picker with the selection changes."),
                       role: .cancel) {
                    viewModel.keepEditing()
                }
                .accessibilityIdentifier("projectPicker.keepEditing")
            } message: {
                Text("Your selection will be lost.", comment: "Projects: message of the alert when leaving the Link Items picker with selection changes not applied with Done.")
            }
            .trackScreen(.projectItemPicker)
            .searchable(
                text: $viewModel.uiState.query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search apps, projects and repositories", comment: "Projects: placeholder of the search field of the Link Items picker.")
            )
            .trackSearch(query: state.query, resultCount: state.visibleSections.reduce(0) { $0 + $1.candidates.count }, on: .projectItemPicker)
            .task { await viewModel.load() }
            // The view model reloads its sections on `.accountsDidChange`
            // (the wizard posts it when it saves an account).
            .fullScreenCover(item: $coordinator.wizardEntry) { entry in
                AccountWizardViewFactory.build(entry: entry, source: .projects) {
                    coordinator.dismissWizard()
                }
            }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        switch presentation {
        case .pushed:
            ToolbarItem(placement: .navigationBarLeading) {
                Button {
                    leave()
                } label: {
                    // The system Back's look: chevron and title.
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.backward")
                            .fontWeight(.semibold)
                        Text("Back")
                    }
                }
                .accessibilityIdentifier("projectPicker.back")
            }
        case .modal:
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel")) {
                    leave()
                }
                .accessibilityIdentifier("projectPicker.cancel")
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(String(localized: "Done")) {
                viewModel.done()
                dismiss()
            }
            .fontWeight(.semibold)
            .accessibilityIdentifier("projectPicker.done")
        }
    }

    /// Back / Cancel: closes at once without changes, asks otherwise.
    private func leave() {
        if viewModel.requestLeave() {
            dismiss()
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !state.hasLoaded {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if state.showsNoAccounts {
            ContentUnavailableView {
                Label(String(localized: "No Accounts", comment: "Projects: the Link Items picker has no account to list items from."),
                      systemImage: "person.crop.circle.badge.plus")
            } description: {
                Text("Add an account first: its apps, Firebase projects or repositories can then be linked.",
                     comment: "Projects: the Link Items picker has no account to list items from.")
            } actions: {
                StackTrackedButton(.addAccount, on: .projectItemPicker) {
                    coordinator.presentAddAccount()
                } label: {
                    Text("Add Account")
                }
                .accessibilityIdentifier("projectPicker.addAccount")
            }
        } else if state.showsNoResults {
            ContentUnavailableView.search(text: state.query.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            buildList()
        }
    }

    private func buildList() -> some View {
        List {
            if state.showsAddAccountRow {
                buildAddAccountSection()
            }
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

    /// "Add Account" right under the search field, as on top of the
    /// accounts list: the wizard opens over the picker, and the new
    /// account's section shows here once it is saved.
    private func buildAddAccountSection() -> some View {
        Section {
            StackTrackedButton(.addAccount, on: .projectItemPicker) {
                coordinator.presentAddAccount()
            } label: {
                StackListRow(icon: "plus", iconColor: .blue, title: String(localized: "Add Account"))
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("projectPicker.addAccount")
        }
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
                isSelected: state.isSelected(candidate.item),
                isPrivate: candidate.isPrivateRepository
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
