import SwiftUI

/// Tappable page dots: the current page is a wider capsule, every dot is a
/// 44pt button that moves to its page. VoiceOver reads each dot as
/// "Page N" (the current one selected).
///
/// Unlike `StackPageIndicator` and `StackPageDots` (read-only), the dots are
/// controls. Used by the projects intro sheet (`ProjectsIntroSheet`).
struct StackPageDotsControl: View {

    let pageCount: Int
    let currentPage: Int
    /// Prefix of each dot's identifier: `<prefix>.<page number>` (1-based).
    var identifierPrefix: String = "pageDots"
    let onSelect: (Int) -> Void

    @ScaledMetric(relativeTo: .caption) private var dotSize: CGFloat = 8
    @ScaledMetric(relativeTo: .caption) private var currentWidth: CGFloat = 22

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<pageCount, id: \.self) { index in
                buildDot(index)
            }
        }
        .animation(.snappy, value: currentPage)
    }

    private func buildDot(_ index: Int) -> some View {
        let isCurrent = index == currentPage
        return Button {
            onSelect(index)
        } label: {
            Capsule()
                .fill(isCurrent ? Color(uiColor: .label) : Color(uiColor: .tertiaryLabel))
                .frame(width: isCurrent ? currentWidth : dotSize, height: dotSize)
                // 44pt touch target around the small dot.
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Page \(index + 1)", comment: "Accessibility label of a page dot (tappable) of a paged sheet. Argument: the page number."))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityIdentifier("\(identifierPrefix).\(index + 1)")
    }
}

#Preview {
    @Previewable @State var page = 0
    StackPageDotsControl(pageCount: 3, currentPage: page) { page = $0 }
}
