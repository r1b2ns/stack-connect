import SwiftUI

/// A short paged sheet of two (or a few) steps that can't be swiped away:
/// page dots and "N of M" at the top, a 56 pt icon tile, an eyebrow, a
/// title, a message and an optional visual, then a filled primary button
/// and, on the steps that offer one, a plain secondary button ("Not Now") at
/// the bottom. A step without a secondary (`secondaryTitle == nil`) keeps
/// its room, so the primary never moves between steps.
///
/// A dumb view: the step and every tap go through the caller (a ViewModel).
/// The sheet presentation is applied here: no grabber, no swipe to dismiss
/// (`interactiveDismissDisabled`), and a height detent measured from the
/// content (top row, the tallest step seen so far, footer), so the sheet
/// never shrinks between steps; at the accessibility text sizes it uses the
/// large detent. The content scrolls when it is taller than the sheet, so
/// Dynamic Type never clips; the buttons stay pinned at the bottom.
///
/// Identifiers: `<prefix>.sheet`, `<prefix>.counter`, `<prefix>.step.<n>`
/// (the content of step n, 1-based), `<prefix>.dot.<n>`, `<prefix>.primary`
/// and `<prefix>.secondary` (absent while `secondaryTitle` is `nil`). Used by
/// the support sheets
/// (`Modules/SupportSheet`) and the account expiry sheet
/// (`Modules/AccountExpirySheet`).
struct StackTwoStepSheet<Visual: View>: View {

    /// What one step shows above its visual.
    struct Content: Equatable {
        let systemImage: String
        let eyebrow: String
        let title: String
        let message: String
    }

    /// 1-based.
    let step: Int
    var stepCount: Int = 2
    /// "1 of 2", localized by the caller.
    let stepLabel: String
    let content: Content
    /// The icon tile's color (the eyebrow and the buttons use the app's
    /// tint, which keeps their contrast).
    var iconColor: Color = .accentColor
    let primaryTitle: String
    /// `nil`: no secondary button on this step (its room stays empty).
    let secondaryTitle: String?
    var identifierPrefix: String = "twoStepSheet"
    /// A page dot was tapped (1-based step).
    let onSelectStep: (Int) -> Void
    let onPrimary: () -> Void
    let onSecondary: () -> Void
    @ViewBuilder let visual: () -> Visual

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title2) private var iconFontSize: CGFloat = 26

    @State private var topRowHeight: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var footerHeight: CGFloat = 0

    /// Before anything is measured.
    static var defaultHeight: CGFloat { 560 }

    /// The sheet's height: what it measured, never below the default's
    /// floor; the system caps a height detent at the large one.
    private var detent: PresentationDetent {
        guard !dynamicTypeSize.isAccessibilitySize else { return .large }
        let measured = topRowHeight + contentHeight + footerHeight
        return .height(measured > 0 ? max(measured, 360) : Self.defaultHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            buildTopRow()
            buildStepContent()
            buildFooter()
        }
        .background(Color(.systemBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifierPrefix).sheet")
        .interactiveDismissDisabled(true)
        .presentationDragIndicator(.hidden)
        .presentationDetents([detent])
        .presentationBackground(Color(.systemBackground))
    }

    // MARK: - Top row

    private func buildTopRow() -> some View {
        HStack {
            StackPageDotsControl(
                pageCount: stepCount,
                currentPage: step - 1,
                identifierPrefix: "\(identifierPrefix).dot",
                onSelect: { onSelectStep($0 + 1) }
            )
            // The dots' 44 pt touch targets: line the first dot up with the
            // content's leading edge.
            .padding(.leading, -11)

            Spacer()

            Text(stepLabel)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(.default, value: step)
                .accessibilityIdentifier("\(identifierPrefix).counter")
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { topRowHeight = $0 }
    }

    // MARK: - Content

    private func buildStepContent() -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StackIconTile(systemName: content.systemImage, color: iconColor, size: 56,
                              font: .system(size: iconFontSize, weight: .semibold))
                    .accessibilityHidden(true)

                buildTexts()

                visual()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
            // The tallest step seen: the sheet keeps its height between steps.
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { contentHeight = max(contentHeight, $0) }
            .id(step)
            .transition(.opacity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifierPrefix).step.\(step)")
    }

    private func buildTexts() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(content.eyebrow)
                .font(.footnote)
                .fontWeight(.semibold)
                .textCase(.uppercase)
                .kerning(0.6)
                .foregroundStyle(.tint)

            Text(content.title)
                .font(.title2)
                .fontWeight(.bold)
                .accessibilityAddTraits(.isHeader)

            Text(content.message)
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Footer

    private func buildFooter() -> some View {
        VStack(spacing: 4) {
            Button(action: onPrimary) {
                Text(primaryTitle)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityIdentifier("\(identifierPrefix).primary")

            if let secondaryTitle {
                Button(action: onSecondary) {
                    Text(secondaryTitle)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityIdentifier("\(identifierPrefix).secondary")
            } else {
                // The secondary's room: the primary stays put and the sheet
                // keeps its height between steps.
                Color.clear
                    .frame(height: 44)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { footerHeight = $0 }
    }
}

extension StackTwoStepSheet where Visual == EmptyView {
    init(step: Int, stepCount: Int = 2, stepLabel: String, content: Content, iconColor: Color = .accentColor,
         primaryTitle: String, secondaryTitle: String?, identifierPrefix: String = "twoStepSheet",
         onSelectStep: @escaping (Int) -> Void, onPrimary: @escaping () -> Void, onSecondary: @escaping () -> Void) {
        self.init(step: step, stepCount: stepCount, stepLabel: stepLabel, content: content, iconColor: iconColor,
                  primaryTitle: primaryTitle, secondaryTitle: secondaryTitle, identifierPrefix: identifierPrefix,
                  onSelectStep: onSelectStep, onPrimary: onPrimary, onSecondary: onSecondary) { EmptyView() }
    }
}

// MARK: - Feature row

/// A checkmark and a short line: what a two-step sheet's step offers.
struct StackFeatureCheckRow: View {

    let title: String

    var body: some View {
        Label {
            Text(title)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Price tile

/// A name over a price, on a light rounded tile (plans, tips). A `nil`
/// price draws only the name (prices loading or unavailable), never a
/// placeholder price.
struct StackPriceTile: View {

    let title: String
    var leading: String?
    let price: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let leading {
                Text(leading)
                    .font(.title3)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.subheadline)
                .fontWeight(.semibold)
            if let price {
                Text(price)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    @Previewable @State var step = 1
    Color.clear.sheet(isPresented: .constant(true)) {
        StackTwoStepSheet(
            step: step,
            stepLabel: "\(step) of 2",
            content: .init(systemImage: "star", eyebrow: "Support", title: "Star the project",
                           message: "It takes a second and helps the project reach more developers."),
            primaryTitle: step == 1 ? "Continue" : "Open",
            secondaryTitle: step == 1 ? nil : "Not Now",
            onSelectStep: { step = $0 },
            onPrimary: { step = 2 },
            onSecondary: {}
        ) {
            StackFeatureCheckRow(title: "No ads")
        }
    }
}
