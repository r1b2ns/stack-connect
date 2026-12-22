import SwiftUI
import APIProviderFirebase

// MARK: - Factory

@MainActor
struct GrowthAudiencesViewFactory {
    static func build(project: GrowthProject, account: AccountModel) -> some View {
        GrowthAudiencesEntry(project: project, account: account)
    }
}

// MARK: - Entry

private struct GrowthAudiencesEntry: View {
    @StateObject private var viewModel: GrowthFlagsViewModel

    init(project: GrowthProject, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: GrowthFlagsViewModel(project: project, account: account, screen: .growthAudiences))
    }

    var body: some View {
        GrowthAudiencesView(viewModel: viewModel)
    }
}

// MARK: - View

/// A project's audiences in evaluation order (Remote Config conditions):
/// add, edit, duplicate, reorder and delete, then publish.
struct GrowthAudiencesView<ViewModel: GrowthFlagsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @State private var pendingDeletion: Audience?

    var body: some View {
        buildContent()
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search audiences", comment: "Growth audiences: search field prompt.")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: viewModel.uiState.searchQuery, resultCount: viewModel.uiState.filteredAudiences.count, on: .growthAudiences)
            .toolbar { buildToolbar() }
            .googleAccessPrompt(viewModel.uiState.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .navigationTitle(GrowthMenuSection.audiences.title)
            .trackScreen(.growthAudiences)
            .navigationBarTitleDisplayMode(.inline)
            .task { await viewModel.load() }
            .refreshable { await viewModel.refresh() }
            .sheet(item: $viewModel.uiState.audienceEditor) { target in
                NavigationStack {
                    GrowthAudienceEditEntry(
                        makeViewModel: { makeEditViewModel(for: target) },
                        onSave: { audience in
                            if case .edit(let original) = target {
                                viewModel.saveAudience(audience, replacing: original.id)
                            } else {
                                viewModel.saveAudience(audience, replacing: nil)
                            }
                            viewModel.uiState.audienceEditor = nil
                        },
                        onCancel: { viewModel.uiState.audienceEditor = nil }
                    )
                }
            }
            .alert(
                String(localized: "Delete Audience", comment: "Growth audiences: delete confirmation title."),
                isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
                presenting: pendingDeletion
            ) { audience in
                StackTrackedButton(String(localized: "Delete"), button: .confirmDelete, on: .growthAudiences, role: .destructive) {
                    viewModel.deleteAudience(id: audience.id)
                    pendingDeletion = nil
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .growthAudiences, role: .cancel) {
                    pendingDeletion = nil
                }
            } message: { _ in
                Text(String(localized: "Its values in the flags that use it are removed too.",
                            comment: "Growth audiences: deleting an audience that flags target."))
            }
            .toast(isPresented: $viewModel.uiState.showSyncToast, message: String(localized: "Syncing..."))
            .toast(message: $viewModel.uiState.toastMessage)
    }

    private func makeEditViewModel(for target: GrowthAudienceEditorTarget) -> GrowthAudienceEditViewModel {
        let document = viewModel.uiState.document
        let taken = Set(document.audiences.map(\.name))
        switch target {
        case .create:
            return GrowthAudienceEditViewModel(audience: viewModel.uiState.newAudience, isNew: true, takenNames: taken, targetingFlagCount: 0)
        case .edit(let audience):
            return GrowthAudienceEditViewModel(audience: audience, isNew: false, takenNames: taken,
                                               targetingFlagCount: document.flags(targeting: audience).count)
        }
    }

    /// Deleting an audience that flags target asks first.
    private func requestDeletion(_ audience: Audience) {
        if viewModel.uiState.document.flags(targeting: audience).isEmpty {
            viewModel.deleteAudience(id: audience.id)
        } else {
            pendingDeletion = audience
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
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: .growthAudiences) {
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
            buildAudiencesSection()
            GrowthRevisionSection(revision: viewModel.uiState.document.revision)
        }
    }

    @ViewBuilder
    private func buildAudiencesSection() -> some View {
        Section {
            if viewModel.uiState.filteredAudiences.isEmpty {
                if viewModel.uiState.searchQuery.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "No Audiences", comment: "Growth audiences: the project has none."), systemImage: "person.3")
                    } description: {
                        Text(String(localized: "Add an audience to give some users their own flag values.", comment: "Growth audiences: empty state."))
                    }
                } else {
                    Text(String(localized: "No results for \"\(viewModel.uiState.searchQuery)\""))
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
            } else {
                ForEach(viewModel.uiState.filteredAudiences) { audience in
                    buildAudienceRow(audience)
                }
                .onMove { source, destination in
                    viewModel.moveAudiences(from: source, to: destination)
                }
                .onDelete { offsets in
                    offsets.map { viewModel.uiState.filteredAudiences[$0] }.forEach(requestDeletion)
                }
                .deleteDisabled(!viewModel.uiState.canEditAudiences)
                .moveDisabled(!viewModel.uiState.canEditAudiences || !viewModel.uiState.searchQuery.isEmpty)
            }
        } header: {
            HStack {
                Text(GrowthMenuSection.audiences.title)
                Spacer()
                Text("\(viewModel.uiState.filteredAudiences.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            if viewModel.uiState.traits?.hasAudienceOrder == true, !viewModel.uiState.document.audiences.isEmpty {
                Text(String(localized: "Audiences are evaluated top to bottom: a user gets the value of the first audience they match.", comment: "Growth audiences: footer about the evaluation order."))
            }
        }
    }

    private func buildAudienceRow(_ audience: Audience) -> some View {
        StackTrackedButton(.audience, on: .growthAudiences) {
            guard viewModel.uiState.canEditAudiences else { return }
            viewModel.uiState.audienceEditor = .edit(audience)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(audience.tagSwiftUIColor)
                    .frame(width: 10, height: 10)

                VStack(alignment: .leading, spacing: 2) {
                    Text(audience.name)
                        .font(.body)
                        .fontWeight(.medium)
                    if !audience.summary.isEmpty {
                        Text(audience.summary)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let description = audience.description, !description.isEmpty {
                        Text(description)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                let count = viewModel.uiState.document.flags(targeting: audience).count
                if count > 0 {
                    Text(String(localized: "\(count) flags", comment: "Growth audience row: number of flags with a value for this audience."))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .foregroundStyle(.primary)
        .contextMenu {
            if viewModel.uiState.canEditAudiences {
                StackTrackedButton(.edit, on: .growthAudiences) {
                    viewModel.uiState.audienceEditor = .edit(audience)
                } label: {
                    Label(String(localized: "Edit"), systemImage: "pencil")
                }
                StackTrackedButton(.duplicate, on: .growthAudiences) {
                    viewModel.duplicateAudience(id: audience.id)
                } label: {
                    Label(String(localized: "Duplicate"), systemImage: "doc.on.doc")
                }
                Divider()
                StackTrackedButton(.delete, on: .growthAudiences, role: .destructive) {
                    requestDeletion(audience)
                } label: {
                    Label(String(localized: "Delete"), systemImage: "trash")
                }
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.add, on: .growthAudiences) {
                viewModel.uiState.audienceEditor = .create
            } label: {
                Image(systemName: "plus")
            }
            .disabled(!viewModel.uiState.canEditAudiences)
            .accessibilityLabel(String(localized: "New Audience", comment: "Growth audiences: toolbar button that creates an audience."))
        }
        if viewModel.uiState.canEditAudiences, viewModel.uiState.traits?.hasAudienceOrder == true {
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
        }
        ToolbarItem(placement: .secondaryAction) {
            GrowthPublishButton(isPublishing: viewModel.uiState.isPublishing) {
                Task { await viewModel.publish() }
            }
            .disabled(!viewModel.uiState.canPublish)
        }
    }
}

// MARK: - Edit entry

/// Owns the form's ViewModel for as long as the form is shown.
struct GrowthAudienceEditEntry: View {
    @StateObject private var viewModel: GrowthAudienceEditViewModel
    let onSave: (Audience) -> Void
    let onCancel: () -> Void

    init(makeViewModel: @escaping () -> GrowthAudienceEditViewModel, onSave: @escaping (Audience) -> Void, onCancel: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        GrowthAudienceEditView(viewModel: viewModel, onSave: onSave, onCancel: onCancel)
    }
}

// MARK: - Edit form

struct GrowthAudienceEditView<ViewModel: GrowthAudienceEditViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onSave: (Audience) -> Void
    let onCancel: () -> Void

    var body: some View {
        List {
            Section {
                LabeledContent(String(localized: "Name")) {
                    TextField(String(localized: "audience_name", comment: "Growth audience form: placeholder of the name field."), text: $viewModel.uiState.name)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }

                LabeledContent(String(localized: "Expression")) {
                    TextField("device.os == 'ios'", text: $viewModel.uiState.summary)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.caption, design: .monospaced))
                }

                LabeledContent(String(localized: "Description")) {
                    TextField(String(localized: "Optional"), text: $viewModel.uiState.description)
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text(String(localized: "Audience"))
            } footer: {
                if viewModel.uiState.isNameTaken {
                    Text(String(localized: "An audience with this name already exists.", comment: "Growth audience form: the name is taken by another audience of the project."))
                        .foregroundStyle(.red)
                } else if !viewModel.uiState.isNew, viewModel.uiState.targetingFlagCount > 0 {
                    Text(String(localized: "Renaming it updates the flags that use it.", comment: "Growth audience form: a rename follows into the flags that target the audience."))
                }
            }

            if viewModel.uiState.showsFirebaseSection {
                Section {
                    Picker(String(localized: "Color"), selection: Binding(
                        get: { viewModel.uiState.firebaseTagColor ?? RemoteConfigCondition.TagColor.blue.rawValue },
                        set: { viewModel.uiState.firebaseTagColor = $0 }
                    )) {
                        ForEach(RemoteConfigCondition.TagColor.allCases.filter { $0 != .unspecified }, id: \.self) { color in
                            HStack {
                                Circle()
                                    .fill(color.swiftUIColor)
                                    .frame(width: 12, height: 12)
                                Text(color.displayName)
                            }
                            .tag(color.rawValue)
                        }
                        // A color this version doesn't know: kept until the
                        // user picks another.
                        if case .unknown(let raw)? = viewModel.uiState.firebaseTagColor.map(RemoteConfigCondition.TagColor.init(rawValue:)) {
                            Text(verbatim: raw).tag(raw)
                        }
                    }
                } header: {
                    Text(String(localized: "Firebase"))
                }
            }
        }
        .navigationTitle(viewModel.uiState.isNew
                         ? String(localized: "New Audience", comment: "Growth audiences: toolbar button that creates an audience.")
                         : String(localized: "Edit Audience", comment: "Growth audience form title when editing."))
        .trackScreen(.growthAudienceEdit)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .growthAudienceEdit) { onCancel() }
            }
            ToolbarItem(placement: .confirmationAction) {
                StackTrackedButton(
                    viewModel.uiState.isNew ? String(localized: "Add") : String(localized: "Save"),
                    button: viewModel.uiState.isNew ? .add : .save,
                    on: .growthAudienceEdit
                ) {
                    if let audience = viewModel.makeAudience() { onSave(audience) }
                }
                .disabled(!viewModel.uiState.isValid)
            }
        }
    }
}
