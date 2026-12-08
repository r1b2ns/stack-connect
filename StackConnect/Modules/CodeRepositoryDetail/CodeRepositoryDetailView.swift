import SwiftUI

// MARK: - Factory

@MainActor
struct CodeRepositoryDetailViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodeRepositoryDetailEntry(repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeRepositoryDetailEntry: View {
    @StateObject private var viewModel: CodeRepositoryDetailViewModel

    init(repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeRepositoryDetailViewModel(repository: repository, account: account))
    }

    var body: some View {
        CodeRepositoryDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository: what it is, its latest CI run and its open pull / merge
/// requests. Rows open the host's page in the browser.
struct CodeRepositoryDetailView<ViewModel: CodeRepositoryDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.openURL) private var openURL

    private var state: CodeRepositoryDetailUiState { viewModel.uiState }
    private var repository: CodeRepository { state.repository }

    var body: some View {
        List {
            buildHeaderSection()
            buildRunSection()
            buildPullRequestsSection()
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(repository.name)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeRepositoryDetail)
        .task { await viewModel.load() }
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            HStack(spacing: 12) {
                StackIconTile(systemName: repository.host.providerType.iconName, color: repository.host.providerType.color, size: 44, font: .title3)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repository.name)
                        .font(.headline)
                    Text(repository.fullPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            if let summary = repository.summary, !summary.isEmpty {
                Text(summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let branch = repository.defaultBranch {
                LabeledContent(String(localized: "Default Branch", comment: "Code host repository: its default branch.")) {
                    Text(branch)
                }
            }
            LabeledContent(String(localized: "Visibility", comment: "Code host repository: public, private or internal.")) {
                Text(repository.visibility.title)
            }
            if let date = repository.lastActivityAt {
                LabeledContent(String(localized: "Last Activity", comment: "Code host repository: when it last changed.")) {
                    // A relative date ("3 hours ago"), as the run and pull
                    // request rows; `style: .relative` reads as a duration.
                    Text(date.formatted(.relative(presentation: .named)))
                }
            }
        }
    }

    // MARK: - Latest run

    @ViewBuilder
    private func buildRunSection() -> some View {
        Section {
            if let run = state.latestRun {
                buildRunRow(run)
            } else if let error = state.runError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else if state.isLoading || !state.hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else {
                Text("No runs on this branch yet.", comment: "Code host repository: no CI run on the default branch.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Latest Run", comment: "Code host repository: section with the latest CI run of the default branch.")
        }
    }

    private func buildRunRow(_ run: CodePipelineRun) -> some View {
        StackTrackedButton(.pipelineRun, on: .codeRepositoryDetail) {
            if let url = CodeHostWebURL.sanitized(run.webURL) { openURL(url) }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(run.name ?? run.id)
                        .font(.body)
                        .lineLimit(1)
                    Text(runDetail(run))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                StackPipelineStatusPill(status: run.status)
                if CodeHostWebURL.sanitized(run.webURL) != nil {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .disabled(CodeHostWebURL.sanitized(run.webURL) == nil)
        .accessibilityIdentifier("codeRepositoryDetail.latestRun")
    }

    /// "main · 3 min ago" (the start of the run).
    private func runDetail(_ run: CodePipelineRun) -> String {
        var parts: [String] = []
        if let branch = run.branch { parts.append(branch) }
        if let date = run.finishedAt ?? run.startedAt {
            parts.append(date.formatted(.relative(presentation: .named)))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Pull requests

    @ViewBuilder
    private func buildPullRequestsSection() -> some View {
        Section {
            if let error = state.pullRequestsError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            } else if !state.hasLoaded {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if state.pullRequests.isEmpty {
                Text("Nothing open.", comment: "Code host repository: no open pull / merge request.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.pullRequests) { pull in
                    buildPullRequestRow(pull)
                }
            }
        } header: {
            Text(repository.host.pullRequestsTitle)
        }
    }

    private func buildPullRequestRow(_ pull: CodePullRequest) -> some View {
        StackTrackedButton(.pullRequest, on: .codeRepositoryDetail) {
            if let url = CodeHostWebURL.sanitized(pull.webURL) { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(pull.title)
                            .font(.body)
                            .lineLimit(2)
                        if pull.isDraft {
                            StackCapsuleBadge(title: String(localized: "Draft", comment: "Code host: a draft pull / merge request."), color: .gray)
                        }
                    }
                    Text(pullDetail(pull))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right.square")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .disabled(CodeHostWebURL.sanitized(pull.webURL) == nil)
    }

    /// "#42 · octocat · 2 days ago".
    private func pullDetail(_ pull: CodePullRequest) -> String {
        var parts = ["#\(pull.number)"]
        if let author = pull.author { parts.append(author) }
        if let date = pull.createdAt { parts.append(date.formatted(.relative(presentation: .named))) }
        return parts.joined(separator: " · ")
    }

    // MARK: - Open

    @ViewBuilder
    private func buildOpenSection() -> some View {
        if let url = CodeHostWebURL.sanitized(repository.webURL) {
            Section {
                StackExternalLink(
                    title: String(localized: "Open on \(repository.host.displayName)",
                                  comment: "Code host repository: opens it in the browser. The placeholder is GitHub, GitLab or Azure DevOps."),
                    systemImage: "safari",
                    destination: url,
                    button: .openRepository,
                    screen: .codeRepositoryDetail
                )
            }
        }
    }
}

// MARK: - Visibility

extension CodeRepositoryVisibility {
    var title: String {
        switch self {
        case .public:   return String(localized: "Public", comment: "Code host repository visibility.")
        case .private:  return String(localized: "Private", comment: "Code host: a private repository.")
        case .internal: return String(localized: "Internal", comment: "Code host repository visibility: visible to every signed-in user of the instance.")
        }
    }
}
