import SwiftUI

/// New Release, step 3 (Options), per host. GitHub: draft, pre-release,
/// "Set as Latest" (locked off for a draft or a pre-release) and the
/// binaries left to GitHub. GitLab: now or a scheduled date, milestones,
/// file links, and what GitLab doesn't have. Then Review.
struct CodeNewReleaseOptionsStep<ViewModel: CodeNewReleaseViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.openURL) private var openURL
    @Environment(\.analytics) private var analytics
    @State private var isAddingLink = false

    private var state: CodeNewReleaseUiState { viewModel.uiState }

    var body: some View {
        if state.host == .gitlab {
            buildGitLab()
        } else {
            buildGitHub()
        }

        StackBigButtonSection {
            Button { viewModel.next() } label: {
                StackBigButtonLabel(title: CodeReleaseCreationCopy.reviewTitle)
            }
            .accessibilityIdentifier("codeNewRelease.continue")
        }
        .sheet(isPresented: $isAddingLink) {
            CodeReleaseLinkSheet { name, url, type in viewModel.addLink(name: name, url: url, type: type) }
                .presentationDetents([.medium, .large])
        }
    }

    // MARK: - GitHub

    @ViewBuilder
    private func buildGitHub() -> some View {
        Section {
            Toggle(CodeReleaseCreationCopy.saveAsDraft, isOn: Binding(get: { state.isDraft }, set: { viewModel.setDraft($0) }))
                .accessibilityIdentifier("codeNewRelease.draft")
            Toggle(CodeReleaseCreationCopy.prerelease, isOn: Binding(get: { state.isPrerelease }, set: { viewModel.setPrerelease($0) }))
                .accessibilityIdentifier("codeNewRelease.prerelease")
            Toggle(CodeReleaseCreationCopy.markLatest, isOn: Binding(get: { state.effectiveMakeLatest }, set: { viewModel.setMakeLatest($0) }))
                .disabled(state.isLatestLocked)
                .accessibilityIdentifier("codeNewRelease.latest")
        } header: {
            Text(CodeReleaseCreationCopy.publishingHeader)
        } footer: {
            Text(CodeReleaseCreationCopy.publishingFooter)
        }

        if let releasesPage = CodeHostWebURL.sanitized(state.repository.webURL)?.appendingPathComponent("releases") {
            Section {
                Button {
                    analytics.track(.buttonTap(.attachReleaseBinaries, on: .codeNewRelease))
                    openURL(releasesPage)
                } label: {
                    HStack {
                        Text(CodeReleaseCreationCopy.attachOnGitHub)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("codeNewRelease.attachBinaries")
            } header: {
                Text(CodeReleaseCreationCopy.filesHeader)
            } footer: {
                Text(CodeReleaseCreationCopy.filesFooter)
            }
        }
    }

    // MARK: - GitLab

    @ViewBuilder
    private func buildGitLab() -> some View {
        Section {
            if state.isScheduled {
                DatePicker(CodeReleaseCreationCopy.date, selection: Binding(get: { state.releaseDate }, set: { viewModel.setReleaseDate($0) }),
                           in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .accessibilityIdentifier("codeNewRelease.date")
            }
        } header: {
            StackFormHeader(title: CodeReleaseCreationCopy.releaseDateHeader) {
                Picker(CodeReleaseCreationCopy.releaseDateHeader, selection: Binding(get: { state.isScheduled }, set: { viewModel.setScheduled($0) })) {
                    Text(CodeReleaseCreationCopy.now).tag(false)
                    Text(CodeReleaseCreationCopy.schedule).tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("codeNewRelease.schedule")
            }
        } footer: {
            if state.isScheduled {
                Text(CodeReleaseCreationCopy.scheduleFooter)
            }
        }

        Section {
            if state.milestoneOptions.isEmpty {
                Text(CodeReleaseCreationCopy.noMilestones)
                    .foregroundStyle(.secondary)
            } else {
                StackFlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(state.milestoneOptions, id: \.self) { name in
                        StackSelectableChip(title: name, isSelected: state.selectedMilestones.contains(name),
                                            identifier: "codeNewRelease.milestone.\(name)") {
                            viewModel.toggleMilestone(name)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text(CodeReleaseCreationCopy.milestonesHeader)
        }

        Section {
            ForEach(state.links) { link in
                LabeledContent {
                    Text(CodeReleaseCreationCopy.linkTypeName(link.type))
                } label: {
                    Text(verbatim: link.name)
                        .lineLimit(1)
                }
                .swipeActions {
                    Button(CodeReleaseCreationCopy.removeLink, role: .destructive) { viewModel.removeLink(link.id) }
                }
                .accessibilityIdentifier("codeNewRelease.link")
            }
            Button(CodeReleaseCreationCopy.addLink) { isAddingLink = true }
                .accessibilityIdentifier("codeNewRelease.addLink")
        } header: {
            Text(CodeReleaseCreationCopy.linksHeader)
        } footer: {
            Text(CodeReleaseCreationCopy.linksFooter)
        }

        Section {
            StackNoteBox(text: CodeReleaseCreationCopy.gitLabInfo, systemImage: "info.circle.fill", tint: .blue)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                .accessibilityIdentifier("codeNewRelease.gitlabInfo")
        }
    }
}

/// "Add Link" (GitLab): the name, an https URL and the type; Add stays off
/// until the URL is valid.
struct CodeReleaseLinkSheet: View {

    /// `false`: the URL was refused.
    let onAdd: (String, String, CodeReleaseLink.LinkType) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = "https://"
    @State private var type: CodeReleaseLink.LinkType = .package
    @State private var isInvalid = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(CodeReleaseCreationCopy.linkName, text: $name)
                        .accessibilityIdentifier("codeNewRelease.linkName")
                    TextField(CodeReleaseCreationCopy.linkURL, text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("codeNewRelease.linkURL")
                    Picker(CodeReleaseCreationCopy.linkType, selection: $type) {
                        ForEach(CodeReleaseLink.LinkType.allCases, id: \.self) { type in
                            Text(CodeReleaseCreationCopy.linkTypeName(type)).tag(type)
                        }
                    }
                } footer: {
                    if isInvalid {
                        Text(CodeReleaseCreationCopy.linkURLInvalid)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(CodeReleaseCreationCopy.addLink)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(CodeReleaseCreationCopy.add) {
                        if onAdd(name, url, type) {
                            dismiss()
                        } else {
                            isInvalid = true
                        }
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("codeNewRelease.linkAdd")
                }
            }
        }
    }
}
