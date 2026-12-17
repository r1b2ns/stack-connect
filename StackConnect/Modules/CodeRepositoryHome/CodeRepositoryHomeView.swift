import SwiftUI

// MARK: - Factory

/// Built by `CodeRepositoryDetailViewFactory` while `codeBrowsing` is ON.
@MainActor
struct CodeRepositoryHomeViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodeRepositoryHomeEntry(repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeRepositoryHomeEntry: View {
    @StateObject private var viewModel: CodeRepositoryHomeViewModel

    init(repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeRepositoryHomeViewModel(repository: repository, account: account))
    }

    var body: some View {
        CodeRepositoryHomeView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's home (plan `code-navigation.md`, Main board): what it is,
/// the selected branch or tag ("Switch Branch" opens Branches, the Tags row
/// picks a tag), its latest run ("View Run" opens the run detail), the menu
/// and its recent commits.
struct CodeRepositoryHomeView<ViewModel: CodeRepositoryHomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var state: CodeRepositoryHomeUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }

    var body: some View {
        List {
            buildHeaderSection()
            buildBranchSection()
            buildRunSection()
            buildMenuSection()
            buildCommitsSection()
            buildReadmeSection()
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(repository.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Pin (StackConnect's own; the host's Star stays in the action
            // row) and Show / Hide, like the App Store Connect app detail.
            // No "+": the action row has Add to Project. The "…" menu also
            // opens Repository Settings.
            StackPinHideToolbar(
                isPinned: state.isPinned,
                isHidden: state.isHidden,
                identifierPrefix: "codeRepositoryHome",
                onTogglePin: { Task { await viewModel.toggleFavorite() } },
                onToggleHide: { Task { await viewModel.toggleArchive() } }
            ) {
                StackTrackedButton(.codeRepositorySettings, on: .codeRepositoryHome) {
                    coordinator.navigateToCodeRepositorySettings(repository: repository, account: state.account)
                } label: {
                    Label(CodeRepositorySettingsCopy.menuTitle, systemImage: "gearshape")
                }
                .accessibilityIdentifier("codeRepositoryHome.settings")
            }
        }
        .toast(message: $viewModel.toastMessage)
        .trackScreen(.codeRepositoryHome)
        .task { await viewModel.load() }
        .refreshable { await viewModel.refresh() }
        .codeCIActions(viewModel.ciActions)
        .codeRepositoryActions(viewModel.repositoryActions) { fork in
            coordinator.navigateToCodeRepositoryDetail(repository: fork, account: state.account)
        }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            buildHeader(CodeRepositoryHeaderInfo(repository: repository, extras: state.extras))
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            if let extras = viewModel.repositoryActions.state.applied(to: state.extras) {
                CodeRepositoryStatsRow(extras: extras)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        } footer: {
            buildActionsFooter()
        }
    }

    /// The action row lives in the section's footer, not in a row: an
    /// inset-grouped list clips its last cell to the section's large corner
    /// radius, which cut the outer bottom corners of the edge-to-edge Star
    /// and Watch buttons. A footer is not clipped; zero insets keep the row
    /// aligned with the cards' edges below, and the footer's own text style
    /// (case, footnote, secondary colour) is reset so the row looks as in a
    /// row.
    @ViewBuilder
    private func buildActionsFooter() -> some View {
        if viewModel.repositoryActions.state.showsRow {
            CodeRepositoryActionRow(center: viewModel.repositoryActions)
                .padding(.vertical, 4)
                .listRowInsets(EdgeInsets())
                .textCase(nil)
                .font(.body)
                .foregroundStyle(.primary)
        }
    }

    /// The owner (host badge, owner, a small visibility tag), the name,
    /// "Fork of …" for a fork and the description.
    private func buildHeader(_ info: CodeRepositoryHeaderInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                CodeHostBadge(host: repository.host, size: 24)
                Text(verbatim: info.owner)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                StackCapsuleBadge(title: info.visibility, color: .secondary)
                    .fixedSize()
            }
            .accessibilityElement(children: .combine)

            VStack(alignment: .leading, spacing: 2) {
                Text(repository.name)
                    .font(.title.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("codeRepositoryHome.name")
                if let forkedFrom = info.forkedFrom {
                    buildForkedFrom(forkedFrom)
                }
            }

            if let summary = repository.summary, !summary.isEmpty {
                Text(summary)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("codeRepositoryHome.summary")
            }
        }
    }

    /// "Fork of owner/name": a link (tinted, with a chevron) to the original
    /// repository when it can be opened, plain secondary text otherwise.
    /// A borderless button, so only the line itself takes the tap, not the
    /// whole header row.
    @ViewBuilder
    private func buildForkedFrom(_ title: String) -> some View {
        if state.canOpenParent {
            StackTrackedButton(.codeForkParent, on: .codeRepositoryHome) {
                Task {
                    guard let parent = await viewModel.openParentRepository() else { return }
                    coordinator.navigateToCodeRepositoryDetail(repository: parent, account: state.account)
                }
            } label: {
                HStack(spacing: 4) {
                    Label(title, systemImage: "arrow.triangle.branch")
                    if state.isOpeningParent {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
                .font(.footnote)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .tint(.accentColor)
            .disabled(state.isOpeningParent)
            .accessibilityHint(CodeDiscoveryCopy.openParentHint)
            .accessibilityIdentifier("codeRepositoryHome.forkedFrom")
        } else {
            Label(title, systemImage: "arrow.triangle.branch")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("codeRepositoryHome.forkedFrom")
        }
    }

    // MARK: - Branch

    /// The branch card: the selected branch, or tag (tag icon) with "Switch
    /// Branch" (opens Branches either way), then Code (the files at that
    /// ref) and Commits (its commits).
    private func buildBranchSection() -> some View {
        Section {
            StackTrackedButton(.switchBranch, on: .codeRepositoryHome) {
                coordinator.navigateToCodeBranches(repository: repository, account: state.account,
                                                   selection: viewModel.refSelection)
            } label: {
                StackListRow(icon: state.ref?.isTag == true ? "tag" : "arrow.triangle.branch", iconColor: .indigo,
                             title: state.refName ?? CodeBrowsingCopy.noBranch,
                             value: state.ref == nil ? nil : CodeBrowsingCopy.switchBranch)
                    .contentShape(Rectangle())
                    .accessibilityLabel(refAccessibilityLabel)
            }
            .foregroundStyle(.primary)
            .disabled(state.ref == nil)
            .accessibilityIdentifier("codeRepositoryHome.branch")

            StackTrackedButton(.codeFiles, on: .codeRepositoryHome) {
                if let ref = state.ref {
                    coordinator.navigateToCodeFiles(repository: repository, account: state.account, ref: ref)
                }
            } label: {
                StackListRow(icon: "chevron.left.forwardslash.chevron.right", iconColor: .blue, title: CodeFilesCopy.code)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .disabled(state.ref == nil)
            .accessibilityIdentifier("codeRepositoryHome.code")

            StackTrackedButton(.codeCommits, on: .codeRepositoryHome) {
                if let ref = state.ref {
                    coordinator.navigateToCodeCommits(repository: repository, account: state.account, ref: ref)
                }
            } label: {
                StackListRow(icon: "clock.arrow.circlepath", iconColor: .gray, title: CodeBrowsingCopy.commits)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .disabled(state.ref == nil)
            .accessibilityIdentifier("codeRepositoryHome.commits")
        }
    }

    /// "Tag v2.6.0, Switch Branch"; a branch reads as shown.
    private var refAccessibilityLabel: String {
        guard let ref = state.ref else { return CodeBrowsingCopy.noBranch }
        let title = ref.isTag ? CodeBrowsingCopy.tag(ref.name) : ref.name
        return [title, CodeBrowsingCopy.switchBranch].joined(separator: ", ")
    }

    // MARK: - Latest run

    @ViewBuilder
    private func buildRunSection() -> some View {
        if let ref = state.ref {
            Section {
                if let run = state.latestRun {
                    buildRunCard(run, branch: ref.name)
                } else if let error = state.runError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                } else if state.isLoadingRun || !state.hasLoadedRun {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(CodeBrowsingCopy.latestRun(on: ref.name))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(CodeBrowsingCopy.noRuns(on: ref))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    /// Status, "Latest run on main", "UI Tests · Failed", when, and the
    /// actions: "Restart Failed" (a failed run, `codeHostCIWrites`) before
    /// "View Run".
    private func buildRunCard(_ run: CodePipelineRun, branch: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: run.status.systemImage)
                    .font(.title3)
                    .foregroundStyle(run.status.color)
                    .frame(width: 30, height: 30)
                    .background(run.status.color.opacity(0.15), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(CodeBrowsingCopy.latestRun(on: branch))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(verbatim: runTitle(run))
                        .font(.headline)
                        .lineLimit(2)
                    if let date = run.finishedAt ?? run.startedAt {
                        Text(date.formatted(.relative(presentation: .named).locale(.app)))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("codeRepositoryHome.latestRun")

            HStack(spacing: 8) {
                if viewModel.ciActions.state.isEnabled, state.canRestartLatestRun {
                    StackTrackedButton(.restartFailedJobs, on: .codeRepositoryHome) {
                        viewModel.requestRestartFailed()
                    } label: {
                        Text(CodeCIActionsCopy.restartFailed)
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(viewModel.ciActions.state.isPerforming)
                    .accessibilityIdentifier("codeRepositoryHome.restartFailed")
                    .codeCIConfirmation(viewModel.ciActions, for: .restartFailed)
                }
                StackTrackedButton(.viewRun, on: .codeRepositoryHome) {
                    coordinator.navigateToPipelineRunDetail(run: run, repository: repository, account: state.account)
                } label: {
                    Text(CodeBrowsingCopy.viewRun)
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("codeRepositoryHome.viewRun")
            }
        }
        .padding(.vertical, 4)
    }

    /// "UI Tests · Failed".
    private func runTitle(_ run: CodePipelineRun) -> String {
        [run.name ?? PipelineRunDetailCopy.untitled, run.status.title].joined(separator: " · ")
    }

    // MARK: - Menu

    private func buildMenuSection() -> some View {
        Section {
            ForEach(state.menuItems, id: \.self) { item in
                buildMenuRow(item)
            }
        }
    }

    @ViewBuilder
    private func buildMenuRow(_ item: CodeRepositoryMenuItem) -> some View {
        switch item {
        case .branches:
            StackTrackedButton(.codeBranches, on: .codeRepositoryHome) {
                coordinator.navigateToCodeBranches(repository: repository, account: state.account,
                                                   selection: viewModel.refSelection)
            } label: {
                StackListRow(icon: "arrow.triangle.branch", iconColor: .purple, title: CodeBrowsingCopy.branches)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .disabled(state.ref == nil)
            .accessibilityIdentifier("codeRepositoryHome.branches")
        case .pullRequests:
            StackTrackedButton(.codePullRequests, on: .codeRepositoryHome) {
                coordinator.navigateToCodePullRequests(repository: repository, account: state.account)
            } label: {
                StackListRow(icon: "arrow.triangle.pull", iconColor: .green, title: repository.host.pullRequestsTitle,
                             value: state.pullRequestCount.map { CodeBrowsingCopy.openCount($0.text) })
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeRepositoryHome.pullRequests")
        case .issues:
            StackTrackedButton(.codeIssues, on: .codeRepositoryHome) {
                coordinator.navigateToCodeIssues(repository: repository, account: state.account)
            } label: {
                StackListRow(icon: "smallcircle.filled.circle", iconColor: .green, title: CodeIssuesCopy.title(repository.host),
                             value: state.openIssueCount.map { CodeBrowsingCopy.openCount($0.text) }, isNew: item.isNew)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeRepositoryHome.issues")
        case .runs:
            StackTrackedButton(.codeRuns, on: .codeRepositoryHome) {
                coordinator.navigateToCodeRuns(repository: repository, account: state.account)
            } label: {
                StackListRow(icon: "play.circle", iconColor: .blue, title: repository.host.runsMenuTitle,
                             value: state.runningCount.flatMap { $0 > 0 ? CodeBrowsingCopy.runningCount($0) : nil })
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeRepositoryHome.runs")
        case .releases:
            StackTrackedButton(.codeReleases, on: .codeRepositoryHome) {
                coordinator.navigateToCodeReleases(repository: repository, account: state.account)
            } label: {
                StackListRow(icon: "shippingbox", iconColor: .orange, title: CodeDiscoveryCopy.releases,
                             value: state.latestReleaseTag, isNew: item.isNew)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeRepositoryHome.releases")
        case .contributors:
            StackTrackedButton(.codeContributors, on: .codeRepositoryHome) {
                coordinator.navigateToCodeContributors(repository: repository, account: state.account)
            } label: {
                StackListRow(icon: "person.2", iconColor: .pink, title: CodeDiscoveryCopy.contributors,
                             value: state.contributorCount.map { $0.formatted() }, isNew: item.isNew)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeRepositoryHome.contributors")
        case .tags:
            StackTrackedButton(.codeTags, on: .codeRepositoryHome) {
                coordinator.navigateToCodeTags(repository: repository, account: state.account,
                                               selection: viewModel.refSelection)
            } label: {
                StackListRow(icon: "tag", iconColor: .brown, title: CodeBrowsingCopy.tags)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeRepositoryHome.tags")
        }
    }

    // MARK: - Recent commits

    @ViewBuilder
    private func buildCommitsSection() -> some View {
        if let ref = state.ref {
            Section {
                if let error = state.commitsError {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                } else if state.recentCommits.isEmpty, state.isLoadingCommits || !state.hasLoadedCommits {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                } else if state.recentCommits.isEmpty {
                    Text(CodeBrowsingCopy.noCommits)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(state.recentCommits) { commit in
                        CodeCommitButton(commit: commit, repository: repository, account: state.account, branch: ref.branchName,
                                         ci: state.ci(of: commit),
                                         time: commit.date?.formatted(.relative(presentation: .named).locale(.app)),
                                         screen: .codeRepositoryHome)
                    }
                }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text(CodeBrowsingCopy.recentCommits)
                    Spacer()
                    StackTrackedButton(.seeAll, on: .codeRepositoryHome) {
                        coordinator.navigateToCodeCommits(repository: repository, account: state.account, ref: ref)
                    } label: {
                        Text(CodeBrowsingCopy.seeAll)
                            .textCase(nil)
                    }
                    .font(.subheadline)
                    .accessibilityIdentifier("codeRepositoryHome.seeAllCommits")
                }
            }
        }
    }

    // MARK: - README

    /// The README's first part (rendered Markdown: badges, images, tables),
    /// cut at a few blocks or a height with a fade, and "Read Full README";
    /// a spinner while it loads, nothing when the repository has none. The
    /// README is read at the default branch, its relative images too.
    @ViewBuilder
    private func buildReadmeSection() -> some View {
        if state.showsReadme {
            Section {
                if let readme = state.readme {
                    CodeRepositoryMarkdown(markdown: readme.text, repository: repository, documentPath: readme.path, ref: nil,
                                           account: state.account, font: .subheadline, scale: .compact,
                                           maxBlocks: Self.readmePreviewBlocks, maxHeight: Self.readmePreviewHeight)
                        .padding(.vertical, 4)
                        .accessibilityIdentifier("codeRepositoryHome.readme")
                    StackTrackedButton(.readFullReadme, on: .codeRepositoryHome) {
                        coordinator.navigateToCodeReadme(readme, repository: repository, account: state.account)
                    } label: {
                        Text(CodeDiscoveryCopy.readFullReadme)
                    }
                    .accessibilityIdentifier("codeRepositoryHome.readFullReadme")
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            } header: {
                Text(verbatim: state.readme?.path ?? "README")
                    .textCase(nil)
            }
        }
    }

    /// Blocks of the README shown on the home: the title, its badges and a
    /// paragraph or two (cut sooner by `readmePreviewHeight`).
    private static var readmePreviewBlocks: Int { 6 }

    /// The README preview's height before it fades out.
    private static var readmePreviewHeight: CGFloat { 340 }

    // MARK: - Open

    @ViewBuilder
    private func buildOpenSection() -> some View {
        if let url = CodeHostWebURL.sanitized(repository.webURL) {
            Section {
                StackExternalLink(
                    title: CodeBrowsingCopy.openOn(repository.host),
                    systemImage: "safari",
                    destination: url,
                    button: .openRepository,
                    screen: .codeRepositoryHome
                )
            }
        }
    }
}
