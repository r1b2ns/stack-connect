import SwiftUI
import Markdown

/// Reads Markdown written on a code host (a README, a pull request
/// description, a comment, release notes) into `StackMarkdownBlock`s with
/// Apple's swift-markdown (cmark-gfm: tables, task lists, strikethrough,
/// autolinks). Links and images go through `resolver`; HTML is reduced to
/// its images, line breaks, links and inline styles (`StackMarkdownHTML`),
/// never shown raw.
enum StackMarkdownParser {

    static func blocks(from markdown: String, resolver: any StackMarkdownResolving) -> [StackMarkdownBlock] {
        let document = Document(parsing: markdown)
        var builder = Builder(resolver: resolver)
        return builder.blocks(of: document.children)
    }

    // MARK: - Builder

    /// The inline style in effect while walking a paragraph.
    struct Style: Equatable {
        var intent: InlinePresentationIntent = []
        var link: URL?
    }

    /// A paragraph's content before grouping: styled text or an image.
    enum Piece {
        case text(AttributedString)
        case image(StackMarkdownImage)
    }

    private struct Builder {
        let resolver: any StackMarkdownResolving
        /// Styles opened by inline HTML tags (`<b>`, `<a href>`), closed by
        /// their end tags, across the inline nodes between them.
        private var htmlStyles: [(name: String, style: Style)] = []

        init(resolver: any StackMarkdownResolving) {
            self.resolver = resolver
        }

        // MARK: Blocks

        mutating func blocks(of children: MarkupChildren) -> [StackMarkdownBlock] {
            var result: [StackMarkdownBlock] = []
            for child in children {
                result += blocks(of: child)
            }
            return result
        }

        mutating func blocks(of markup: Markup) -> [StackMarkdownBlock] {
            switch markup {
            case let heading as Heading:
                let segments = self.segments(of: heading.children)
                return segments.isEmpty ? [] : [.heading(level: heading.level, segments: segments)]
            case let paragraph as Paragraph:
                let segments = self.segments(of: paragraph.children)
                return segments.isEmpty ? [] : [.paragraph(segments)]
            case let quote as BlockQuote:
                let inner = blocks(of: quote.children)
                return inner.isEmpty ? [] : [.quote(inner)]
            case let code as CodeBlock:
                var text = code.code
                while text.hasSuffix("\n") { text.removeLast() }
                let language = code.language.flatMap { $0.isEmpty ? nil : $0 }
                return [.code(language: language, text: text)]
            case let html as HTMLBlock:
                return htmlBlocks(html.rawHTML)
            case is ThematicBreak:
                return [.rule]
            case let list as UnorderedList:
                return [.list(StackMarkdownList(isOrdered: false, items: items(of: list.listItems)))]
            case let list as OrderedList:
                return [.list(StackMarkdownList(isOrdered: true, start: Int(list.startIndex), items: items(of: list.listItems)))]
            case let table as Markdown.Table:
                return [.table(self.table(table))]
            default:
                // Anything else (a block directive): its plain text.
                let text = markup.format().trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? [] : [.paragraph([.text(AttributedString(text))])]
            }
        }

        private mutating func items(of listItems: some Sequence<ListItem>) -> [StackMarkdownList.Item] {
            listItems.map { item in
                let checkbox: Bool?
                switch item.checkbox {
                case .checked?:   checkbox = true
                case .unchecked?: checkbox = false
                case nil:         checkbox = nil
                }
                return StackMarkdownList.Item(checkbox: checkbox, blocks: blocks(of: item.children))
            }
        }

        private mutating func table(_ table: Markdown.Table) -> StackMarkdownTable {
            var header: [AttributedString] = []
            for cell in table.head.cells { header.append(cellText(cell)) }
            var rows: [[AttributedString]] = []
            for row in table.body.rows {
                var cells: [AttributedString] = []
                for cell in row.cells { cells.append(cellText(cell)) }
                rows.append(cells)
            }
            let alignments: [StackMarkdownTable.Alignment] = table.columnAlignments.map { alignment in
                switch alignment {
                case .center?:  return .center
                case .right?:   return .trailing
                default:        return .leading
                }
            }
            return StackMarkdownTable(header: header, rows: rows, alignments: alignments)
        }

        /// A table cell's text; its images read as their alt text.
        private mutating func cellText(_ cell: Markdown.Table.Cell) -> AttributedString {
            var text = AttributedString()
            for piece in pieces(of: cell.children, style: Style()) {
                switch piece {
                case .text(let run):    text += run
                case .image(let image): text += AttributedString(image.alt)
                }
            }
            return Self.trimmed(text)
        }

        // MARK: HTML blocks

        /// An HTML block: `<h1>`…`<h6>` become headings, other block tags
        /// split paragraphs, images and links are kept, the rest is text.
        mutating func htmlBlocks(_ html: String) -> [StackMarkdownBlock] {
            var result: [StackMarkdownBlock] = []
            var pieces: [Piece] = []
            var headingLevel: Int?
            var style = Style()
            var styles: [(name: String, style: Style)] = []

            func flush() {
                let segments = Self.group(pieces)
                if !segments.isEmpty {
                    if let level = headingLevel {
                        result.append(.heading(level: level, segments: segments))
                    } else {
                        result.append(.paragraph(segments))
                    }
                }
                pieces = []
            }

            for token in StackMarkdownHTML.tokens(html) {
                switch token {
                case .text(let text):
                    let collapsed = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    if !collapsed.isEmpty { pieces.append(.text(Self.styled(collapsed, style))) }
                case .open(let name, let attributes):
                    if let level = Self.headingLevel(name) {
                        flush()
                        headingLevel = level
                    } else if name == "hr" {
                        flush()
                        result.append(.rule)
                    } else if StackMarkdownHTML.blockTags.contains(name) {
                        flush()
                        if name == "summary" {
                            styles.append((name, style))
                            style.intent.insert(.stronglyEmphasized)
                        }
                    } else if let piece = htmlInline(name, attributes: attributes, style: &style, styles: &styles) {
                        pieces.append(piece)
                    }
                case .close(let name):
                    if Self.headingLevel(name) != nil {
                        flush()
                        headingLevel = nil
                    } else if StackMarkdownHTML.blockTags.contains(name) {
                        flush()
                        if name == "summary" { Self.close(name, style: &style, styles: &styles) }
                    } else {
                        Self.close(name, style: &style, styles: &styles)
                    }
                }
            }
            flush()
            return result
        }

        /// An inline tag: an image or a line break to show, or a style
        /// (link, bold, italic, code, strikethrough) opened until its end tag.
        private func htmlInline(_ name: String, attributes: [String: String], style: inout Style,
                                styles: inout [(name: String, style: Style)]) -> Piece? {
            switch name {
            case "img":
                return htmlImage(attributes, link: style.link).map(Piece.image)
            case "source":
                // `<picture>`'s sources: the `<img>` inside wins.
                return nil
            case "br":
                return .text(AttributedString("\n"))
            case "a":
                styles.append((name, style))
                if let href = attributes["href"] { style.link = resolver.link(href) }
            case "b", "strong":
                styles.append((name, style))
                style.intent.insert(.stronglyEmphasized)
            case "i", "em":
                styles.append((name, style))
                style.intent.insert(.emphasized)
            case "code", "kbd", "tt", "samp":
                styles.append((name, style))
                style.intent.insert(.code)
            case "s", "del", "strike":
                styles.append((name, style))
                style.intent.insert(.strikethrough)
            default:
                break
            }
            return nil
        }

        private func htmlImage(_ attributes: [String: String], link: URL?) -> StackMarkdownImage? {
            guard let src = attributes["src"] ?? attributes["srcset"].flatMap(StackMarkdownHTML.firstSource(ofSet:)),
                  let source = resolver.image(src) else { return nil }
            return StackMarkdownImage(source: source, alt: attributes["alt"] ?? attributes["title"] ?? "", link: link,
                                      width: StackMarkdownHTML.length(attributes["width"]),
                                      height: StackMarkdownHTML.length(attributes["height"]))
        }

        /// Restores the style from before `name`'s start tag (and any tag
        /// left open inside it).
        private static func close(_ name: String, style: inout Style, styles: inout [(name: String, style: Style)]) {
            guard let index = styles.lastIndex(where: { $0.name == name }) else { return }
            style = styles[index].style
            styles.removeSubrange(index...)
        }

        private static func headingLevel(_ name: String) -> Int? {
            guard name.count == 2, name.first == "h", let level = Int(String(name.last ?? "x")), (1...6).contains(level) else { return nil }
            return level
        }

        // MARK: Inline

        mutating func segments(of children: MarkupChildren) -> [StackMarkdownSegment] {
            Self.group(pieces(of: children, style: Style()))
        }

        mutating func pieces(of children: MarkupChildren, style: Style) -> [Piece] {
            var result: [Piece] = []
            for child in children {
                result += pieces(of: child, style: style)
            }
            return result
        }

        mutating func pieces(of markup: Markup, style: Style) -> [Piece] {
            // Inline HTML tags (`<b>`, `<a href>`) style the nodes after them.
            let style = htmlStyles.last.map { merged(style, $0.style) } ?? style
            switch markup {
            case let text as Markdown.Text:
                return [.text(Self.styled(text.string, style))]
            case let emphasis as Emphasis:
                return pieces(of: emphasis.children, style: adding(.emphasized, to: style))
            case let strong as Strong:
                return pieces(of: strong.children, style: adding(.stronglyEmphasized, to: style))
            case let strike as Strikethrough:
                return pieces(of: strike.children, style: adding(.strikethrough, to: style))
            case let code as InlineCode:
                return [.text(Self.styled(code.code, adding(.code, to: style)))]
            case let link as Markdown.Link:
                var linked = style
                linked.link = link.destination.flatMap { StackMarkdownAddress.isAnchor($0) ? nil : resolver.link($0) }
                return pieces(of: link.children, style: linked)
            case let image as Markdown.Image:
                let alt = image.plainText
                guard let source = image.source.flatMap(resolver.image) else {
                    return alt.isEmpty ? [] : [.text(Self.styled(alt, style))]
                }
                return [.image(StackMarkdownImage(source: source, alt: alt, link: style.link))]
            case is SoftBreak:
                return [.text(Self.styled(" ", style))]
            case is LineBreak:
                return [.text(AttributedString("\n"))]
            case let html as InlineHTML:
                return inlineHTML(html.rawHTML, style: style)
            case let symbol as SymbolLink:
                return [.text(Self.styled(symbol.destination ?? "", adding(.code, to: style)))]
            default:
                let text = markup.format()
                return text.isEmpty ? [] : [.text(Self.styled(text, style))]
            }
        }

        /// One inline HTML tag (cmark gives each tag its own node).
        private mutating func inlineHTML(_ html: String, style: Style) -> [Piece] {
            var result: [Piece] = []
            for token in StackMarkdownHTML.tokens(html) {
                switch token {
                case .text(let text):
                    if !text.isEmpty { result.append(.text(Self.styled(text, style))) }
                case .open(let name, let attributes):
                    var current = htmlStyles.last?.style ?? Style()
                    var stack = htmlStyles
                    if let piece = htmlInline(name, attributes: attributes, style: &current, styles: &stack) {
                        if case .image(var image) = piece, image.link == nil {
                            image.link = style.link
                            result.append(.image(image))
                        } else {
                            result.append(piece)
                        }
                    } else if stack.count > htmlStyles.count {
                        htmlStyles.append((name, current))
                    }
                case .close(let name):
                    if let index = htmlStyles.lastIndex(where: { $0.name == name }) {
                        htmlStyles.removeSubrange(index...)
                    }
                }
            }
            return result
        }

        private func adding(_ intent: InlinePresentationIntent, to style: Style) -> Style {
            var style = style
            style.intent.insert(intent)
            return style
        }

        private func merged(_ base: Style, _ html: Style) -> Style {
            Style(intent: base.intent.union(html.intent), link: base.link ?? html.link)
        }

        // MARK: Grouping

        /// Text pieces joined, images side by side: consecutive images
        /// (whitespace and line breaks between them ignored) make one
        /// `.images` run, text around them its own `.text`.
        static func group(_ pieces: [Piece]) -> [StackMarkdownSegment] {
            var segments: [StackMarkdownSegment] = []
            var text = AttributedString()
            var images: [StackMarkdownImage] = []

            func flushText() {
                let trimmed = Self.trimmed(text)
                if !trimmed.characters.isEmpty { segments.append(.text(trimmed)) }
                text = AttributedString()
            }
            func flushImages() {
                if !images.isEmpty { segments.append(.images(images)) }
                images = []
            }

            for piece in pieces {
                switch piece {
                case .image(let image):
                    if !Self.trimmed(text).characters.isEmpty { flushText() } else { text = AttributedString() }
                    images.append(image)
                case .text(let run):
                    if !images.isEmpty, String(run.characters).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        continue
                    }
                    flushImages()
                    text += run
                }
            }
            flushImages()
            flushText()
            return segments
        }

        /// `text` without leading and trailing whitespace and newlines.
        static func trimmed(_ text: AttributedString) -> AttributedString {
            var text = text
            while let first = text.characters.first, first.isWhitespace || first.isNewline {
                text.removeSubrange(text.startIndex..<text.characters.index(after: text.startIndex))
            }
            while let last = text.characters.last, last.isWhitespace || last.isNewline {
                text.removeSubrange(text.characters.index(before: text.endIndex)..<text.endIndex)
            }
            return text
        }

        /// `string` with `style`: presentation intents (bold, italic, code,
        /// strikethrough) the views draw, a link underlined.
        static func styled(_ string: String, _ style: Style) -> AttributedString {
            var text = AttributedString(string)
            if !style.intent.isEmpty { text.inlinePresentationIntent = style.intent }
            if let link = style.link {
                text.link = link
                text[AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] = .single
            }
            return text
        }
    }
}
