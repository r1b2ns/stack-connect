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
/// - `project`      → `stackconnect://project/{uuid}` (a project's home, flag
///   `projects`; Spotlight and the project home-screen widget. Ignored, the
///   Home opens, while the flag is OFF)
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
    case project(id: UUID)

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
        case let .project(id):
            components.host = "project"
            components.path = "/" + id.uuidString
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
        case "project" where segments.count >= 1:
            guard let id = UUID(uuidString: segments[0]) else { return nil }
            self = .project(id: id)
        default:
            return nil
        }
    }

    private static func encode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }
}
