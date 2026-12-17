import StackProtocols
import SwiftUI

/// A Google console button ("Enable API", "Open Google Cloud IAM", …) with a
/// Share button beside it that sends the same link (a short sentence and the
/// URL, `ConsoleLink.shareText`), for when someone else has access to the
/// console. Use it for every button that opens a Google console page from an
/// error or empty state.
///
/// Analytics: the link tracks `button_tap <link.analyticsButton>`, the Share
/// button `button_tap share_link` with the link's `kind`, both on `screen`.
/// The URL is never sent.
struct StackConsoleLinkActions: View {

    let link: ConsoleLink
    let screen: AnalyticsScreen

    var body: some View {
        HStack(spacing: 8) {
            Link(destination: link.url) {
                Label(link.title, systemImage: link.systemImage)
            }
            .buttonStyle(.borderedProminent)
            .trackOpenURL(link.analyticsButton, on: screen)
            .accessibilityIdentifier("consoleLink.open.\(link.kind.rawValue)")

            ShareLink(item: link.shareText, subject: Text(link.title)) {
                Image(systemName: "square.and.arrow.up")
                    .accessibilityLabel(Self.shareTitle)
            }
            .buttonStyle(.bordered)
            .accessibilityHint(Self.shareHint)
            .accessibilityIdentifier("consoleLink.share.\(link.kind.rawValue)")
            .modifier(StackTrackShareTapModifier(button: .shareLink, parameters: Self.analyticsParameters(link)))
        }
    }

    static var shareTitle: String {
        String(localized: "Share Link",
               comment: "A button title that shares the App Store Connect agreements link.")
    }

    private static var shareHint: String {
        String(localized: "Shares this link with someone who has access to the console.",
               comment: "Accessibility hint of the Share Link button next to a Google console button.")
    }

    /// The link's kind only: never the URL (it holds the project id).
    static func analyticsParameters(_ link: ConsoleLink) -> [String: AnalyticsValue] {
        [AnalyticsParameterKey.kind: .string(link.kind.rawValue)]
    }
}
