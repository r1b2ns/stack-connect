import SwiftUI

/// A sheet saying an action needs a permission the account lacks, with the
/// permission's name highlighted, a primary button that fixes it and a
/// secondary one that closes. Size it with `.presentationDetents` where it's
/// presented; the sheet sets its own opaque background
/// (`StackPermissionNeededStyle.sheetBackground`).
struct StackPermissionNeededSheet: View {

    let systemImage: String
    let tint: Color
    let title: String
    let message: String
    /// The permission's own name (as the service writes it), highlighted.
    let permission: String?
    let primaryTitle: String
    let secondaryTitle: String
    let primaryButton: AnalyticsButton
    let secondaryButton: AnalyticsButton
    let screen: AnalyticsScreen
    let onPrimary: () -> Void
    let onSecondary: () -> Void
    /// The permission is (also) one only a manager or admin grants: "Ask an
    /// Admin" shares the request, between the primary and the secondary
    /// buttons. `nil`: no such button.
    var permissionRequest: CodeHostPermissionRequest? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                StackIconTile(systemName: systemImage, color: tint, size: 52, font: .title2)
                    .overlay { buildIconTileBorder() }
                    .accessibilityHidden(true)
                    .padding(.top, 28)
                Text(title)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let permission {
                    // Neutral, not the provider's tint: GitHub's near-black
                    // vanished on the dark sheet.
                    Text(verbatim: permission)
                        .font(.subheadline.weight(.semibold).monospaced())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color(uiColor: StackPermissionNeededStyle.pillFill),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(Color(uiColor: StackPermissionNeededStyle.pillText))
                        .accessibilityIdentifier("permissionNeeded.permission")
                }
                VStack(spacing: 8) {
                    StackTrackedButton(primaryButton, on: screen, action: onPrimary) {
                        Text(primaryTitle)
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("permissionNeeded.primary")
                    if let permissionRequest {
                        StackPermissionRequestShareLink(request: permissionRequest, style: .button)
                    }
                    StackTrackedButton(secondaryButton, on: screen, action: onSecondary) {
                        Text(secondaryTitle)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.large)
                    .accessibilityIdentifier("permissionNeeded.secondary")
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Opaque: the iOS 26 glass sheet let the colourful list behind
        // bleed through the text at the partial detent.
        .presentationBackground(Color(uiColor: StackPermissionNeededStyle.sheetBackground))
        .trackScreen(screen)
    }

    /// A hairline in dark mode only: GitHub's near-black tile lost its edge
    /// on the dark sheet. Applied here, not in `StackIconTile` (list rows
    /// sit on grouped cards where the edge reads).
    @ViewBuilder
    private func buildIconTileBorder() -> some View {
        if let border = StackPermissionNeededStyle.iconTileBorder(for: colorScheme) {
            StackIconTileOutline()
                .strokeBorder(Color(uiColor: border), lineWidth: StackPermissionNeededStyle.iconTileBorderWidth)
                .accessibilityHidden(true)
        }
    }
}

/// `StackIconTile`'s shape: a rounded rectangle whose corner radius is 22.5%
/// of its side, so the outline follows the tile at every Dynamic Type size.
private struct StackIconTileOutline: InsettableShape {
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        // Radius from the tile's full side (before the inset), as the tile clips.
        let radius = max(0, (rect.width + insetAmount * 2) * StackPermissionNeededStyle.iconTileCornerRatio - insetAmount)
        return RoundedRectangle(cornerRadius: radius).path(in: rect.insetBy(dx: insetAmount, dy: insetAmount))
    }

    func inset(by amount: CGFloat) -> StackIconTileOutline {
        var shape = self
        shape.insetAmount += amount
        return shape
    }
}

/// The sheet's colours, kept out of the provider's tint so they read in
/// light and dark whatever the host (`StackPermissionNeededStyleTests`).
enum StackPermissionNeededStyle {
    /// Opaque, plain (the sheet has no grouped cards).
    static let sheetBackground: UIColor = .systemBackground
    /// The permission pill: a neutral fill under the primary label colour.
    static let pillFill: UIColor = .tertiarySystemFill
    static let pillText: UIColor = .label
    /// The icon tile's hairline: dark mode only (`nil` in light, where the
    /// tile's edge already reads on the white sheet).
    static func iconTileBorder(for colorScheme: ColorScheme) -> UIColor? {
        colorScheme == .dark ? UIColor.white.withAlphaComponent(0.28) : nil
    }
    static let iconTileBorderWidth: CGFloat = 1
    /// Mirrors `StackIconTile`'s clip (corner radius = 22.5% of its side).
    static let iconTileCornerRatio: CGFloat = 0.225
}
