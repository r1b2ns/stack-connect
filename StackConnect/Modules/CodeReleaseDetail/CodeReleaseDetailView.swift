import SwiftUI

// MARK: - Factory

@MainActor
struct CodeReleaseDetailViewFactory {
    static func build(release: CodeRelease, repository: CodeRepository, account: AccountModel) -> some View {
        CodeReleaseDetailEntry(release: release, repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeReleaseDetailEntry: View {
    @StateObject private var viewModel: CodeReleaseDetailViewModel

    init(release: CodeRelease, repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeReleaseDetailViewModel(release: release, repository: repository, account: account))
    }

    var body: some View {
        CodeReleaseDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// One release (Release board): header (repository, title, state badge, who
/// and when), notes, files, the tag (its commits) and "Open on GitHub".
struct CodeReleaseDetailView<ViewModel: CodeReleaseDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var state: CodeReleaseDetailUiState { viewModel.uiState }
    private var release: CodeRelease { state.release }

    private var errorReportContext: ErrorReportContext {
        ErrorReportContext(screen: CodeDiscoveryCopy.releaseTitle, account: state.account, appName: state.repository.fullPath)
    }

    var body: some View {
        List {
            buildHeaderSection()
            if let error = state.error {
                StackInlineErrorSection(message: error, reportContext: errorReportContext)
            }
            buildNotesSection()
            buildFilesSection()
            buildTagSection()
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(CodeDiscoveryCopy.releaseTitle)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeReleaseDetail)
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(state.repository.fullPath)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(release.title)
                        .font(.title.bold())
                    if let badge = CodeReleaseBadge(release: release) {
                        StackCapsuleBadge(title: badge.title, color: badge.color)
                    }
                }
                if let line = state.publishedLine {
                    Text(line)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("codeReleaseDetail.header")
        }
    }

    // MARK: - Notes

    private func buildNotesSection() -> some View {
        Section {
            if let notes = state.notes {
                StackMarkdownText(markdown: notes, font: .subheadline, maxBlocks: state.visibleNoteBlocks)
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("codeReleaseDetail.notes")
                if state.canCollapseNotes {
                    StackTrackedButton(.releaseNotesToggle, on: .codeReleaseDetail) {
                        withAnimation { viewModel.toggleNotes() }
                    } label: {
                        Text(state.isNotesExpanded ? CodeDiscoveryCopy.showLess : CodeDiscoveryCopy.readAll)
                    }
                    .accessibilityIdentifier("codeReleaseDetail.toggleNotes")
                }
            } else {
                Text(CodeDiscoveryCopy.noNotes)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeReleaseDetail.noNotes")
            }
        } header: {
            Text(CodeDiscoveryCopy.notes)
        }
    }

    // MARK: - Files

    @ViewBuilder
    private func buildFilesSection() -> some View {
        let assets = state.assets
        if !assets.isEmpty {
            Section {
                ForEach(assets) { asset in
                    buildAssetRow(asset)
                }
            } header: {
                Text(verbatim: "\(CodeDiscoveryCopy.files) · \(assets.count.formatted())")
            } footer: {
                Text(CodeDiscoveryCopy.filesFooter)
            }
        }
    }

    @ViewBuilder
    private func buildAssetRow(_ asset: CodeReleaseAsset) -> some View {
        let row = StackListRow(icon: "arrow.down", iconColor: asset.isSourceArchive ? .gray : .orange,
                               title: Self.title(of: asset), value: Self.size(of: asset), opensExternally: true)
        if let url = CodeHostWebURL.sanitized(asset.downloadURL) {
            Link(destination: url) {
                row.contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .trackOpenURL(.releaseAsset, on: .codeReleaseDetail)
            .accessibilityIdentifier("codeReleaseDetail.asset")
        } else {
            row
                .disabled(true)
                .accessibilityIdentifier("codeReleaseDetail.asset")
        }
    }

    /// The file name, or "Source code (zip)" for a generated archive.
    static func title(of asset: CodeReleaseAsset) -> String {
        asset.isSourceArchive ? CodeDiscoveryCopy.sourceCode(asset.name) : asset.name
    }

    /// "48 MB", when the host says.
    static func size(of asset: CodeReleaseAsset) -> String? {
        asset.size.map { Int64($0).formatted(.byteCount(style: .file)) }
    }

    // MARK: - Tag

    private func buildTagSection() -> some View {
        Section {
            StackTrackedButton(.codeReleaseTag, on: .codeReleaseDetail) {
                coordinator.navigateToCodeCommits(repository: state.repository, account: state.account, ref: .tag(release.tagName))
            } label: {
                StackListRow(icon: "tag", iconColor: .brown, title: CodeBrowsingCopy.tag(release.tagName),
                             value: release.commitSHA.map(CodeCommitRow.shortSHA))
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("codeReleaseDetail.tag")
        }
    }

    // MARK: - Open

    @ViewBuilder
    private func buildOpenSection() -> some View {
        if let url = CodeHostWebURL.sanitized(release.webURL ?? state.repository.webURL) {
            Section {
                StackExternalLink(
                    title: CodeBrowsingCopy.openOn(state.repository.host),
                    systemImage: "safari",
                    destination: url,
                    button: .openRepository,
                    screen: .codeReleaseDetail,
                    linkIdentifier: "codeReleaseDetail.openOnHost"
                )
            }
        }
    }
}
