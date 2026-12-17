import SwiftUI

// MARK: - Factory

@MainActor
struct GrowthFlagsViewFactory {
    static func build(project: GrowthProject, account: AccountModel) -> some View {
        GrowthFlagsEntry(project: project, account: account)
    }
}

// MARK: - Entry

private struct GrowthFlagsEntry: View {
    @StateObject private var viewModel: GrowthFlagsViewModel

    init(project: GrowthProject, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: GrowthFlagsViewModel(project: project, account: account, screen: .growthFlags))
    }

    var body: some View {
        GrowthFlagsView(viewModel: viewModel)
    }
}

// MARK: - View

struct GrowthFlagsView<ViewModel: GrowthFlagsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        buildContent()
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search flags", comment: "Growth flags: search field prompt.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: viewModel.uiState.searchQuery, resultCount: viewModel.uiState.filteredFlags.count, on: .growthFlags)
            .toolbar { buildToolbar() }
            .googleAccessPrompt(viewModel.uiState.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .navigationTitle(GrowthMenuSection.flags.title)
            .trackScreen(.growthFlags)
            .navigationBarTitleDisplayMode(.inline)
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .sheet(item: $viewModel.uiState.selectedFlag) { flag in
                GrowthFlagDetailView(
                    model: GrowthFlagDetailModel(flag: flag, document: viewModel.uiState.document),
                    canEdit: viewModel.uiState.canEdit,
                    makeEditor: { makeEditViewModel(for: .edit(flag), traits: $0) },
                    traits: viewModel.uiState.traits,
                    onSave: { viewModel.saveFlag($0, replacing: flag.key) },
                    onDelete: { viewModel.deleteFlag(key: flag.key) }
                )
            }
            .sheet(item: $viewModel.uiState.flagEditor) { target in
                if let traits = viewModel.uiState.traits {
                    NavigationStack {
                        GrowthFlagEditEntry(
                            makeViewModel: { makeEditViewModel(for: target, traits: traits) },
                            onSave: { flag in
                                viewModel.saveFlag(flag, replacing: nil)
                                viewModel.uiState.flagEditor = nil
                            },
                            onCancel: { viewModel.uiState.flagEditor = nil }
                        )
                    }
                }
            }
            .toast(isPresented: $viewModel.uiState.showSyncToast, message: String(localized: "Syncing..."))
            .toast(message: $viewModel.uiState.toastMessage)
    }

    private func makeEditViewModel(for target: GrowthFlagEditorTarget, traits: GrowthFlagsTraits) -> GrowthFlagEditViewModel {
        let state = viewModel.uiState
        let taken = Set(state.document.flags.map(\.key))
        switch target {
        case .create:
            return GrowthFlagEditViewModel(flag: state.newFlag, isNew: true, traits: traits, audiences: state.document.audiences, takenKeys: taken)
        case .edit(let flag):
            return GrowthFlagEditViewModel(flag: flag, isNew: false, traits: traits, audiences: state.document.audiences, takenKeys: taken)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.uiState.error {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: .growthFlags) {
                    Task { await viewModel.load() }
                }
            }
        } else {
            buildList()
        }
    }

    private func buildList() -> some View {
        List {
            GrowthUnpublishedSection(state: viewModel.uiState)
            buildFlagsSection()
            GrowthRevisionSection(revision: viewModel.uiState.document.revision)
        }
    }

    @ViewBuilder
    private func buildFlagsSection() -> some View {
        Section {
            if viewModel.uiState.filteredFlags.isEmpty {
                Text(viewModel.uiState.searchQuery.isEmpty
                     ? String(localized: "No flags yet", comment: "Growth flags: the project has no flag.")
                     : String(localized: "No results for \"\(viewModel.uiState.searchQuery)\""))
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            } else {
                ForEach(viewModel.uiState.filteredFlags) { flag in
                    StackTrackedButton(.flag, on: .growthFlags) {
                        viewModel.uiState.selectedFlag = flag
                    } label: {
                        buildFlagRow(flag)
                    }
                    .foregroundStyle(.primary)
                    .swipeActions(edge: .leading) {
                        buildFavoriteButton(flag)
                    }
                    .swipeActions(edge: .trailing) {
                        if viewModel.uiState.canEdit {
                            StackTrackedButton(.delete, on: .growthFlags, role: .destructive) {
                                viewModel.deleteFlag(key: flag.key)
                            } label: {
                                Label(String(localized: "Delete"), systemImage: "trash")
                            }
                        }
                    }
                }
            }
        } header: {
            HStack {
                Text(GrowthMenuSection.flags.title)
                Spacer()
                Text("\(viewModel.uiState.filteredFlags.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func buildFlagRow(_ flag: GrowthFlag) -> some View {
        HStack(spacing: 12) {
            Image(systemName: flag.valueType.iconName)
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(flag.valueType.color)
                .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(flag.key)
                        .font(.body)
                        .fontWeight(.medium)
                    if viewModel.uiState.favoriteFlagIds.contains(flag.id) {
                        Image(systemName: StackPinAction.pinnedSystemImage)
                            .font(.caption2)
                            .foregroundStyle(StackPinAction.tint)
                            .accessibilityLabel(StackPinAction.pinnedTitle)
                    }
                }

                HStack(spacing: 4) {
                    Text(flag.displayValue)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !flag.rules.isEmpty {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(String(localized: "\(flag.rules.count) audiences", comment: "Growth flag row: number of audiences with their own value."))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                if let description = flag.description, !description.isEmpty {
                    Text(description)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    private func buildFavoriteButton(_ flag: GrowthFlag) -> some View {
        let isFavorite = viewModel.uiState.favoriteFlagIds.contains(flag.id)
        return StackTrackedButton(.favorite, on: .growthFlags) {
            Task { await viewModel.toggleFavorite(flag) }
        } label: {
            Label(StackPinAction.title(isPinned: isFavorite),
                  systemImage: StackPinAction.actionSystemImage(isPinned: isFavorite))
        }
        .tint(StackPinAction.tint)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.add, on: .growthFlags) {
                viewModel.uiState.flagEditor = .create
            } label: {
                Image(systemName: "plus")
            }
            .disabled(!viewModel.uiState.canEdit)
            .accessibilityLabel(String(localized: "New Flag", comment: "Growth flags: toolbar button that creates a flag."))
        }

        ToolbarItem(placement: .secondaryAction) {
            GrowthPublishButton(isPublishing: viewModel.uiState.isPublishing) {
                Task { await viewModel.publish() }
            }
            .disabled(!viewModel.uiState.canPublish)
        }
    }
}

// MARK: - Shared sections

/// The publish button of the Flags and Audiences toolbars (tracked by the
/// ViewModel, with the outcome).
struct GrowthPublishButton: View {
    let isPublishing: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if isPublishing {
                ProgressView()
                    .scaleEffect(0.8)
            } else {
                Label(String(localized: "Publish"), systemImage: "arrow.up.circle.fill")
            }
        }
    }
}

/// The state of the document above the list: unpublished edits, or a
/// read-only cache (offline, or before the first load).
struct GrowthUnpublishedSection: View {
    let state: GrowthFlagsUiState

    var body: some View {
        if state.hasUnpublishedChanges {
            Section {
                Label(String(localized: "Unpublished changes. Publish to apply them.", comment: "Growth flags / audiences: edits waiting to be published."),
                      systemImage: "pencil.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
        } else if !state.isLive && !state.isEmpty && !state.showSyncToast {
            Section {
                Label(String(localized: "Showing saved data. Refresh to edit.", comment: "Growth flags / audiences: the cached copy is shown read-only until it is reloaded from the service."),
                      systemImage: "icloud.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The revision the document was read at (Remote Config: the last published
/// template version).
struct GrowthRevisionSection: View {
    let revision: GrowthFlagsRevision?

    var body: some View {
        if let revision, revision.version != nil || revision.updatedBy != nil || revision.updatedAt != nil {
            Section {
                if let number = revision.version {
                    HStack {
                        Label(String(localized: "Version"), systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Text("#\(number)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let user = revision.updatedBy {
                    HStack {
                        Label(String(localized: "Last Published By"), systemImage: "person.fill")
                        Spacer()
                        Text(user)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                if let date = revision.updatedAt {
                    HStack {
                        Label(String(localized: "Published At"), systemImage: "calendar")
                        Spacer()
                        Text(date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .app)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(String(localized: "Last Published Version"))
            }
        }
    }
}
