import SwiftUI

/// The frame every widget of Now shares (plan `now-tab.md` §4): a header
/// (the widget's name, a button to the widget's screen), the content, and an
/// optional footer ("See all").
struct NowWidgetView<Content: View, Footer: View>: View {

    let kind: NowWidgetKind
    private let onHeaderTap: (() -> Void)?
    private let content: Content
    private let footer: Footer

    init(
        kind: NowWidgetKind,
        onHeaderTap: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.kind = kind
        self.onHeaderTap = onHeaderTap
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let section = kind.section {
                TodaySectionHeader(section: section, onTap: onHeaderTap)
            }
            content
            footer
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(kind.section?.identifier ?? "now.widget.\(kind.analyticsValue)")
    }
}

extension NowWidgetView where Footer == EmptyView {

    init(kind: NowWidgetKind, onHeaderTap: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(kind: kind, onHeaderTap: onHeaderTap, content: content, footer: { EmptyView() })
    }
}

// MARK: - See all

/// A list widget's footer: "See All · 12", the widget's full list.
struct NowWidgetSeeAllButton: View {

    let kind: NowWidgetKind
    let total: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(NowWidgetCopy.seeAll(total: total))
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("now.widget.\(kind.analyticsValue).seeAll")
    }
}

// MARK: - Copy

enum NowWidgetCopy {

    /// "See All · 12": opens the widget's full list.
    static func seeAll(total: Int) -> String {
        String(localized: "now.widget.seeAll", defaultValue: "See All · \(total)",
               comment: "Now: footer button of a list widget that opens its full list. The argument is the number of items in the list.")
    }

    /// The widget's name (the full list's title).
    static func title(_ kind: NowWidgetKind) -> String {
        kind.section?.title ?? TodayCopy.title
    }
}
