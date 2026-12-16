import SwiftUI

/// How large headings are drawn.
enum StackMarkdownScale {
    /// A whole document (README screen): H1 title-sized with a rule under
    /// H1 and H2, like the host's own page.
    case document
    /// Text inside a card or a thread (a preview, a comment).
    case compact
}

/// Renders a `StackMarkdownDocument`: headings, paragraphs with inline
/// styles and links (opened by the app's `openURL`), images (badges side by
/// side, screenshots fit to the width), lists with task boxes, quotes, code
/// and tables scrolling sideways, rules. Images load through the
/// environment's `stackMarkdownImageLoader`.
///
/// With `maxHeight` the content is cut at that height and fades out (a
/// preview card); `isTruncated` adds the fade even when the cut blocks fit.
struct StackMarkdownView: View {

    let document: StackMarkdownDocument
    var font: Font = .subheadline
    var scale: StackMarkdownScale = .compact
    var maxHeight: CGFloat? = nil
    var isTruncated = false

    @State private var contentHeight: CGFloat = 0

    private var isCut: Bool {
        guard let maxHeight else { return false }
        return isTruncated || contentHeight > maxHeight
    }

    var body: some View {
        let content = StackMarkdownBlocksView(blocks: document.blocks, font: font, scale: scale)
            .frame(maxWidth: .infinity, alignment: .leading)
        if let maxHeight {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: StackMarkdownHeightKey.self, value: proxy.size.height)
                })
                .onPreferenceChange(StackMarkdownHeightKey.self) { contentHeight = $0 }
                .frame(maxHeight: maxHeight, alignment: .top)
                .clipped()
                .mask {
                    LinearGradient(stops: isCut ? [.init(color: .black, location: 0.7), .init(color: .clear, location: 1)]
                                                : [.init(color: .black, location: 0), .init(color: .black, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
        } else {
            content
        }
    }
}

private struct StackMarkdownHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: - Blocks

struct StackMarkdownBlocksView: View {

    let blocks: [StackMarkdownBlock]
    let font: Font
    let scale: StackMarkdownScale

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                buildBlock(block)
            }
        }
    }

    @ViewBuilder
    private func buildBlock(_ block: StackMarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let segments):
            buildHeading(level: level, segments: segments)
        case .paragraph(let segments):
            buildSegments(segments, font: font)
        case .list(let list):
            buildList(list)
        case .quote(let blocks):
            AnyView(StackMarkdownBlocksView(blocks: blocks, font: font, scale: scale))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Color(.systemGray3))
                        .frame(width: 3)
                }
        case .code(let language, let text):
            buildCode(language: language, text: text)
        case .table(let table):
            buildTable(table)
        case .rule:
            Divider()
                .padding(.vertical, 2)
        }
    }

    // MARK: Text

    private func headingFont(_ level: Int) -> Font {
        switch (scale, level) {
        case (.document, 1): return .title.bold()
        case (.document, 2): return .title2.bold()
        case (.document, 3): return .title3.weight(.semibold)
        case (.document, _): return .headline
        case (.compact, 1):  return .title3.bold()
        case (.compact, 2):  return .headline
        case (.compact, _):  return .subheadline.weight(.semibold)
        }
    }

    private func buildHeading(level: Int, segments: [StackMarkdownSegment]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            buildSegments(segments, font: headingFont(level))
                .accessibilityAddTraits(.isHeader)
            if scale == .document, level <= 2 {
                Divider()
            }
        }
        .padding(.top, level <= 2 ? 4 : 0)
    }

    private func buildSegments(_ segments: [StackMarkdownSegment], font: Font) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                switch segment {
                case .text(let text):
                    Text(text)
                        .font(font)
                        .fixedSize(horizontal: false, vertical: true)
                case .images(let images):
                    StackMarkdownImageRun(images: images)
                }
            }
        }
    }

    // MARK: Lists

    private func buildList(_ list: StackMarkdownList) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(list.items.enumerated()), id: \.offset) { index, item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    buildMarker(list: list, index: index, item: item)
                        .font(font)
                    AnyView(StackMarkdownBlocksView(blocks: item.blocks, font: font, scale: scale))
                }
            }
        }
        .padding(.leading, 4)
    }

    @ViewBuilder
    private func buildMarker(list: StackMarkdownList, index: Int, item: StackMarkdownList.Item) -> some View {
        if let checked = item.checkbox {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checked ? Color.accentColor : .secondary)
                .accessibilityLabel(checked ? StackMarkdownCopy.checked : StackMarkdownCopy.unchecked)
        } else if list.isOrdered {
            Text(verbatim: "\(list.start + index).")
                .monospacedDigit()
                .foregroundStyle(.secondary)
        } else {
            Text(verbatim: "•")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    // MARK: Code and tables

    private func buildCode(language: String?, text: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(verbatim: text)
                .font(.footnote.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true)
                .padding(12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel(text)
        .accessibilityHint(language ?? "")
    }

    private func buildTable(_ table: StackMarkdownTable) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                buildTableRow(table.header, table: table, isHeader: true)
                ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                    Divider()
                    buildTableRow(row, table: table, isHeader: false)
                        .background(index.isMultiple(of: 2) ? Color.clear : Color(.tertiarySystemFill).opacity(0.5))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(.separator)))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func buildTableRow(_ cells: [AttributedString], table: StackMarkdownTable, isHeader: Bool) -> some View {
        GridRow {
            ForEach(0..<table.columnCount, id: \.self) { column in
                Text(column < cells.count ? cells[column] : AttributedString())
                    .font(isHeader ? font.weight(.semibold) : font)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity, alignment: alignment(table, column))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
        }
    }

    private func alignment(_ table: StackMarkdownTable, _ column: Int) -> Alignment {
        guard column < table.alignments.count else { return .leading }
        switch table.alignments[column] {
        case .leading:  return .leading
        case .center:   return .center
        case .trailing: return .trailing
        }
    }
}

// MARK: - Images

/// Images side by side, wrapping; each at most as wide as the row.
struct StackMarkdownImageRun: View {

    let images: [StackMarkdownImage]

    var body: some View {
        StackMarkdownImageFlow(spacing: 4) {
            ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                StackMarkdownImageView(image: image)
            }
        }
    }
}

/// Lays images out left to right, wrapping; an image wider than the row is
/// offered the row's width (it scales down keeping its ratio).
struct StackMarkdownImageFlow: Layout {

    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let placements = arrange(subviews, width: width)
        let height = placements.map { $0.origin.y + $0.size.height }.max() ?? 0
        let used = placements.map { $0.origin.x + $0.size.width }.max() ?? 0
        return CGSize(width: proposal.width ?? used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, placement) in arrange(subviews, width: bounds.width).enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + placement.origin.x, y: bounds.minY + placement.origin.y),
                                  proposal: ProposedViewSize(placement.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var placements: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            if size.width > width {
                size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            }
            if x > 0, x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            placements.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return placements
    }
}

/// One image: a placeholder while it loads, then the image at its own size
/// (or the HTML `width`), never wider than offered; its alt text when it
/// can't be shown (an SVG, offline). A linked image opens its link.
struct StackMarkdownImageView: View {

    let image: StackMarkdownImage

    @Environment(\.stackMarkdownImageLoader) private var loader
    @State private var loaded: UIImage?
    @State private var failed = false

    var body: some View {
        buildLinked()
            .task(id: image.source) { await load() }
    }

    @ViewBuilder
    private func buildLinked() -> some View {
        if let link = image.link {
            Link(destination: link) { buildContent() }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
        } else {
            buildContent()
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if let loaded = loaded ?? loader.cachedImage(for: image.source) {
            let size = displaySize(of: loaded)
            Image(uiImage: loaded)
                .resizable()
                .aspectRatio(size, contentMode: .fit)
                .frame(idealWidth: size.width, maxWidth: size.width)
                .accessibilityLabel(image.alt.isEmpty ? StackMarkdownCopy.image : image.alt)
        } else if failed || image.isVector {
            buildAltText()
        } else {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(width: image.width ?? 72, height: min(image.height ?? 20, 160))
                .overlay { ProgressView().controlSize(.mini) }
                .accessibilityLabel(image.alt.isEmpty ? StackMarkdownCopy.image : image.alt)
        }
    }

    private func buildAltText() -> some View {
        HStack(spacing: 4) {
            Image(systemName: "photo")
                .accessibilityHidden(true)
            Text(image.alt.isEmpty ? StackMarkdownCopy.image : image.alt)
                .lineLimit(1)
        }
        .font(.caption)
        .foregroundStyle(image.link == nil ? Color.secondary : Color.accentColor)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .fixedSize()
        .background(Color(.tertiarySystemFill), in: Capsule())
        .accessibilityElement(children: .combine)
    }

    /// The HTML size when given (one side keeps the ratio), else the image's
    /// own size in points.
    private func displaySize(of uiImage: UIImage) -> CGSize {
        let natural = uiImage.size
        guard natural.width > 0, natural.height > 0 else { return CGSize(width: 1, height: 1) }
        switch (image.width, image.height) {
        case (let width?, let height?): return CGSize(width: width, height: height)
        case (let width?, nil):         return CGSize(width: width, height: width * natural.height / natural.width)
        case (nil, let height?):        return CGSize(width: height * natural.width / natural.height, height: height)
        case (nil, nil):                return natural
        }
    }

    private func load() async {
        guard loaded == nil, !image.isVector else { return }
        if let image = await loader.image(for: image.source) {
            loaded = image
        } else {
            failed = true
        }
    }
}

// MARK: - Copy

enum StackMarkdownCopy {
    /// An image without a description.
    static var image: String { StackMarkdown.imageLinkTitle }
    static let checked = String(localized: "markdown.task.checked", defaultValue: "Done",
                                comment: "Markdown, VoiceOver: a ticked task list box (- [x]).")
    static let unchecked = String(localized: "markdown.task.unchecked", defaultValue: "Not done",
                                  comment: "Markdown, VoiceOver: an empty task list box (- [ ]).")
}
