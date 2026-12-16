import SwiftUI

/// A Markdown file of a repository (its README) rendered with relative
/// links and images resolved against the file's folder at `ref`
/// (`CodeMarkdownResolver`); relative images load through the account's
/// content API, so private repositories show them too. One image loader
/// (and cache) per view: give it `.id(ref)` when the ref can change.
struct CodeRepositoryMarkdown: View {

    let markdown: String
    let repository: CodeRepository
    /// The README's path ("README.md", "docs/README.md").
    let documentPath: String
    /// The branch or tag the file was read at; `nil`: the default branch.
    let ref: CodeRef?
    var font: Font = .body
    var scale: StackMarkdownScale = .document
    var maxBlocks: Int? = nil
    var maxHeight: CGFloat? = nil

    @State private var imageLoader: StackMarkdownImageLoader

    init(markdown: String, repository: CodeRepository, documentPath: String, ref: CodeRef?, account: AccountModel?,
         font: Font = .body, scale: StackMarkdownScale = .document, maxBlocks: Int? = nil, maxHeight: CGFloat? = nil) {
        self.markdown = markdown
        self.repository = repository
        self.documentPath = documentPath
        self.ref = ref
        self.font = font
        self.scale = scale
        self.maxBlocks = maxBlocks
        self.maxHeight = maxHeight
        _imageLoader = State(initialValue: account.map { .repository(repository, ref: ref, account: $0) } ?? .shared)
    }

    var body: some View {
        StackMarkdownText(markdown: markdown, font: font, maxBlocks: maxBlocks, maxHeight: maxHeight, scale: scale,
                          resolver: CodeMarkdownResolver(repository: repository, ref: ref, documentPath: documentPath))
            .environment(\.stackMarkdownImageLoader, imageLoader)
    }
}
