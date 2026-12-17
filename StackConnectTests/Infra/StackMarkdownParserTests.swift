import XCTest
import SwiftUI
@testable import StackConnect

/// The Markdown renderer's model (`StackMarkdownParser` on swift-markdown):
/// GitHub flavoured blocks, inline styles, links and images (Markdown,
/// linked badges, HTML `<img>` / `<picture>`), HTML stripping, address
/// helpers and the preview cut.
final class StackMarkdownParserTests: XCTestCase {

    private func blocks(_ markdown: String, resolver: any StackMarkdownResolving = StackMarkdownWebResolver()) -> [StackMarkdownBlock] {
        StackMarkdownParser.blocks(from: markdown, resolver: resolver)
    }

    private func text(_ segments: [StackMarkdownSegment]) -> String {
        segments.compactMap { segment -> String? in
            if case .text(let text) = segment { return String(text.characters) }
            return nil
        }.joined(separator: "|")
    }

    private func images(_ segments: [StackMarkdownSegment]) -> [StackMarkdownImage] {
        segments.flatMap { segment -> [StackMarkdownImage] in
            if case .images(let images) = segment { return images }
            return []
        }
    }

    private func segments(_ block: StackMarkdownBlock?) -> [StackMarkdownSegment] {
        switch block {
        case .heading(_, let segments)?: return segments
        case .paragraph(let segments)?:  return segments
        default:                         return []
        }
    }

    // MARK: - Blocks

    func testHeadingsParagraphsCodeQuotesAndRules() {
        let result = blocks("""
        # Title
        Some *text*
        continued.

        ## Section

        ```swift
        let a = 1
        ```

        > Quoted

        ---
        """)

        XCTAssertEqual(result.count, 6)
        guard case .heading(1, let title) = result[0] else { return XCTFail("\(result[0])") }
        XCTAssertEqual(text(title), "Title")
        XCTAssertEqual(text(segments(result[1])), "Some text continued.", "A soft break is a space")
        guard case .heading(2, _) = result[2] else { return XCTFail("\(result[2])") }
        XCTAssertEqual(result[3], .code(language: "swift", text: "let a = 1"))
        guard case .quote(let quoted) = result[4] else { return XCTFail("\(result[4])") }
        XCTAssertEqual(text(segments(quoted.first)), "Quoted")
        XCTAssertEqual(result[5], .rule)
    }

    func testNestedOrderedAndTaskLists() throws {
        let result = blocks("""
        3. Third
        4. Fourth
           - nested
        - [x] Done
        - [ ] Todo
        """)

        guard case .list(let ordered) = result.first else { return XCTFail("\(result)") }
        XCTAssertTrue(ordered.isOrdered)
        XCTAssertEqual(ordered.start, 3)
        XCTAssertEqual(ordered.items.count, 2)
        guard case .list(let nested)? = ordered.items[1].blocks.last else { return XCTFail("Nested list") }
        XCTAssertFalse(nested.isOrdered)
        XCTAssertEqual(text(segments(nested.items.first?.blocks.first)), "nested")

        guard case .list(let tasks) = try XCTUnwrap(result.last) else { return XCTFail("\(result)") }
        XCTAssertEqual(tasks.items.map(\.checkbox), [true, false])
        XCTAssertEqual(text(segments(tasks.items.first?.blocks.first)), "Done")
    }

    func testTablesKeepAlignmentsAndCells() {
        let result = blocks("""
        | Name | Count | Note |
        |:-----|:-----:|-----:|
        | a | **1** | x |
        | b | 2 |
        """)

        guard case .table(let table) = result.first else { return XCTFail("\(result)") }
        XCTAssertEqual(table.header.map { String($0.characters) }, ["Name", "Count", "Note"])
        XCTAssertEqual(table.alignments, [.leading, .center, .trailing])
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.rows[0].map { String($0.characters) }, ["a", "1", "x"])
        XCTAssertEqual(table.columnCount, 3)
    }

    // MARK: - Inline

    func testInlineStylesBecomePresentationIntents() throws {
        let paragraph = segments(blocks("**bold** *italic* ~~gone~~ `code`").first)
        guard case .text(let text) = try XCTUnwrap(paragraph.first) else { return XCTFail("\(paragraph)") }

        let intents = text.runs.compactMap { run -> (String, InlinePresentationIntent)? in
            guard let intent = run.inlinePresentationIntent else { return nil }
            return (String(text[run.range].characters), intent)
        }
        XCTAssertTrue(intents.contains { $0.0 == "bold" && $0.1.contains(.stronglyEmphasized) })
        XCTAssertTrue(intents.contains { $0.0 == "italic" && $0.1.contains(.emphasized) })
        XCTAssertTrue(intents.contains { $0.0 == "gone" && $0.1.contains(.strikethrough) })
        XCTAssertTrue(intents.contains { $0.0 == "code" && $0.1.contains(.code) })
    }

    func testOnlySafeLinksAreKeptAndAnchorsAreText() throws {
        let paragraph = segments(blocks("[site](https://example.com) [bad](javascript:alert(1)) [top](#install) <https://auto.example.com>").first)
        guard case .text(let text) = try XCTUnwrap(paragraph.first) else { return XCTFail("\(paragraph)") }

        let links = text.runs.compactMap(\.link).map(\.absoluteString)
        XCTAssertEqual(Set(links), ["https://example.com", "https://auto.example.com"])
        XCTAssertTrue(String(text.characters).contains("bad"), "An unsafe link keeps its text")
        XCTAssertTrue(String(text.characters).contains("top"), "An anchor keeps its text")
    }

    // MARK: - Images

    func testLinkedBadgesAreOneImageRunWithTheirLinks() {
        let result = blocks("""
        [![license](https://img.shields.io/badge/license-MIT-blue.svg)](https://opensource.org/MIT) ![ci](https://example.com/ci.png)

        Text after.
        """)

        let badges = images(segments(result.first))
        XCTAssertEqual(badges.count, 2, "Whitespace between images keeps one run")
        XCTAssertEqual(badges[0].alt, "license")
        XCTAssertEqual(badges[0].link?.absoluteString, "https://opensource.org/MIT")
        XCTAssertEqual(badges[0].source, .remote(URL(string: "https://raster.shields.io/badge/license-MIT-blue.png")!),
                       "shields.io SVG badges load as PNG")
        XCTAssertFalse(badges[0].isVector)
        XCTAssertNil(badges[1].link)
        XCTAssertEqual(text(segments(result.last)), "Text after.")
    }

    func testTextAroundAnImageSplitsIntoSegments() {
        let paragraph = segments(blocks("Before ![shot](https://example.com/a.png) after").first)

        XCTAssertEqual(paragraph.count, 3)
        XCTAssertEqual(text(paragraph), "Before|after")
        XCTAssertEqual(images(paragraph).map(\.alt), ["shot"])
    }

    func testHTMLImagesWithSizesLinksAndPicture() {
        let result = blocks("""
        <p align="center">
          <a href="https://example.com/app"><img src="https://example.com/logo.png" width="120px" height="40" alt="Logo"></a>
        </p>

        <picture>
          <source media="(prefers-color-scheme: dark)" srcset="https://example.com/dark.png">
          <img src="https://example.com/light.png" alt="Shot">
        </picture>
        """)

        let all = result.flatMap { images(segments($0)) }
        XCTAssertEqual(all.map(\.alt), ["Logo", "Shot"])
        XCTAssertEqual(all[0].width, 120)
        XCTAssertEqual(all[0].height, 40)
        XCTAssertEqual(all[0].link?.absoluteString, "https://example.com/app")
        XCTAssertEqual(all[1].source, .remote(URL(string: "https://example.com/light.png")!), "The <img> of a <picture> wins")
    }

    func testHTMLIsStrippedNeverShownRaw() {
        let result = blocks("""
        <!-- hidden -->
        <h2 align="center">Install &amp; run</h2>
        <div><span class="x">Plain</span> <b>bold</b><br>next &lt;line&gt;</div>

        <details>
        <summary>More</summary>

        Hidden text.

        </details>
        """)

        let rendered = result.map { text(segments($0)) }
        for tag in ["<h2", "<div", "<span", "<b>", "<br", "<details", "<summary", "<!--"] {
            XCTAssertFalse(rendered.joined().contains(tag), "No \(tag) left: \(rendered)")
        }
        guard case .heading(2, _) = result.first else { return XCTFail("An HTML heading is a heading: \(result)") }
        XCTAssertEqual(rendered.first, "Install & run")
        XCTAssertTrue(rendered.contains("Plain bold\nnext <line>"), "\(rendered)")
        XCTAssertTrue(rendered.contains("More"))
        XCTAssertTrue(rendered.contains("Hidden text."))
    }

    func testInlineHTMLStylesAndBreaks() throws {
        let paragraph = segments(blocks("Press <kbd>⌘K</kbd> to <b>search</b><br>now").first)
        guard case .text(let text) = try XCTUnwrap(paragraph.first) else { return XCTFail("\(paragraph)") }

        XCTAssertEqual(String(text.characters), "Press ⌘K to search\nnow")
        let bold = text.runs.first { String(text[$0.range].characters) == "search" }
        XCTAssertEqual(bold?.inlinePresentationIntent?.contains(.stronglyEmphasized), true)
    }

    func testAnSVGOtherThanShieldsIsVector() {
        let image = images(segments(blocks("![ci](https://github.com/o/r/actions/workflows/ci.yml/badge.svg)").first)).first

        XCTAssertEqual(image?.isVector, true)
    }

    func testEntitiesDecode() {
        XCTAssertEqual(StackMarkdownHTML.decodeEntities("a &amp; b &#169; &#x2603; &nbsp;&unknown;"), "a & b © ☃ \u{00A0}&unknown;")
    }

    // MARK: - Preview

    func testPreviewKeepsTheFirstBlocks() {
        let document = StackMarkdownDocument(markdown: "# A\n\nB\n\nC\n\nD")

        XCTAssertEqual(document.blocks.count, 4)
        XCTAssertEqual(document.preview(maxBlocks: 2).blocks, Array(document.blocks.prefix(2)))
        XCTAssertTrue(document.isTruncated(maxBlocks: 2))
        XCTAssertFalse(document.isTruncated(maxBlocks: 4))
        XCTAssertFalse(document.isTruncated(maxBlocks: nil))
        XCTAssertEqual(document.preview(maxBlocks: nil), document)
    }

    // MARK: - Addresses

    func testRepositoryPathsResolveAgainstTheDocumentFolder() {
        XCTAssertEqual(StackMarkdownAddress.repositoryPath("img/a.png", from: "docs"), "docs/img/a.png")
        XCTAssertEqual(StackMarkdownAddress.repositoryPath("./a.png", from: ""), "a.png")
        XCTAssertEqual(StackMarkdownAddress.repositoryPath("../a.png", from: "docs/guide"), "docs/a.png")
        XCTAssertEqual(StackMarkdownAddress.repositoryPath("/root.png", from: "docs"), "root.png")
        XCTAssertEqual(StackMarkdownAddress.repositoryPath("../../../x.md", from: "docs"), "x.md", "Never above the root")
        XCTAssertEqual(StackMarkdownAddress.repositoryPath("My%20Docs/a.md?raw=true#top", from: ""), "My Docs/a.md")
        XCTAssertNil(StackMarkdownAddress.repositoryPath("#anchor", from: "docs"))
    }

    func testAbsoluteAddresses() {
        XCTAssertEqual(StackMarkdownAddress.absolute("//cdn.example.com/a.png")?.absoluteString, "https://cdn.example.com/a.png")
        XCTAssertNil(StackMarkdownAddress.absolute("docs/a.png"))
        XCTAssertEqual(StackMarkdownAddress.rasterized(URL(string: "https://img.shields.io/github/stars/o/r")!).absoluteString,
                       "https://raster.shields.io/github/stars/o/r")
        XCTAssertEqual(StackMarkdownAddress.rasterized(URL(string: "https://example.com/a.svg")!).absoluteString, "https://example.com/a.svg")
    }

    func testTheWebResolverDropsRelativeAddresses() {
        let resolver = StackMarkdownWebResolver()

        XCTAssertNil(resolver.link("docs/a.md"))
        XCTAssertNil(resolver.image("docs/a.png"))
        XCTAssertNil(resolver.link("mailto:a@example.com"), "Only http(s)")
    }
}
