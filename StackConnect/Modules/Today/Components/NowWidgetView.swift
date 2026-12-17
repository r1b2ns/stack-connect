import SwiftUI

/// The frame every widget of Now shares (plan `now-tab.md` §4): a header
/// (the widget's name; it becomes a button with the full list later), the
/// content, and an optional footer ("See all").
struct NowWidgetView<Content: View, Footer: View>: View {

    let kind: NowWidgetKind
    private let onSeeAll: (() -> Void)?
    private let content: Content
    private let footer: Footer

    init(
        kind: NowWidgetKind,
        onSeeAll: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.kind = kind
        self.onSeeAll = onSeeAll
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let section = kind.section {
                TodaySectionHeader(section: section, onSeeAll: onSeeAll)
            }
            content
            footer
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(kind.section?.identifier ?? "now.widget.\(kind.analyticsValue)")
    }
}

extension NowWidgetView where Footer == EmptyView {

    init(kind: NowWidgetKind, onSeeAll: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(kind: kind, onSeeAll: onSeeAll, content: content, footer: { EmptyView() })
    }
}
