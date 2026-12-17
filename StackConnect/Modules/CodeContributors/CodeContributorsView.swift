import SwiftUI

// MARK: - Factory

@MainActor
struct CodeContributorsViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodeContributorsEntry(repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeContributorsEntry: View {
    @StateObject private var viewModel: CodeContributorsViewModel

    init(repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeContributorsViewModel(repository: repository, account: account))
    }

    var body: some View {
        CodeContributorsView(viewModel: viewModel)
    }
}

// MARK: - View

/// A repository's contributors, pushed from the repository home's
/// Contributors row (GitHub, GitLab): avatar, name, commit count; a row opens
/// the person's host profile in the browser.
struct CodeContributorsView<ViewModel: CodeContributorsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: CodeContributorsUiState { viewModel.uiState }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeDiscoveryCopy.contributors, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        StackLoadableContent(
            isLoading: state.isLoading,
            hasContent: !state.contributors.isEmpty,
            error: state.error,
            errorReportContext: errorReportContext,
            onRetry: { Task { await viewModel.refresh() } }
        ) {
            buildList()
        }
        .navigationTitle(CodeDiscoveryCopy.contributors)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeContributors)
        .task { await viewModel.load() }
    }

    private func buildList() -> some View {
        List {
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildContributorsSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.refresh() }
    }

    @ViewBuilder
    private func buildContributorsSection() -> some View {
        if state.contributors.isEmpty {
            if state.hasLoaded, state.error == nil {
                Section {
                    Text(CodeDiscoveryCopy.noContributors)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("codeContributors.empty")
                }
            }
        } else {
            Section {
                ForEach(state.contributors) { contributor in
                    buildRow(contributor)
                }
            } footer: {
                Text(CodeDiscoveryCopy.contributorsFooter)
            }
        }
    }

    @ViewBuilder
    private func buildRow(_ contributor: CodeContributor) -> some View {
        let name = contributor.displayName.flatMap { $0.isEmpty ? nil : $0 }
        let url = CodeHostWebURL.sanitized(contributor.webURL)
        let row = StackPersonRow(
            avatar: StackAvatar(initials: CodeCommitRow.initials(of: name ?? contributor.login),
                                tint: CodeCommitRow.tint(of: contributor.login)),
            title: name ?? contributor.login,
            subtitle: name == nil ? CodeDiscoveryCopy.commitCount(contributor.contributions)
                : "\(contributor.login) · \(CodeDiscoveryCopy.commitCount(contributor.contributions))",
            showsChevron: false
        )
        if let url {
            Link(destination: url) {
                row.contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .trackOpenURL(.codeContributor, on: .codeContributors)
            .accessibilityIdentifier("codeContributor.row")
        } else {
            row
                .accessibilityIdentifier("codeContributor.row")
        }
    }
}
