import SwiftUI

// MARK: - Models

/// A single step inside a ``TutorialBlock``.
///
/// `text` is the main line; `detail` is an optional secondary description
/// rendered below it (used by the API/JSON guides); `action` an optional
/// button below both, that takes the user where the step happens.
struct TutorialStep: Identifiable {
    let id = UUID()
    let text: String
    var detail: String? = nil
    var action: TutorialStepAction? = nil
}

/// A web page a tutorial sends the user to: shown as a `StackExternalLink`,
/// with a "Copy Link" button when `copyButton` is set (handy when the user
/// follows the guide on a computer).
struct TutorialLink: Hashable, Sendable {
    let item: StackExternalLinkItem
    /// Reported when "Copy Link" is tapped. `nil`: no copy button.
    var copyButton: AnalyticsButton? = nil

    var url: URL { item.url }
}

/// What the button of a ``TutorialStep`` does.
enum TutorialStepAction: Hashable, Sendable {
    /// Opens a web page in the browser (with an optional "Copy Link").
    case link(TutorialLink)
    /// Picks a file, through the guide's `onImportFile` (hidden without it),
    /// reported as `button`.
    case importFile(title: String, button: AnalyticsButton = .tutorialImportFile)
    /// Puts the pasted text in a field, through the guide's `onPaste`
    /// (hidden without it), reported as `button` when a paste happens. Drawn
    /// as the system `PasteButton`, which shows its own "Paste" title:
    /// `title` names the action (tests, future custom labels) but is not shown.
    case paste(title: String, button: AnalyticsButton)

    /// What a tap reports (`button_tap`): the link's or the import's own
    /// button (by default `.tutorialImportFile`, never a key field's
    /// `.importFile`).
    var analyticsButton: AnalyticsButton {
        switch self {
        case .link(let link):              return link.item.button
        case .importFile(_, let button):   return button
        case .paste(_, let button):        return button
        }
    }

    /// The address of a `.link`, `nil` otherwise.
    var url: URL? {
        if case .link(let link) = self { return link.url }
        return nil
    }
}

/// A logical group of steps inside a ``TutorialGuideView``.
///
/// Each block has an SF Symbol `icon`, a `title`, an ordered list of `steps`
/// and an optional share affordance in its header.
struct TutorialBlock: Identifiable {
    let id = UUID()
    let icon: String
    let title: String
    let steps: [TutorialStep]
    var isShareable: Bool = true
}

// MARK: - View

/// Reusable, data-driven "How to" tutorial.
///
/// Renders its own `Section` containing a collapsible `DisclosureGroup` (or,
/// with `isCollapsible: false`, the steps directly — for sheets whose title
/// already names the guide, so a disclosure would only hide the content). Each
/// ``TutorialBlock`` is shown with an SF Symbol header, an optional `ShareLink`
/// and a list of numbered-circle steps. Drop it straight into a `Form`:
///
/// ```swift
/// TutorialGuideView(
///     label: String(localized: "How to find the UDID"),
///     systemImage: "questionmark.circle",
///     blocks: blocks,
///     caption: String(localized: "...")
/// )
/// ```
struct TutorialGuideView: View {

    let label: String
    let systemImage: String
    let blocks: [TutorialBlock]
    var caption: String? = nil
    /// `false` shows the steps straight away with no disclosure row. Use it
    /// when the guide is the whole screen (e.g. the "How to import?" sheet).
    var isCollapsible: Bool = true
    /// A link shown below the caption.
    var captionLink: TutorialLink? = nil
    /// Where the links and the import button are reported (`button_tap`,
    /// never the URL). `nil`: links open without being reported.
    var trackingScreen: AnalyticsScreen? = nil
    /// Runs for an `.importFile` step action; the button is hidden when `nil`.
    var onImportFile: (() -> Void)? = nil
    /// Receives the pasted text for a `.paste` step action; the button is
    /// hidden when `nil`. The text is never logged nor reported.
    var onPaste: ((String) -> Void)? = nil

    @Environment(\.analytics) private var analytics

    var body: some View {
        // Single-block guides (API/JSON key) don't need a per-block header: the
        // DisclosureGroup label already states the title, so repeating it would
        // be redundant. Multi-block guides (UDID) keep headers to distinguish
        // each method.
        let showHeader = blocks.count > 1

        return Section {
            if isCollapsible {
                DisclosureGroup {
                    buildContent(showHeader: showHeader)
                } label: {
                    Label(label, systemImage: systemImage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                buildContent(showHeader: showHeader)
            }
        }
    }

    // MARK: - Builders

    private func buildContent(showHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(blocks) { block in
                buildBlock(block, showHeader: showHeader)
            }

            if let caption {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let captionLink {
                buildLink(captionLink)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func buildBlock(_ block: TutorialBlock, showHeader: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if showHeader {
                HStack(spacing: 8) {
                    Image(systemName: block.icon)
                        .foregroundStyle(.blue)
                    Text(block.title)
                        .font(.subheadline)
                        .fontWeight(.semibold)

                    Spacer()

                    if block.isShareable {
                        ShareLink(item: Self.makeShareText(for: block)) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.subheadline)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(String(localized: "Share \(block.title)"))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(block.steps.enumerated()), id: \.element.id) { index, step in
                    buildStep(number: index + 1, step: step)
                }
            }
        }
    }

    private func buildStep(number: Int, step: TutorialStep) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(number)")
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.accentColor)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(step.text)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .fixedSize(horizontal: false, vertical: true)

                if let detail = step.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let action = step.action {
                    buildAction(action)
                        .padding(.top, 6)
                }
            }
        }
    }

    @ViewBuilder
    private func buildAction(_ action: TutorialStepAction) -> some View {
        switch action {
        case .link(let link):
            buildLink(link)
        case .importFile(let title, _):
            if let onImportFile {
                Button {
                    if let trackingScreen {
                        analytics.track(.buttonTap(action.analyticsButton, on: trackingScreen))
                    }
                    onImportFile()
                } label: {
                    Label(title, systemImage: "doc.badge.plus")
                        .font(.subheadline)
                        .fontWeight(.medium)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("tutorial.importFile")
            }
        case .paste:
            if let onPaste {
                // The system `PasteButton` (no "Allow Paste" alert) shows its
                // own "Paste" title. Reported when a paste happens.
                PasteButton(payloadType: String.self) { strings in
                    StackPasteButton.handlePaste(strings, button: action.analyticsButton, on: trackingScreen,
                                                 analytics: analytics, onPaste: onPaste)
                }
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .accessibilityIdentifier("tutorial.paste")
            }
        }
    }

    @ViewBuilder
    private func buildLink(_ link: TutorialLink) -> some View {
        if let trackingScreen {
            StackExternalLink(
                title: link.item.title,
                systemImage: link.item.systemImage,
                destination: link.item.url,
                button: link.item.button,
                screen: trackingScreen,
                copyButton: link.copyButton,
                // On the link only: on the whole view it would also replace
                // the copy button's `externalLink.copy`.
                linkIdentifier: "tutorial.link"
            )
            .buttonStyle(.borderless)
            // Inside a step the title would otherwise truncate to one line.
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Link(destination: link.item.url) {
                Label(link.item.title, systemImage: link.item.systemImage)
                    .font(.subheadline)
                    .fontWeight(.medium)
            }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("tutorial.link")
        }
    }

    // MARK: - Share

    /// Builds the shareable plain-text representation of a block, incorporating
    /// the optional step detail when present, and the address of a link
    /// action on its own line below its step.
    static func makeShareText(for block: TutorialBlock) -> String {
        var lines: [String] = [block.title, ""]
        for (index, step) in block.steps.enumerated() {
            if let detail = step.detail {
                lines.append("\(index + 1). \(step.text) — \(detail)")
            } else {
                lines.append("\(index + 1). \(step.text)")
            }
            if let url = step.action?.url {
                lines.append("   \(url.absoluteString)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
