import SwiftUI

/// New Release, step 4 (Review): the repository, the title with its badges
/// (Draft, Pre-release, Latest, Upcoming), the tag, source and notes (GitLab:
/// date, milestones, links), what publishing does, then "Publish Release" /
/// "Save Draft".
struct CodeNewReleaseReviewStep<ViewModel: CodeNewReleaseViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: CodeNewReleaseUiState { viewModel.uiState }
    private var isGitHubDraft: Bool { state.host == .github && state.isDraft }

    private var badges: [(String, Color)] {
        var badges: [(String, Color)] = []
        switch state.host {
        case .github:
            if state.isDraft { badges.append((CodeReleaseCreationCopy.draftBadge, .gray)) }
            if state.isPrerelease { badges.append((CodeReleaseCreationCopy.prerelease, .orange)) }
            if state.effectiveMakeLatest { badges.append((CodeReleaseCreationCopy.latestBadge, .green)) }
        case .gitlab:
            if state.isScheduled { badges.append((CodeReleaseCreationCopy.upcomingBadge, .blue)) }
        case .azureDevOps:
            break
        }
        return badges
    }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: state.repository.fullPath)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Text(verbatim: state.draft.name)
                        .font(.title2.bold())
                        .lineLimit(2)
                    ForEach(badges, id: \.0) { badge in
                        StackCapsuleBadge(title: badge.0, color: badge.1)
                    }
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("codeNewRelease.reviewHeader")
        }

        Section {
            buildRow(CodeReleaseCreationCopy.tagHeader,
                     value: state.tagMode == .new ? CodeReleaseCreationCopy.newTagValue(state.tagName) : state.tagName,
                     monospaced: true, identifier: "tag")
            buildRow(CodeReleaseCreationCopy.sourceRow,
                     value: state.tagMode == .new ? CodeTagSources.describe(branch: state.branch, sha: state.branchSHA)
                                                  : CodeReleaseCreationCopy.tagsCommit,
                     identifier: "source")
            buildRow(CodeReleaseCreationCopy.notesHeader, value: CodeReleaseCreationCopy.notesLines(state.notesLineCount),
                     identifier: "notes")
            if state.host == .gitlab {
                buildRow(CodeReleaseCreationCopy.date,
                         value: state.isScheduled ? state.releaseDate.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(.app))
                                                  : CodeReleaseCreationCopy.now,
                         identifier: "date")
                buildRow(CodeReleaseCreationCopy.milestonesHeader,
                         value: state.selectedMilestones.isEmpty ? CodeReleaseCreationCopy.noneValue
                                                                 : state.selectedMilestones.joined(separator: ", "),
                         identifier: "milestones")
                buildRow(CodeReleaseCreationCopy.linksHeader, value: String(state.links.count), identifier: "links")
            }
        }

        if state.isBlocked {
            CodeTagBlockedSection(host: state.host)
        }

        StackBigButtonSection(tint: .green, footer: CodeReleaseCreationCopy.reviewFooter(state.host, isDraft: isGitHubDraft)) {
            Button {
                Task { await viewModel.publish() }
            } label: {
                StackBigButtonLabel(title: isGitHubDraft ? CodeReleaseCreationCopy.saveDraft : CodeReleaseCreationCopy.publish,
                                    isLoading: state.isPublishing)
            }
            .disabled(!state.canPublish)
            .accessibilityIdentifier("codeNewRelease.publish")
        }
    }

    private func buildRow(_ title: String, value: String, monospaced: Bool = false, identifier: String) -> some View {
        LabeledContent {
            Text(verbatim: value)
                .font(monospaced ? .body.monospaced() : .body)
                .multilineTextAlignment(.trailing)
        } label: {
            Text(title)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("codeNewRelease.review.\(identifier)")
    }
}
