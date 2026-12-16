import SwiftUI

// MARK: - Inline

/// One line of code host Markdown as an `AttributedString` (an issue's
/// sub-issue title): inline styles, images as links, only http(s) links.
/// Whole documents go through `StackMarkdownParser` / `StackMarkdownText`.
enum StackMarkdown {

    /// `text`'s inline Markdown: images as links, only http(s) links kept.
    /// Plain text when it doesn't parse.
    static func inline(_ text: String) -> AttributedString {
        let source = imagesAsLinks(text)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        guard var attributed = try? AttributedString(markdown: source, options: options) else {
            return AttributedString(text)
        }
        for run in attributed.runs where run.link != nil || run.imageURL != nil {
            attributed[run.range].link = CodeHostWebURL.sanitized(run.link ?? run.imageURL)
            attributed[run.range].imageURL = nil
        }
        return attributed
    }

    /// The link text of an image without alt text.
    static let imageLinkTitle = String(localized: "markdown.image", defaultValue: "Image",
                                       comment: "Markdown text (a pull request description, a comment): link text of an image without a description; images open in the browser.")

    /// `![alt](url)` → `[alt](url)` (alt "Image" when empty).
    static func imagesAsLinks(_ text: String) -> String {
        guard text.contains("![") else { return text }
        let pattern = "!\\[([^\\]]*)\\]\\(([^)\\s]+)[^)]*\\)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        var result = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: text), let altRange = Range(match.range(at: 1), in: text),
                  let urlRange = Range(match.range(at: 2), in: text) else { continue }
            let alt = text[altRange].trimmingCharacters(in: .whitespaces)
            result.replaceSubrange(whole, with: "[\(alt.isEmpty ? imageLinkTitle : alt)](\(text[urlRange]))")
        }
        return result
    }
}

// MARK: - View

/// Markdown written on a code host (a README, a pull request description,
/// a comment, release notes), parsed by `StackMarkdownParser` (Apple's
/// swift-markdown, GitHub flavoured) and drawn by `StackMarkdownView`:
/// text in `font`, links that open in the browser, images (badges, HTML
/// `<img>`, screenshots) loaded by the environment's
/// `stackMarkdownImageLoader`, code and tables scrolling sideways.
///
/// `resolver` resolves relative links and images (a README's
/// `docs/shot.png`, `CodeMarkdownResolver`); by default only absolute
/// http(s) addresses are kept. `maxBlocks` shows the first blocks only (a
/// preview), `maxHeight` cuts and fades the rest.
struct StackMarkdownText: View {

    let markdown: String
    var font: Font = .subheadline
    var maxBlocks: Int? = nil
    var maxHeight: CGFloat? = nil
    var scale: StackMarkdownScale = .compact
    var resolver: any StackMarkdownResolving = StackMarkdownWebResolver()

    var body: some View {
        let document = StackMarkdownDocument(markdown: markdown, resolver: resolver)
        StackMarkdownView(document: document.preview(maxBlocks: maxBlocks), font: font, scale: scale,
                          maxHeight: maxHeight, isTruncated: document.isTruncated(maxBlocks: maxBlocks))
    }
}

#Preview {
    ScrollView {
        StackMarkdownText(markdown: """
        # Trailhead
        [![license](https://img.shields.io/badge/license-MIT-blue.svg)](https://example.com) ![CI](https://example.com/ci.svg)

        Lets you pick a **tag** on the repository home, like a [branch](https://example.com). ~~Old~~ `code`.

        - Commits follow the tag
          - nested
        - [x] Tests
        1. First

        > Quote

        | Key | Value |
        |:----|------:|
        | a   | 1     |

        ```swift
        let tag = "v2.6.0"
        ```

        <p align="center"><img src="https://example.com/shot.png" width="200" alt="Shot"></p>
        <details><summary>More</summary>Hidden</details>
        """, font: .body, scale: .document)
        .padding()
    }
}
