import SwiftUI

// MARK: - Blocks

/// A Markdown document read for display (`StackMarkdownParser`): GitHub
/// flavoured blocks whose inline text is already styled (`AttributedString`
/// with bold, italic, strikethrough, code and safe links) and whose images
/// are resolved (`StackMarkdownImage`). Rendered by `StackMarkdownView`.
indirect enum StackMarkdownBlock: Hashable {
    /// `level` 1…6.
    case heading(level: Int, segments: [StackMarkdownSegment])
    case paragraph([StackMarkdownSegment])
    case list(StackMarkdownList)
    case quote([StackMarkdownBlock])
    /// A fenced or indented code block; `language` from the fence info.
    case code(language: String?, text: String)
    case table(StackMarkdownTable)
    case rule
}

/// A run of a paragraph or heading: styled text, or images shown side by
/// side (badges) or alone (a screenshot), wrapping to the width.
enum StackMarkdownSegment: Hashable {
    case text(AttributedString)
    case images([StackMarkdownImage])
}

struct StackMarkdownList: Hashable {
    struct Item: Hashable {
        /// `nil`: not a task; else whether it's ticked (`- [x]`).
        var checkbox: Bool?
        var blocks: [StackMarkdownBlock]
    }

    var isOrdered: Bool
    /// The first number of an ordered list.
    var start: Int = 1
    var items: [Item]
}

struct StackMarkdownTable: Hashable {
    enum Alignment: Hashable {
        case leading, center, trailing
    }

    var header: [AttributedString]
    var rows: [[AttributedString]]
    var alignments: [Alignment]

    var columnCount: Int { max(header.count, rows.map(\.count).max() ?? 0) }
}

// MARK: - Images

/// Where an image's bytes come from.
enum StackMarkdownImageSource: Hashable, Sendable {
    /// An absolute http(s) address (a badge, an uploaded screenshot).
    case remote(URL)
    /// A file of the repository the document belongs to, by path from its
    /// root ("docs/screenshot.png"), read through the host's API so private
    /// repositories work.
    case repository(path: String)
}

/// An image of the document: Markdown `![alt](src)` or HTML `<img>`.
struct StackMarkdownImage: Hashable, Sendable {
    let source: StackMarkdownImageSource
    /// Read by VoiceOver and shown when the image can't be.
    var alt: String
    /// The link around it (`[![badge](…)](link)`, `<a href><img></a>`).
    var link: URL?
    /// HTML `width` / `height` in points, when given.
    var width: CGFloat?
    var height: CGFloat?

    /// An SVG (other than a rewritten shields.io badge): drawn as its alt
    /// text, UIKit can't decode it.
    var isVector: Bool {
        let path: String
        switch source {
        case .remote(let url):            path = url.path
        case .repository(let filePath):   path = filePath
        }
        return path.lowercased().hasSuffix(".svg")
    }
}

// MARK: - Document

/// The blocks of a document and how to cut them for a preview.
struct StackMarkdownDocument: Hashable {
    var blocks: [StackMarkdownBlock]

    init(blocks: [StackMarkdownBlock]) {
        self.blocks = blocks
    }

    init(markdown: String, resolver: any StackMarkdownResolving = StackMarkdownWebResolver()) {
        blocks = StackMarkdownParser.blocks(from: markdown, resolver: resolver)
    }

    /// The first `maxBlocks` top-level blocks (a README card, collapsed
    /// release notes); all of them when `nil`.
    func preview(maxBlocks: Int?) -> StackMarkdownDocument {
        guard let maxBlocks else { return self }
        return StackMarkdownDocument(blocks: Array(blocks.prefix(maxBlocks)))
    }

    /// Whether `preview(maxBlocks:)` leaves blocks out.
    func isTruncated(maxBlocks: Int?) -> Bool {
        guard let maxBlocks else { return false }
        return blocks.count > maxBlocks
    }
}
