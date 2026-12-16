import SwiftUI

// MARK: - Factory

/// The README the repository home already read, in full. Nothing to load:
/// no view model (the home owns the read).
@MainActor
struct CodeReadmeViewFactory {
    static func build(readme: CodeReadme, repository: CodeRepository, account: AccountModel? = nil, ref: CodeRef? = nil) -> some View {
        CodeReadmeView(readme: readme, repository: repository, account: account, ref: ref)
    }
}

// MARK: - View

/// A repository's README (plan `code-repositories-and-feed.md`, Main board's
/// "Read Full README"): rendered Markdown (headings with rules, badges,
/// images, tables, code), then "Open on GitHub". `account` and `ref` load
/// its relative images.
struct CodeReadmeView: View {

    let readme: CodeReadme
    let repository: CodeRepository
    var account: AccountModel? = nil
    var ref: CodeRef? = nil

    var body: some View {
        List {
            Section {
                CodeRepositoryMarkdown(markdown: readme.text, repository: repository, documentPath: readme.path, ref: ref,
                                       account: account, font: .body, scale: .document)
                    .padding(.vertical, 4)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("codeReadme.content")
            }
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(Text(verbatim: readme.path))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.codeReadme)
    }

    @ViewBuilder
    private func buildOpenSection() -> some View {
        if let url = CodeHostWebURL.sanitized(readme.webURL ?? repository.webURL) {
            Section {
                StackExternalLink(
                    title: CodeBrowsingCopy.openOn(repository.host),
                    systemImage: "safari",
                    destination: url,
                    button: .openRepository,
                    screen: .codeReadme,
                    linkIdentifier: "codeReadme.openOnHost"
                )
            }
        }
    }
}
