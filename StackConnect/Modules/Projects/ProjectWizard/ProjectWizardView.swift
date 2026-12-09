import SwiftUI

// MARK: - Factory

@MainActor
struct ProjectWizardViewFactory {
    /// The new project wizard (`.create`) or its linking step alone
    /// (`.addLinks`), to present as a sheet. `group` prefills a new project
    /// from a group of the "apps without a project" card. `onFinish` gets the
    /// project's id once saved, `nil` when cancelled; it dismisses the wizard.
    static func build(
        mode: ProjectWizardMode,
        group: SuggestionGroup? = nil,
        onFinish: @escaping (UUID?) -> Void
    ) -> some View {
        ProjectWizardEntry(mode: mode, group: group, onFinish: onFinish)
    }
}

// MARK: - Entry

private struct ProjectWizardEntry: View {
    @StateObject private var coordinator: ProjectWizardCoordinator
    @StateObject private var viewModel: ProjectWizardViewModel

    init(mode: ProjectWizardMode, group: SuggestionGroup?, onFinish: @escaping (UUID?) -> Void) {
        _coordinator = StateObject(wrappedValue: ProjectWizardCoordinator(onFinish: onFinish))
        _viewModel = StateObject(wrappedValue: ProjectWizardViewModel(mode: mode, group: group))
    }

    var body: some View {
        ProjectWizardView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Same look as the account wizard: a progress bar, the step's title and
/// caption, and the step. The primary button is pinned under the form on
/// every step, so Continue never sits below a long list of apps.
/// Back and Cancel sit in the navigation bar.
struct ProjectWizardView<ViewModel: ProjectWizardViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: ProjectWizardCoordinator

    private var state: ProjectWizardUiState { viewModel.uiState }

    var body: some View {
        NavigationStack {
            buildStep()
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    buildPrimaryButtonBar()
                }
                .navigationTitle(state.headerTitle)
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden()
                .toolbar { buildToolbar() }
                .stackSearchable(
                    text: $viewModel.uiState.searchText,
                    prompt: String(localized: "Search apps and projects", comment: "Project wizard: search field prompt of the linking step."),
                    resultCount: state.filteredSections.reduce(0) { $0 + $1.candidates.count },
                    on: .projectWizardLinks,
                    isEnabled: state.step == .links
                )
        }
        // A half-made project must not go away with a stray swipe.
        .interactiveDismissDisabled()
        .task { await viewModel.load() }
        .onChange(of: state.finishedProjectId) { _, projectId in
            if let projectId { coordinator.finish(projectId: projectId) }
        }
    }

    // MARK: - Step

    private func buildStep() -> some View {
        Form {
            buildHeaderSection()
            switch state.step {
            case .identity: buildIdentity()
            case .links:    buildLinks()
            case .review:   buildReview()
            }
            if let error = state.errorMessage {
                AccountWizardErrorSection(message: error)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if state.steps.count > 1 {
                AccountWizardProgressHeader(progress: state.progress, label: state.stepLabel, tint: state.color.color)
            }
        }
        .disabled(state.isSaving)
        // A new step is a new screen (see `AccountWizardView.buildStep()`).
        .trackScreen(state.step.analyticsScreen)
        .id(state.step)
        .animation(.default, value: state.step)
    }

    private func buildHeaderSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(state.title)
                    .font(.title2)
                    .fontWeight(.bold)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(state.caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Clear of the row's rounded corners: the row still clips to
            // them, and with 4 pt the caption's last line lost its first
            // letter's left edge and descender ("para" read "ɒara").
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
            .listRowBackground(Color.clear)
        }
    }

    // MARK: Identity

    @ViewBuilder
    private func buildIdentity() -> some View {
        Section {
            HStack {
                Spacer()
                ProjectIconView(name: state.trimmedName, color: state.color, size: 72)
                Spacer()
            }
            .listRowBackground(Color.clear)
        }
        // The name first, right under the icon it fills: below "Start from"
        // (and its app row) it sat off-screen on a phone.
        ProjectIdentitySection(name: $viewModel.uiState.name, color: $viewModel.uiState.color)
        buildStartSection()
    }

    /// "Start from": an app (default, with the app row) or an empty project.
    @ViewBuilder
    private func buildStartSection() -> some View {
        if state.showsStartChoice {
            Section {
                ForEach(ProjectWizardStart.allCases, id: \.self) { start in
                    StackChoiceRow(title: start.title, icon: start.systemImage, isSelected: state.start == start) {
                        viewModel.setStart(start)
                    }
                    .accessibilityIdentifier("projectWizard.start.\(start)")
                }
                if state.start == .app {
                    NavigationLink {
                        ProjectWizardOriginPicker(viewModel: viewModel)
                    } label: {
                        buildOriginLabel()
                    }
                    .accessibilityIdentifier("projectWizard.origin")
                }
            } header: {
                Text(String(localized: "Start from", comment: "Project wizard: header of the choice between starting from an app or from an empty project."))
            } footer: {
                if state.start == .app {
                    Text(String(localized: "The same app in your other accounts, and the Firebase project that registers it, are suggested in the next step.", comment: "Project wizard: footer of the start choice when starting from an app."))
                }
            }
        }
    }

    @ViewBuilder
    private func buildOriginLabel() -> some View {
        if let candidate = state.originCandidate {
            HStack(spacing: 12) {
                ProjectItemIcon(service: candidate.item.service, iconURL: candidate.iconURL)
                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.title)
                        .foregroundStyle(.primary)
                    if let detail = candidate.detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(String(localized: "Choose an App", comment: "Project wizard: row that opens the list of store apps a project can start from."))
                .foregroundStyle(Color.accentColor)
        }
    }

    // MARK: Links

    @ViewBuilder
    private func buildLinks() -> some View {
        if !state.hasLoadedCandidates {
            Section {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            }
        } else if state.sections.isEmpty {
            Section {
                Text(String(localized: "Connect an App Store Connect, Google Play or Firebase account first: a project links items from your accounts.", comment: "Project wizard: linking step when there is no account."))
                    .foregroundStyle(.secondary)
            }
        } else if state.filteredSections.isEmpty {
            Section {
                Text(String(localized: "No results for \"\(state.searchText)\"", comment: "Project wizard: no item matches the search."))
                    .foregroundStyle(.secondary)
            }
        } else {
            if state.showsSuggestions {
                buildSuggestionsSection()
            }
            ForEach(state.filteredSections) { section in
                buildCandidateSection(section)
            }
        }
    }

    /// What `ProjectSuggestionEngine` found for the starting app, with why;
    /// exact matches start checked.
    private func buildSuggestionsSection() -> some View {
        Section {
            ForEach(state.suggestions) { suggestion in
                buildSuggestionRow(suggestion)
            }
            if state.isLoadingSuggestions {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "Looking for matches in Firebase…", comment: "Project wizard: the Firebase apps used to find suggestions are loading."))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Label(String(localized: "Suggested", comment: "Project wizard: header of the suggested items section."), systemImage: "sparkles")
        } footer: {
            Text(String(localized: "Exact matches are selected. Variants and similar names are not: check them first.", comment: "Project wizard: footer of the suggested items section."))
        }
    }

    private func buildSuggestionRow(_ suggestion: SuggestedLink) -> some View {
        let isLinked = state.alreadyLinked.contains(suggestion.item)
        return Button {
            viewModel.toggle(suggestion.item)
        } label: {
            StackSelectableRow(
                title: suggestion.title,
                subtitle: suggestion.detail,
                caption: suggestion.reasonCaption,
                isSelected: state.isSelected(suggestion.item),
                note: isLinked ? String(localized: "Already linked", comment: "Project wizard: an item the project already links.") : nil
            ) {
                ProjectItemIcon(service: suggestion.item.service, iconURL: suggestion.iconURL)
            }
        }
        .disabled(isLinked)
        .accessibilityIdentifier("projectWizard.suggestion")
    }

    private func buildCandidateSection(_ section: ProjectLinkCandidateSection) -> some View {
        Section {
            ForEach(section.candidates) { candidate in
                buildCandidateRow(candidate)
            }
            if section.isLoading {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
            } else if section.candidates.isEmpty && section.errorMessage == nil {
                Text(String(localized: "Nothing to link in this account yet.", comment: "Project wizard: an account section without items."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Label(section.title, systemImage: section.service.systemImage)
        } footer: {
            if let error = section.errorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    private func buildCandidateRow(_ candidate: ProjectLinkCandidate) -> some View {
        let isLinked = state.alreadyLinked.contains(candidate.item)
        return Button {
            viewModel.toggle(candidate.item)
        } label: {
            StackSelectableRow(
                title: candidate.title,
                subtitle: candidate.detail,
                isSelected: state.isSelected(candidate.item),
                note: isLinked ? String(localized: "Already linked", comment: "Project wizard: an item the project already links.") : nil
            ) {
                ProjectItemIcon(service: candidate.item.service, iconURL: candidate.iconURL)
            }
        }
        .disabled(isLinked)
        .accessibilityIdentifier("projectWizard.candidate")
    }

    // MARK: Review

    @ViewBuilder
    private func buildReview() -> some View {
        Section {
            HStack(spacing: 12) {
                ProjectIconView(name: state.trimmedName, color: state.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.trimmedName)
                        .font(.headline)
                    Text(ProjectCopy.itemsLinked(state.selection.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        if state.selection.isEmpty {
            Section {
                Text(String(localized: "No items linked yet. You can link them later from the project.", comment: "Project wizard: review step without items."))
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(state.selectedSections) { section in
                Section {
                    ForEach(section.candidates) { candidate in
                        HStack(spacing: 12) {
                            ProjectItemIcon(service: candidate.item.service, iconURL: candidate.iconURL)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.title)
                                if let detail = candidate.detail {
                                    Text(detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Label(section.title, systemImage: section.service.systemImage)
                }
            }
        }
    }

    // MARK: Primary button

    /// Continue / Create Project / Link N Items, full width on the bottom bar.
    private func buildPrimaryButtonBar() -> some View {
        StackActionBar {
            Button {
                Task { await viewModel.primaryAction() }
            } label: {
                StackBigButtonLabel(title: state.primaryTitle, isLoading: state.isSaving)
            }
            .buttonStyle(StackBigButtonStyle())
            .tint(state.color.color)
            .disabled(!state.canContinue)
            .accessibilityIdentifier("projectWizard.primaryButton")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if state.canGoBack {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    viewModel.goBack()
                } label: {
                    Label(String(localized: "Back"), systemImage: "chevron.backward")
                        .labelStyle(.titleAndIcon)
                }
            }
        }
        // Trailing, like the account wizard (iOS 26 puts `.cancellationAction`
        // next to Back).
        ToolbarItem(placement: .topBarTrailing) {
            Button(String(localized: "Cancel")) {
                coordinator.cancel()
            }
            .disabled(state.isSaving)
        }
    }
}

// MARK: - Identity section

/// The name field and the color picker of a project: the wizard's identity
/// step and Project services' "Name and Color".
struct ProjectIdentitySection: View {

    @Binding var name: String
    @Binding var color: ProjectColor
    var onSubmitName: (() -> Void)? = nil

    var body: some View {
        Section {
            TextField(String(localized: "Project Name", comment: "Projects: placeholder of the project name field."), text: $name)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onSubmit { onSubmitName?() }
                .accessibilityIdentifier("project.name")
            StackColorMenuPicker(
                title: String(localized: "Color", comment: "Projects: title of the project color picker."),
                items: ProjectColor.allCases,
                selection: $color,
                color: \.color,
                name: \.displayName
            )
        }
    }
}
