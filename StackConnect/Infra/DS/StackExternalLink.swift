import SwiftUI
import StackProtocols

/// A link to a web page outside the app, as data: what `StackExternalLink`
/// shows, where it goes, and the `button` reported when it opens.
struct StackExternalLinkItem: Identifiable, Hashable, Sendable {
    let title: String
    let systemImage: String
    let url: URL
    /// Reported when the link is opened (never the URL).
    let button: AnalyticsButton

    var id: URL { url }
}

/// A link to a web page outside the app: `{icon} {title} ↗`, opened in the
/// browser like the app's other external links (`Link`), and reported as
/// `button` on `screen` when opened (never the URL itself).
///
/// Used by the connection guide (source code, privacy policy) and "How Your
/// Password Is Used" (source file, privacy policy).
///
/// Opt-in: with `copyButton` set, a trailing `CopyButton` ("Copy Link")
/// copies the address instead of opening it, reported as `copyButton` on
/// `screen` (never the URL). Both are `.borderless`, so each keeps its own
/// tap inside a List row.
struct StackExternalLink: View {

    let title: String
    let systemImage: String
    let destination: URL
    let button: AnalyticsButton
    let screen: AnalyticsScreen
    /// Shows a trailing "Copy Link" button, reported as this button when
    /// tapped. `nil` (the default): the link alone.
    var copyButton: AnalyticsButton?
    /// The accessibility identifier of the link itself. Set it here rather
    /// than on `StackExternalLink`: an identifier on the whole view would
    /// also replace the copy button's own (`externalLink.copy`).
    var linkIdentifier: String?

    /// A fixed icon column, so titles line up whatever the glyph's width.
    @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 24

    @Environment(\.analytics) private var analytics

    /// What "Copy Link" puts on the pasteboard: the full address.
    var copyText: String { destination.absoluteString }

    var body: some View {
        if let copyButton {
            HStack(spacing: 12) {
                buildLink()
                    // Without it, the List row would forward its tap to
                    // both buttons (opening the page *and* copying).
                    .buttonStyle(.borderless)
                Divider()
                    .frame(height: iconWidth)
                    .accessibilityHidden(true)
                CopyButton(
                    text: copyText,
                    accessibilityLabel: String(localized: "Copy Link",
                                               comment: "Accessibility label: copies the address of a web page shown next to it.")
                ) {
                    Self.trackCopy(copyButton, on: screen, with: analytics)
                }
                .accessibilityIdentifier("externalLink.copy")
            }
        } else {
            buildLink()
        }
    }

    /// The side effect of "Copy Link", split out so it can be unit tested.
    static func trackCopy(_ button: AnalyticsButton, on screen: AnalyticsScreen, with analytics: any AnalyticsTracking) {
        analytics.track(.buttonTap(button, on: screen))
    }

    @ViewBuilder
    private func buildLink() -> some View {
        if let linkIdentifier {
            buildLinkContent()
                .accessibilityIdentifier(linkIdentifier)
        } else {
            buildLinkContent()
        }
    }

    private func buildLinkContent() -> some View {
        Link(destination: destination) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: systemImage)
                    .font(.subheadline)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right.square")
                    .font(.subheadline)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .trackOpenURL(button, on: screen)
    }
}

extension StackExternalLink {
    /// The link described by `item`, reported on `screen`.
    init(_ item: StackExternalLinkItem, screen: AnalyticsScreen) {
        self.init(title: item.title, systemImage: item.systemImage, destination: item.url, button: item.button, screen: screen)
    }
}

#Preview {
    List {
        StackExternalLink(
            title: "Privacy Policy",
            systemImage: "hand.raised.fill",
            destination: ProjectLinks.privacyPolicy,
            button: .privacyPolicy,
            screen: .connectionGuide
        )
        StackExternalLink(
            title: "Create a Token on GitHub",
            systemImage: "safari",
            destination: ProjectLinks.privacyPolicy,
            button: .tokenPage,
            screen: .accountWizardCredentials,
            copyButton: .copyTokenPage
        )
    }
}
