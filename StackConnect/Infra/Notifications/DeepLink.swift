import Foundation

/// In-app deep links used by widgets, local notifications, App Store
/// In-App Events and custom product pages, App Shortcuts and Spotlight.
/// Scheme: `stackconnect`.
///
/// - `home`         → `stackconnect://home`
/// - `reviews`      → `stackconnect://reviews`
/// - `networkAudit` → `stackconnect://network-audit` (Settings › Privacy ›
///   Audit; the App Store In-App Event link. Falls back to Home while the
///   `networkAudit` flag is OFF)
/// - `testFlight`   → `stackconnect://testflight`
/// - `remoteConfig` → `stackconnect://remote-config`
/// - `certificates` → `stackconnect://certificates`
///
///   The last three are entry points with no account or app (App Store
///   links, App Shortcuts): `DeepLinkResolver.landing(for:)` picks where they
///   land from what the user has.
/// - `app`          → `stackconnect://app/{accountId}/{appId}`
/// - `review`       → `stackconnect://review/{accountId}/{appId}/{reviewId}`
/// - `reimport`     → `stackconnect://reimport/{accountId}`
/// - `analyticsDashboard` → `stackconnect://analytics/{accountId}/{projectId}`
///   (a Firebase project's Analytics dashboard; the Firebase Analytics widgets)
/// - `today`        → `stackconnect://today` (Now: the first tab's root,
///   the split view's dashboard)
/// - `delivery`     → `stackconnect://delivery/{accountId}/{repositoryId}/{runId}`
///   (a delivery's tracker; the delivery notification. Now when the
///   delivery left the stored data)
/// - `pipelineRun`  → `stackconnect://run/{accountId}/{repositoryId}/{runId}`
///   (a CI run's detail. Now when the run is no longer stored)
/// - `pullRequest`  → `stackconnect://pull-request/{accountId}/{repositoryId}/{number}`
///   (a pull request's detail; the code host alert pushes. The repository
///   while pull request reviews are OFF, the Home when the account is gone)
/// - `repository`   → `stackconnect://repository/{accountId}/{repositoryId}`
///   (a repository's home; the code host alert pushes. The Home when the
///   account is gone)
/// - `revenue`      → `stackconnect://revenue/{accountId}/{appId}` (an
///   app's Revenue screen; the revenue alert pushes. The Home when the app
///   is gone)
/// - `pushSubscriptionManage`    → `stackconnect://push-subscription/manage`
///   (Settings › Push with Apple's manage subscriptions sheet over it; the
///   relay's "renewal failed" billing push, `DID_FAIL_TO_RENEW`. Opens past
///   the push settings gate: managing the payment is the point)
/// - `pushSubscriptionSubscribe` → `stackconnect://push-subscription/subscribe`
///   (the StackConnect Push subscription flow from its first page; the
///   relay's "subscription ended" billing push, `GRACE_PERIOD_EXPIRED`.
///   Settings › Push instead when already subscribed again)
///
/// Every segment is percent-encoded, alphanumerics only (the relay builds
/// the push links the same way).
enum DeepLink: Equatable {
    case home
    case reviews
    case networkAudit
    case testFlight
    case remoteConfig
    case certificates
    case app(accountId: String, appId: String)
    case review(accountId: String, appId: String, reviewId: String)
    case reimport(accountId: String)
    case analyticsDashboard(accountId: String, projectId: String)
    case today
    case delivery(accountId: String, repositoryId: String, runId: String)
    case pipelineRun(accountId: String, repositoryId: String, runId: String)
    case pullRequest(accountId: String, repositoryId: String, number: Int)
    case repository(accountId: String, repositoryId: String)
    case revenue(accountId: String, appId: String)
    case pushSubscriptionManage
    case pushSubscriptionSubscribe

    static let scheme = "stackconnect"

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .home:
            components.host = "home"
        case .reviews:
            components.host = "reviews"
        case .networkAudit:
            components.host = "network-audit"
        case .testFlight:
            components.host = "testflight"
        case .remoteConfig:
            components.host = "remote-config"
        case .certificates:
            components.host = "certificates"
        case let .app(accountId, appId):
            components.host = "app"
            components.path = "/" + [accountId, appId].map(Self.encode).joined(separator: "/")
        case let .review(accountId, appId, reviewId):
            components.host = "review"
            components.path = "/" + [accountId, appId, reviewId].map(Self.encode).joined(separator: "/")
        case let .reimport(accountId):
            components.host = "reimport"
            components.path = "/" + Self.encode(accountId)
        case let .analyticsDashboard(accountId, projectId):
            components.host = "analytics"
            components.path = "/" + [accountId, projectId].map(Self.encode).joined(separator: "/")
        case .today:
            components.host = "today"
        case let .delivery(accountId, repositoryId, runId):
            components.host = "delivery"
            components.path = "/" + [accountId, repositoryId, runId].map(Self.encode).joined(separator: "/")
        case let .pipelineRun(accountId, repositoryId, runId):
            components.host = "run"
            components.path = "/" + [accountId, repositoryId, runId].map(Self.encode).joined(separator: "/")
        case let .pullRequest(accountId, repositoryId, number):
            components.host = "pull-request"
            components.path = "/" + [accountId, repositoryId, String(number)].map(Self.encode).joined(separator: "/")
        case let .repository(accountId, repositoryId):
            components.host = "repository"
            components.path = "/" + [accountId, repositoryId].map(Self.encode).joined(separator: "/")
        case let .revenue(accountId, appId):
            components.host = "revenue"
            components.path = "/" + [accountId, appId].map(Self.encode).joined(separator: "/")
        case .pushSubscriptionManage:
            components.host = Self.pushSubscriptionHost
            components.path = "/" + Self.pushSubscriptionManagePath
        case .pushSubscriptionSubscribe:
            components.host = Self.pushSubscriptionHost
            components.path = "/" + Self.pushSubscriptionSubscribePath
        }
        // Fallback should never trigger; host strings above are always valid.
        return components.url ?? URL(string: "\(Self.scheme)://home")!
    }

    init?(url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        // pathComponents drops the leading "/" element after the host.
        let segments = url.pathComponents.filter { $0 != "/" }.map { $0.removingPercentEncoding ?? $0 }
        switch url.host {
        case "home":
            self = .home
        case "reviews":
            self = .reviews
        case "network-audit":
            self = .networkAudit
        case "testflight":
            self = .testFlight
        case "remote-config":
            self = .remoteConfig
        case "certificates":
            self = .certificates
        case "app" where segments.count >= 2:
            self = .app(accountId: segments[0], appId: segments[1])
        case "review" where segments.count >= 3:
            self = .review(accountId: segments[0], appId: segments[1], reviewId: segments[2])
        case "reimport" where segments.count >= 1:
            self = .reimport(accountId: segments[0])
        case "analytics" where segments.count >= 2:
            self = .analyticsDashboard(accountId: segments[0], projectId: segments[1])
        case "today":
            self = .today
        case "delivery" where segments.count >= 3:
            self = .delivery(accountId: segments[0], repositoryId: segments[1], runId: segments[2])
        case "run" where segments.count >= 3:
            self = .pipelineRun(accountId: segments[0], repositoryId: segments[1], runId: segments[2])
        case "pull-request" where segments.count >= 3:
            guard let number = Int(segments[2]), number > 0 else { return nil }
            self = .pullRequest(accountId: segments[0], repositoryId: segments[1], number: number)
        case "repository" where segments.count >= 2:
            self = .repository(accountId: segments[0], repositoryId: segments[1])
        case "revenue" where segments.count >= 2:
            self = .revenue(accountId: segments[0], appId: segments[1])
        case Self.pushSubscriptionHost where segments.count == 1:
            switch segments[0] {
            case Self.pushSubscriptionManagePath:    self = .pushSubscriptionManage
            case Self.pushSubscriptionSubscribePath: self = .pushSubscriptionSubscribe
            default: return nil
            }
        default:
            return nil
        }
    }

    /// The billing pushes' links (the relay sends them verbatim).
    private static let pushSubscriptionHost = "push-subscription"
    private static let pushSubscriptionManagePath = "manage"
    private static let pushSubscriptionSubscribePath = "subscribe"

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }
}
