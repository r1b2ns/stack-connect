import SwiftUI

/// A paged sheet body: swipeable pages (`TabView`, page style), the page dots
/// (`StackPageIndicator`) and the current page's own controls underneath.
///
/// Content-agnostic, like `StackPagedSteps`, but the caller owns every
/// button: `controls` gets the current page, so a page can show "Next"
/// while the last one asks a question with its own answers. Moving between
/// pages is `currentPage` (wrap the change in `withAnimation`). The sheet
/// itself (`.sheet`, drag indicator) belongs to the caller.
///
/// Height: the sheet fits the current page. Every page and its footer (dots
/// + that page's controls) are measured at runtime; the single `.height`
/// detent is the current page's content + its footer (the system adds the
/// bottom safe area), so the dots and buttons sit right below the text. Once
/// a page change (Next or a swipe) has settled, the page's controls swap in
/// and the sheet animates to the new height; changing the layout mid-swipe
/// would make the `TabView` skip a page. When a page doesn't fit the screen (large Dynamic Type sizes) the
/// sheet falls back to `.large` and the pages scroll (`StackStepPage`).
///
/// VoiceOver: the page dots are adjustable (swipe up / down changes page).
///
/// Used by the usage analytics opt-out sheet (`AnalyticsOptOutSheet`).
struct StackPagedSheet<Page: View, Controls: View>: View {

    let pageCount: Int
    @Binding var currentPage: Int
    @ViewBuilder let page: (Int) -> Page
    @ViewBuilder let controls: (Int) -> Controls

    /// Ideal height of each page at the sheet's width, by page index.
    @State private var pageHeights: [Int: CGFloat] = [:]
    /// Ideal height of each page's footer (dots + controls), by page index.
    @State private var footerHeights: [Int: CGFloat] = [:]
    /// The content height at `.large` (above the bottom safe area), once
    /// seen: the most the screen allows.
    @State private var largeHeight: CGFloat?
    /// The page the sheet is sized (and its controls shown) for:
    /// `currentPage` once its paging animation has settled. Changing the
    /// layout mid-swipe makes the `TabView` skip a page, so the controls and
    /// the height follow a beat later.
    @State private var sizedPage: Int?

    /// Long enough for a page swipe (or a `withAnimation` page change) to
    /// settle before the sheet resizes.
    private static var settleDelay: Duration { .milliseconds(350) }

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $currentPage) {
                ForEach(0..<pageCount, id: \.self) { index in
                    page(index)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            // The settled page's controls: swapping them mid-swipe would resize
            // the pages and make the `TabView` skip one.
            buildFooter(controls: controls(sizedPage ?? currentPage))
        }
        .background { buildMeasurements() }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if detent == .large { largeHeight = height }
        }
        .presentationDetents([detent])
        .task(id: currentPage) { await sizeForSettledPage() }
    }

    /// Sizes the sheet for the current page: at once on appear, otherwise
    /// once the page has settled (a newer page change cancels this one).
    private func sizeForSettledPage() async {
        guard sizedPage != nil else {
            sizedPage = currentPage
            return
        }
        try? await Task.sleep(for: Self.settleDelay)
        guard !Task.isCancelled, sizedPage != currentPage else { return }
        withAnimation(.smooth) { sizedPage = currentPage }
    }

    // MARK: - Sizing

    /// The sized page's content + its footer. `nil` until both are
    /// measured. A `.height` detent is the content height: the system adds the
    /// bottom safe area (home indicator) itself.
    private var fittingHeight: CGFloat? {
        let index = sizedPage ?? currentPage
        guard let page = pageHeights[index], let footer = footerHeights[index] else { return nil }
        return (page + footer).rounded(.up)
    }

    /// `.height` of the sized page once measured; `.large` before that and
    /// when the page is taller than the screen allows. (A `.height` above the
    /// maximum is also capped by the system at the `.large` height, so a
    /// Dynamic Type change made while the sheet is up still scrolls.)
    private var detent: PresentationDetent {
        guard let fittingHeight else { return .large }
        if let largeHeight, fittingHeight > largeHeight { return .large }
        return .height(fittingHeight)
    }

    /// Every page and every footer at its ideal height, laid out at the
    /// sheet's width but never drawn, hit-tested or read by VoiceOver.
    private func buildMeasurements() -> some View {
        ZStack(alignment: .top) {
            ForEach(0..<pageCount, id: \.self) { index in
                page(index)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pageHeights[index] = $0 }
                buildFooter(controls: controls(index))
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeights[index] = $0 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .hidden()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Footer

    private func buildFooter(controls: Controls) -> some View {
        VStack(spacing: 16) {
            StackPageIndicator(pageCount: pageCount, currentPage: currentPage)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: move(by: 1)
                    case .decrement: move(by: -1)
                    @unknown default: break
                    }
                }

            controls
                .controlSize(.large)
        }
        .padding(.horizontal, 20)
        // The page's own bottom padding (24pt) is the gap above the dots.
        .padding(.bottom, 16)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private func move(by offset: Int) {
        let target = min(max(currentPage + offset, 0), pageCount - 1)
        guard target != currentPage else { return }
        withAnimation { currentPage = target }
    }
}
