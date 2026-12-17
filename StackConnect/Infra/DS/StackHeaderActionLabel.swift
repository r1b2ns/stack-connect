import SwiftUI

/// One button of a header action row (the repository home's Star / Add to
/// Project / Fork / Watch): a rounded rect on a gray fill, all of one
/// height. Without a title it is a square icon button; with a title (or
/// `expands`) it takes the width the row leaves. A spinner replaces the
/// symbol while busy.
///
/// Render it as the `label` of a `Button` with `.buttonStyle(.plain)` (so a
/// row of them in one list row doesn't tap as one). An icon-only button has
/// no visible text: give the button an `accessibilityLabel`.
struct StackHeaderActionLabel: View {

    /// `nil`: a square icon button.
    var title: String? = nil
    let systemImage: String
    /// The symbol's colour (and the title's, unless `titleTint` is set).
    var tint: Color = .primary
    /// The title's colour, when it differs from the symbol's.
    var titleTint: Color? = nil
    var isBusy = false
    /// An icon-only button that still fills the width (a row without a
    /// titled button).
    var expands = false

    /// Grows with Dynamic Type, capped so a row of four still fits.
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 44
    private var side: CGFloat { min(max(scaledSide, 44), 64) }

    private var isWide: Bool { title != nil || expands }

    var body: some View {
        HStack(spacing: 6) {
            buildSymbol()
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(titleTint ?? tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .padding(.horizontal, isWide ? 12 : 0)
        .frame(width: isWide ? nil : side, height: side)
        .frame(maxWidth: isWide ? .infinity : nil)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder
    private func buildSymbol() -> some View {
        if isBusy {
            ProgressView()
                .controlSize(.small)
        } else {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .accessibilityHidden(true)
        }
    }
}

#Preview {
    HStack(spacing: 8) {
        StackHeaderActionLabel(systemImage: "star.fill", tint: .yellow)
        StackHeaderActionLabel(title: "Add to Project", systemImage: "plus")
        StackHeaderActionLabel(systemImage: "arrow.triangle.branch", isBusy: true)
        StackHeaderActionLabel(systemImage: "bell.fill", tint: .accentColor)
    }
    .padding()
    .background(Color(.systemGroupedBackground))
}
