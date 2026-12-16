import SwiftUI

/// New Release, step 1 (Tag): New Tag (version chips, the name, the branch,
/// GitLab's optional message) or Existing Tag (the tags without a
/// release), then Continue.
struct CodeNewReleaseTagStep<ViewModel: CodeNewReleaseViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: CodeNewReleaseUiState { viewModel.uiState }

    var body: some View {
        switch state.tagMode {
        case .new:      buildNewTag()
        case .existing: buildExistingTags()
        }

        StackBigButtonSection {
            Button { viewModel.next() } label: {
                StackBigButtonLabel(title: CodeReleaseCreationCopy.continueTitle)
            }
            .disabled(!state.canContinueFromTag)
            .accessibilityIdentifier("codeNewRelease.continue")
        }
    }

    /// "Tag" with New Tag / Existing Tag (and the version chips for a new
    /// one) above the section.
    private func buildHeader() -> some View {
        StackFormHeader(title: CodeReleaseCreationCopy.tagHeader) {
            Picker(CodeReleaseCreationCopy.tagHeader, selection: Binding(get: { state.tagMode }, set: { viewModel.setTagMode($0) })) {
                Text(CodeReleaseCreationCopy.newTagSegment).tag(CodeReleaseTagMode.new)
                Text(CodeReleaseCreationCopy.existingTagSegment).tag(CodeReleaseTagMode.existing)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("codeNewRelease.tagMode")
            if state.tagMode == .new, !state.form.suggestions.isEmpty {
                CodeVersionChips(form: state.form, screen: .codeNewRelease) { viewModel.pick($0) }
            }
        }
    }

    private func buildNewTag() -> some View {
        Section {
            LabeledContent {
                CodeTagNameField(name: state.form.name) { viewModel.setTagName($0) }
            } label: {
                Text(CodeReleaseCreationCopy.nameHeader)
                    .foregroundStyle(.secondary)
            }
            CodeBranchPickerRow(title: CodeReleaseCreationCopy.sourceHeader, branches: state.branches, selection: state.branch,
                                identifier: "codeNewRelease.branch") { viewModel.selectBranch($0) }
            if state.host == .gitlab {
                TextField(CodeReleaseCreationCopy.tagMessageOptional,
                          text: Binding(get: { state.tagMessage }, set: { viewModel.setTagMessage($0) }), axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("codeNewRelease.tagMessage")
            }
        } header: {
            buildHeader()
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                CodeTagNameIssueText(form: state.form)
                Text(CodeReleaseCreationCopy.newTagFooter(state.host, latest: state.form.latest?.name))
            }
        }
    }

    @ViewBuilder
    private func buildExistingTags() -> some View {
        Section {
            if state.existingTags.isEmpty {
                if state.hasLoaded {
                    Text(CodeReleaseCreationCopy.noExistingTags)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeNewRelease.noExistingTags")
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(state.existingTags) { tag in
                Button {
                    viewModel.selectExistingTag(tag.name)
                } label: {
                    HStack(spacing: 12) {
                        Text(verbatim: tag.name)
                            .font(.body.monospaced())
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let date = tag.date {
                            Text(date.formatted(.relative(presentation: .named).locale(.app)))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "checkmark")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.tint)
                            .opacity(tag.name == state.selectedExistingTag ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .foregroundStyle(.primary)
                .accessibilityAddTraits(tag.name == state.selectedExistingTag ? .isSelected : [])
                .accessibilityIdentifier("codeNewRelease.existing.\(tag.name)")
            }
        } header: {
            buildHeader()
        } footer: {
            Text(CodeReleaseCreationCopy.existingFooter)
        }
    }
}
