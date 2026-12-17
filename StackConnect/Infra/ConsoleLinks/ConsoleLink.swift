import Foundation

/// A button that opens a Google console page from an error or empty state
/// ("Enable API", "Open Google Cloud IAM", …), with what its Share button
/// sends: a short sentence and the same URL, so a teammate with access can
/// open it. Rendered by `StackConsoleLinkActions`.
///
/// Built only from public console URLs: never a token, an account id or a
/// StackConnect URL.
struct ConsoleLink: Hashable, Sendable {

    /// Which page, for analytics (`kind` of `share_link`). Fixed values only.
    enum Kind: String, Hashable, Sendable {
        case enableApi = "enable_api"
        case iam = "iam"
        case googleAnalytics = "google_analytics"
        case gitHubPlans = "github_plans"
    }

    let kind: Kind
    let title: String
    let systemImage: String
    let url: URL
    /// The sentence before the URL in the shared text.
    let shareIntro: String

    /// What the share sheet sends: the sentence, then the URL on its own line.
    var shareText: String {
        Self.shareText(intro: shareIntro, url: url)
    }

    static func shareText(intro: String, url: URL) -> String {
        "\(intro)\n\(url.absoluteString)"
    }

    /// The `button_tap` of the primary button.
    var analyticsButton: AnalyticsButton {
        switch kind {
        case .enableApi:       return .enableApi
        case .iam:             return .openIam
        case .googleAnalytics: return .openGoogleAnalytics
        case .gitHubPlans:     return .openRepositorySettingsOnWeb
        }
    }

    // MARK: - Links

    /// Google's activation link of a disabled API (`SERVICE_DISABLED`).
    static func enableAPI(_ url: URL) -> ConsoleLink {
        ConsoleLink(
            kind: .enableApi,
            title: String(localized: "Enable API"),
            systemImage: "arrow.up.forward.app",
            url: url,
            shareIntro: String(localized: "Could you enable this API in our Google Cloud project? Open this link and click Enable:",
                               comment: "Text shared with the Enable API link (Share button next to it), followed by the link. 'Enable' is Google Cloud's button name.")
        )
    }

    /// `enableAPI(_:)` from Google's activation URL string; `nil` when it
    /// isn't a URL.
    static func enableAPI(_ urlString: String?) -> ConsoleLink? {
        urlString.flatMap(URL.init(string:)).map(enableAPI)
    }

    /// Google Cloud IAM of `projectId`.
    static func iam(projectId: String) -> ConsoleLink {
        // The builder only percent-encodes the id, so the URL always parses.
        let url = URL(string: PermissionRequestMessage.iamLink(projectId)) ?? googleCloudConsoleHome
        return ConsoleLink(
            kind: .iam,
            title: String(localized: "Open Google Cloud IAM",
                          comment: "Button on a Firebase permission error: opens the project's IAM page in the Google Cloud console. 'IAM' is Google's name: keep it."),
            systemImage: "person.badge.key",
            url: url,
            shareIntro: String(localized: "Could you grant access to our Firebase project? Open IAM in Google Cloud here:",
                               comment: "Text shared with the Open Google Cloud IAM link (Share button next to it), followed by the link. 'IAM' is Google's name: keep it.")
        )
    }

    /// Google Analytics (Admin › Property access management is one tap away;
    /// the account id needed for a deeper link is unknown here).
    static let googleAnalytics = ConsoleLink(
        kind: .googleAnalytics,
        title: String(localized: "Open Google Analytics",
                      comment: "Button on a Google Analytics permission error: opens Google Analytics."),
        systemImage: "chart.bar.xaxis",
        url: googleAnalyticsHome,
        shareIntro: String(localized: "Could you grant Viewer access to our Google Analytics property? In Google Analytics, go to Admin › Property access management:",
                           comment: "Text shared with the Open Google Analytics link (Share button next to it), followed by the link. 'Admin', 'Property access management' and 'Viewer' are Google Analytics names: keep them.")
    )

    /// GitHub's plans: branch protection and rulesets on a private
    /// repository need a paid plan (Repository Settings).
    static let gitHubPlans = ConsoleLink(
        kind: .gitHubPlans,
        title: String(localized: "code.repoSettings.plan.button", defaultValue: "See GitHub Plans",
                      comment: "Repository Settings, GitHub: opens GitHub's plans page when branch protection needs a paid plan. 'GitHub' is a brand: keep it."),
        systemImage: "creditcard",
        url: gitHubPricing,
        shareIntro: String(localized: "code.repoSettings.plan.shareIntro",
                           defaultValue: "Branch protection on our private GitHub repository needs GitHub Pro, Team or Enterprise. The plans are here:",
                           comment: "Text shared with the See GitHub Plans link (Share button next to it), followed by the link. Pro, Team and Enterprise are GitHub plan names: keep them.")
    )

    // MARK: - Constants

    /// GitHub's plans page: an absolute literal, it always parses.
    static let gitHubPricing = URL(string: "https://github.com/pricing")!

    /// Google Analytics' home: an absolute literal, it always parses.
    static let googleAnalyticsHome = URL(string: "https://analytics.google.com/analytics/web/")!
    /// Fallback only: an absolute literal, it always parses.
    static let googleCloudConsoleHome = URL(string: "https://console.cloud.google.com/")!
}
