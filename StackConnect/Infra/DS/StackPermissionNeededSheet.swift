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

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                StackIconTile(systemName: systemImage, color: tint, size: 52, font: .title2)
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
}

/// The sheet's colours, kept out of the provider's tint so they read in
/// light and dark whatever the host (`StackPermissionNeededStyleTests`).
enum StackPermissionNeededStyle {
    /// Opaque, plain (the sheet has no grouped cards).
    static let sheetBackground: UIColor = .systemBackground
    /// The permission pill: a neutral fill under the primary label colour.
    static let pillFill: UIColor = .tertiarySystemFill
    static let pillText: UIColor = .label
}
