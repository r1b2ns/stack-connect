import SwiftUI

// MARK: - Blocks

/// A small, safe Markdown reader for text written on a code host (a pull
/// request's description, a comment): paragraphs, headings, bullet and
/// numbered lists, quotes, fenced code blocks and tables (both shown as
/// monospaced text) and rules. Inline Markdown (bold, italic, code, links)
/// is left to `AttributedString(markdown:)`. HTML comments (pull request
/// templates) are dropped, images become links, and only http(s) links are
/// kept (`CodeHostWebURL.sanitized`); everything else is plain text.
enum StackMarkdown {

    enum Block: Hashable {
        case paragraph(String)
        /// `level` 1…6.
        case heading(String, level: Int)
        /// `marker` is "•", "1." or a checkbox ("☐", "☑").
        case listItem(String, marker: String, depth: Int)
        case quote(String)
        /// A fenced code block or a table, shown as is.
        case code(String)
        case rule
    }

    /// The blocks of `markdown`, in order.
    static func blocks(from markdown: String) -> [Block] {
        let lines = stripComments(markdown)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?
        var table: [String] = []

        func flushParagraph() {
            let text = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraph = []
        }
        func flushTable() {
            if !table.isEmpty { blocks.append(.code(table.joined(separator: "\n"))) }
            table = []
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if var open = code {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    open.append(line)
                    code = open
                }
                continue
            }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flushParagraph(); flushTable()
                code = []
                continue
            }
            if trimmed.hasPrefix("|") {
                flushParagraph()
                table.append(trimmed)
                continue
            }
            flushTable()
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if let heading = heading(trimmed) {
                flushParagraph()
                blocks.append(heading)
            } else if isRule(trimmed) {
                flushParagraph()
                blocks.append(.rule)
            } else if let item = listItem(line) {
                flushParagraph()
                blocks.append(item)
            } else if trimmed.hasPrefix(">") {
                flushParagraph()
                let text = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if case .quote(let previous)? = blocks.last {
                    blocks[blocks.count - 1] = .quote(previous + "\n" + text)
                } else {
                    blocks.append(.quote(text))
                }
            } else {
                paragraph.append(trimmed)
            }
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flushParagraph()
        flushTable()
        return blocks
    }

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

    // MARK: Parsing helpers

    private static func stripComments(_ text: String) -> String {
        text.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
    }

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

    private static func heading(_ line: String) -> Block? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes) else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "#")).trimmingCharacters(in: .whitespaces)
        return .heading(text, level: hashes)
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func listItem(_ line: String) -> Block? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let depth = min(indent / 2, 3)
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var marker: String
        var rest: Substring
        if let first = trimmed.first, "-*+".contains(first), trimmed.dropFirst().first == " " {
            marker = "•"
            rest = trimmed.dropFirst(2)
        } else {
            let digits = trimmed.prefix { $0.isNumber }
            guard !digits.isEmpty, digits.count <= 3 else { return nil }
            let after = trimmed.dropFirst(digits.count)
            guard let dot = after.first, dot == "." || dot == ")", after.dropFirst().first == " " else { return nil }
            marker = "\(digits)."
            rest = after.dropFirst(2)
        }
        let lower = rest.lowercased()
        if lower.hasPrefix("[ ] ") {
            marker = "☐"
            rest = rest.dropFirst(4)
        } else if lower.hasPrefix("[x] ") {
            marker = "☑"
            rest = rest.dropFirst(4)
        }
        return .listItem(String(rest).trimmingCharacters(in: .whitespaces), marker: marker, depth: depth)
    }
}

// MARK: - View

/// Markdown written on a code host, rendered with `StackMarkdown`: text in
/// `font`, links that open in the browser, code in a grey monospaced box.
struct StackMarkdownText: View {

    let markdown: String
    var font: Font = .subheadline
    /// Shows only the first blocks (a preview: a README on the repository
    /// home, collapsed release notes); `nil` shows them all.
    var maxBlocks: Int? = nil

    private var visibleBlocks: [StackMarkdown.Block] {
        let blocks = StackMarkdown.blocks(from: markdown)
        guard let maxBlocks else { return blocks }
        return Array(blocks.prefix(maxBlocks))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(visibleBlocks.enumerated()), id: \.offset) { _, block in
                buildBlock(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buildBlock(_ block: StackMarkdown.Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(StackMarkdown.inline(text))
                .font(font)
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let text, let level):
            Text(StackMarkdown.inline(text))
                .font(level <= 2 ? .headline : .subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        case .listItem(let text, let marker, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: marker)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(marker == "•")
                Text(StackMarkdown.inline(text))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(font)
            .padding(.leading, CGFloat(depth) * 14)
        case .quote(let text):
            Text(StackMarkdown.inline(text))
                .font(font)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 10)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color(.systemGray3))
                        .frame(width: 3)
                }
        case .code(let text):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(8)
            }
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .rule:
            Divider()
        }
    }
}

#Preview {
    StackMarkdownText(markdown: """
    ## Summary
    Lets you pick a **tag** on the repository home, like a [branch](https://example.com).

    - Commits follow the tag
    - [x] Tests
    1. First

    > Quote

    ```swift
    let tag = "v2.6.0"
    ```
    """)
    .padding()
}
