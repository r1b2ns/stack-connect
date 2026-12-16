import SwiftUI

/// New Release, step 2 (Notes): the title; the tag to compare with and
/// "Generate Notes on GitHub" / "Build Notes from Commits"; the Markdown
/// with Write / Preview; Continue.
struct CodeNewReleaseNotesStep<ViewModel: CodeNewReleaseViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case title
        case notes
    }

    private var state: CodeNewReleaseUiState { viewModel.uiState }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(CodeReleaseCreationCopy.titleField)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(state.tagName, text: Binding(get: { state.title }, set: { viewModel.setTitle($0) }))
                    .font(.title3.weight(.semibold))
                    .focused($focusedField, equals: .title)
                    .accessibilityIdentifier("codeNewRelease.title")
            }
        }

        Section {
            Picker(CodeReleaseCreationCopy.compareWith, selection: Binding(get: { state.previousTag }, set: { viewModel.setPreviousTag($0) })) {
                Text(CodeReleaseCreationCopy.noPreviousTag).tag(String?.none)
                ForEach(state.comparableTags, id: \.self) { name in
                    Text(verbatim: name).tag(String?.some(name))
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("codeNewRelease.compareWith")

            Button {
                focusedField = nil
                Task { await viewModel.generateNotes() }
            } label: {
                HStack(spacing: 10) {
                    if state.isGeneratingNotes {
                        ProgressView()
                    } else {
                        Image(systemName: "sparkles")
                            .accessibilityHidden(true)
                    }
                    Text(CodeReleaseCreationCopy.generate(state.host, again: state.notesGenerated))
                }
            }
            .disabled(state.isGeneratingNotes || state.isReadOnly)
            .accessibilityIdentifier("codeNewRelease.generate")
        } header: {
            Text(CodeReleaseCreationCopy.notesHeader)
        } footer: {
            Text(CodeReleaseCreationCopy.generateFooter(state.host))
        }

        Section {
            Picker(CodeReleaseCreationCopy.notesHeader, selection: Binding(get: { state.isPreview }, set: { isPreview in
                if isPreview { focusedField = nil }
                viewModel.setPreview(isPreview)
            })) {
                Text(CodeReleaseCreationCopy.write).tag(false)
                Text(CodeReleaseCreationCopy.preview).tag(true)
            }
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("codeNewRelease.notesMode")

            StackMarkdownEditor(text: Binding(get: { state.notes }, set: { viewModel.setNotes($0) }), isPreview: state.isPreview,
                                placeholder: CodeReleaseCreationCopy.notesPlaceholder,
                                emptyPreview: CodeReleaseCreationCopy.nothingToPreview, minHeight: 200,
                                editorIdentifier: "codeNewRelease.notes", previewIdentifier: "codeNewRelease.notesPreview",
                                focus: $focusedField, focusValue: .notes)
        }

        StackBigButtonSection {
            Button {
                focusedField = nil
                viewModel.next()
            } label: {
                StackBigButtonLabel(title: CodeReleaseCreationCopy.continueTitle)
            }
            .accessibilityIdentifier("codeNewRelease.continue")
        }
    }
}
