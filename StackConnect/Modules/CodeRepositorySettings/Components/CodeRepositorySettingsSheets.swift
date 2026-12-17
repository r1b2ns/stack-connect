import SwiftUI

/// The frame of every Repository Settings sheet: Cancel, the title, Save
/// (a spinner while the host saves), the form, and an alert when the host
/// refuses. A save that the screen's banner now explains (read-only token,
/// no admin) closes the sheet. With `search`, the form gets the app's search
/// field under the navigation bar (`stackSearchable`).
struct CodeRepositorySettingsSheetScaffold<Content: View>: View {

    let title: String
    var saveTitle: String = CodeRepositorySettingsCopy.save
    let canSave: Bool
    let identifier: String
    var search: CodeRepositorySettingsSheetSearch? = nil
    let onSave: () async -> CodeRepositorySettingsSaveResult
    @ViewBuilder let content: () -> Content

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                content()
            }
            .stackSearchable(text: search?.text ?? .constant(""), prompt: search?.prompt ?? "",
                             resultCount: search?.resultCount ?? 0, on: .codeRepositorySettingsSheet,
                             isEnabled: search != nil)
            .disabled(isSaving)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(CodeRepositorySettingsCopy.cancel) { dismiss() }
                        .disabled(isSaving)
                        .accessibilityIdentifier("\(identifier).cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                            .accessibilityIdentifier("\(identifier).saving")
                    } else {
                        // Tracked by the write (`change_repository_setting`).
                        Button(saveTitle) { save() }
                            .fontWeight(.semibold)
                            .disabled(!canSave)
                            .accessibilityIdentifier("\(identifier).save")
                    }
                }
            }
        }
        .interactiveDismissDisabled(isSaving)
        .trackScreen(.codeRepositorySettingsSheet)
        .alert(
            CodeRepositorySettingsCopy.saveFailedTitle,
            isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }),
            presenting: errorMessage
        ) { _ in
            Button(String(localized: "OK")) { errorMessage = nil }
        } message: { message in
            Text(message)
        }
    }

    private func save() {
        Task {
            isSaving = true
            let result = await onSave()
            isSaving = false
            switch result {
            case .saved, .blocked:
                dismiss()
            case .failed(let message):
                errorMessage = message
            }
        }
    }
}

/// The search field of a Repository Settings sheet that lists many items.
struct CodeRepositorySettingsSheetSearch {
    let text: Binding<String>
    let prompt: String
    let resultCount: Int
}

// MARK: - Text

/// Name, Description or Website.
struct CodeRepositorySettingsTextSheet: View {

    let field: CodeRepositorySettingsTextField
    let host: CodeHostKind
    let initialValue: String
    let onSave: (String) async -> CodeRepositorySettingsSaveResult

    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var validated: String? { field.validated(text) }
    private var canSave: Bool {
        guard let validated else { return false }
        return validated != initialValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        CodeRepositorySettingsSheetScaffold(title: field.title, canSave: canSave, identifier: "codeRepositorySettings.\(field.rawValue)Sheet") {
            await onSave(validated ?? text)
        } content: {
            Section {
                buildField()
                    .focused($isFocused)
                    .accessibilityIdentifier("codeRepositorySettings.\(field.rawValue)Field")
            } footer: {
                if let footer = CodeRepositorySettingsCopy.textFooter(field, host: host, isInvalid: validated == nil && !text.isEmpty) {
                    Text(footer)
                        .foregroundStyle(validated == nil && !text.isEmpty ? .red : .secondary)
                }
            }
        }
        .onAppear {
            text = initialValue
            isFocused = true
        }
    }

    @ViewBuilder
    private func buildField() -> some View {
        switch field {
        case .name:
            TextField(field.title, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        case .description:
            TextField(field.title, text: $text, axis: .vertical)
                .lineLimit(3...8)
        case .homepage:
            TextField(CodeRepositorySettingsCopy.websitePlaceholder, text: $text)
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

// MARK: - Topics

/// The repository's topics: remove with a swipe or the minus, add below.
struct CodeRepositoryTopicsSheet: View {

    let host: CodeHostKind
    let initialTopics: [String]
    let onSave: ([String]) async -> CodeRepositorySettingsSaveResult

    @State private var topics: [String] = []
    @State private var newTopic = ""
    @State private var hasAppeared = false

    private var canAdd: Bool { CodeRepositoryTopics.adding(newTopic, to: topics, host: host) != nil }

    var body: some View {
        CodeRepositorySettingsSheetScaffold(title: CodeRepositorySettingsCopy.topics, canSave: topics != initialTopics,
                                            identifier: "codeRepositorySettings.topicsSheet") {
            await onSave(topics)
        } content: {
            Section {
                HStack {
                    TextField(CodeRepositorySettingsCopy.addTopic, text: $newTopic)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(add)
                        .accessibilityIdentifier("codeRepositorySettings.topicField")
                    Button(action: add) {
                        Image(systemName: "plus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canAdd)
                    .accessibilityLabel(CodeRepositorySettingsCopy.addTopic)
                    .accessibilityIdentifier("codeRepositorySettings.addTopic")
                }
            } footer: {
                Text(CodeRepositorySettingsCopy.topicsFooter(host))
            }
            Section {
                if topics.isEmpty {
                    Text(CodeRepositorySettingsCopy.noTopics)
                        .foregroundStyle(.secondary)
                }
                ForEach(topics, id: \.self) { topic in
                    Text(verbatim: topic)
                        .accessibilityIdentifier("codeRepositorySettings.topic.\(topic)")
                }
                .onDelete { topics.remove(atOffsets: $0) }
            }
        }
        .onAppear {
            guard !hasAppeared else { return }
            hasAppeared = true
            topics = initialTopics
        }
    }

    private func add() {
        guard let added = CodeRepositoryTopics.adding(newTopic, to: topics, host: host) else { return }
        topics = added
        newTopic = ""
    }
}

// MARK: - Default branch

/// The branches, one of them chosen as the default.
struct CodeRepositoryDefaultBranchSheet: View {

    let current: String?
    let loadBranches: () async -> [String]
    let onSave: (String) async -> CodeRepositorySettingsSaveResult

    @State private var branches: [String] = []
    @State private var selection: String?
    @State private var hasLoaded = false
    @State private var query = ""

    private var shown: [String] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return branches }
        return branches.filter { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        CodeRepositorySettingsSheetScaffold(title: CodeRepositorySettingsCopy.defaultBranch,
                                            canSave: selection != nil && selection != current,
                                            identifier: "codeRepositorySettings.defaultBranchSheet",
                                            search: CodeRepositorySettingsSheetSearch(text: $query, prompt: CodeBrowsingCopy.searchBranches,
                                                                                      resultCount: shown.count)) {
            guard let selection else { return .failed(CodeRepositorySettingsCopy.pickBranch) }
            return await onSave(selection)
        } content: {
            // One row per branch (icon, name, check on the right), the footer
            // below the list: the search field lives on the scaffold's Form,
            // never on this Section, or every row collapses into one cell.
            Section {
                if !hasLoaded {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else if branches.isEmpty {
                    Text(CodeRepositorySettingsCopy.noBranches)
                        .foregroundStyle(.secondary)
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: query)
                }
                ForEach(shown, id: \.self) { branch in
                    StackChoiceRow(title: branch, icon: "arrow.triangle.branch", isSelected: branch == selection) {
                        selection = branch
                    }
                    .accessibilityIdentifier("codeRepositorySettings.branch.\(branch)")
                }
            } footer: {
                Text(CodeRepositorySettingsCopy.defaultBranchFooter)
            }
        }
        .task {
            guard !hasLoaded else { return }
            selection = current
            branches = await loadBranches()
            hasLoaded = true
        }
    }
}
