import SwiftUI

// MARK: - Factory

/// The README the repository home already read, in full. Nothing to load:
/// no view model (the home owns the read).
@MainActor
struct CodeReadmeViewFactory {
    static func build(readme: CodeReadme, repository: CodeRepository) -> some View {
        CodeReadmeView(readme: readme, repository: repository)
    }
}

// MARK: - View

/// A repository's README (plan `code-repositories-and-feed.md`, Main board's
/// "Read Full README"): rendered Markdown, then "Open on GitHub".
struct CodeReadmeView: View {

    let readme: CodeReadme
    let repository: CodeRepository

    var body: some View {
        List {
            Section {
                StackMarkdownText(markdown: readme.text, font: .body)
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
