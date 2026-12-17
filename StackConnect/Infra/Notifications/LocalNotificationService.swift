import Foundation
import UserNotifications

/// Schedules the app's "fake push" local notifications. The app has no push
/// server, so background sync surfaces app status changes and new user reviews
/// as local notifications instead.
enum LocalNotificationService {

    /// Max lines listed in a grouped notification body before collapsing the rest.
    private static let maxLines = 5
    /// Max delivery notifications posted by one record.
    static let maxDeliveries = 3

    // Permission: asked only in the push onboarding's permission step, after
    // the user subscribes, through `NotificationPermissionService` (tracked).
    // Never asked from here.

    // MARK: - Scheduling

    /// One grouped notification for all status changes in this sync, App Store
    /// apps and Google Play releases alike (plan H8). A single change opens its
    /// app in its own store (`DeepLinkResolver`).
    static func scheduleStatusChanges(_ changes: [SyncChange.StatusChange]) async {
        guard !changes.isEmpty, await isAuthorized() else { return }

        let title: String
        let body: String
        let link: DeepLink

        if changes.count == 1, let change = changes.first {
            title = change.appName
            body = change.status.text
            link = .app(accountId: change.accountId, appId: change.appId)
        } else {
            title = String(localized: "\(changes.count) apps changed status")
            body = collapsedBody(changes.map { "\($0.appName) — \($0.status.text)" })
            link = .home
        }

        await post(title: title, body: body, deepLink: link, category: "status")
    }

    /// One grouped notification for all newly received reviews in this sync.
    static func scheduleNewReviews(_ reviews: [SyncChange.NewReview]) async {
        guard !reviews.isEmpty, await isAuthorized() else { return }

        let title: String
        let body: String
        let link: DeepLink

        if reviews.count == 1, let review = reviews.first {
            title = review.appName
            body = String(localized: "Received a new review")
            link = .review(accountId: review.accountId, appId: review.appId, reviewId: review.reviewId)
        } else {
            title = String(localized: "New reviews")
            // Group by app, preserving first-seen order.
            var order: [String] = []
            var byApp: [String: (name: String, count: Int)] = [:]
            for review in reviews {
                if byApp[review.appId] == nil {
                    order.append(review.appId)
                    byApp[review.appId] = (review.appName, 0)
                }
                byApp[review.appId]?.count += 1
            }
            let lines = order.compactMap { appId -> String? in
                guard let entry = byApp[appId] else { return nil }
                return String(localized: "\(entry.name) — \(entry.count) new reviews")
            }
            body = collapsedBody(lines)
            link = .home
        }

        await post(title: title, body: body, deepLink: link, category: "reviews")
    }

    /// The release alerts' category and thread: their notifications group
    /// together, apart from the status ones.
    static let releaseAlertsCategory = "googleplay-release"

    /// What a notification shows and opens.
    struct Content: Equatable {
        let title: String
        let body: String
        let deepLink: DeepLink
    }

    /// One grouped notification for all Google Play release and rollout
    /// changes of this sync (`releaseAlertsContent`).
    static func scheduleReleaseAlerts(_ alerts: [GooglePlayReleaseAlert]) async {
        guard let content = releaseAlertsContent(alerts), await isAuthorized() else { return }
        await post(title: content.title, body: content.body, deepLink: content.deepLink, category: releaseAlertsCategory,
                   threadIdentifier: releaseAlertsCategory)
    }

    /// The release alerts' notification: one app → its name as the title,
    /// one line per change ("Production: 4.2.0 in review"), opening the app;
    /// several apps → "3 Google Play release updates", one "App — change"
    /// line each, opening the Home. `nil` without alerts.
    static func releaseAlertsContent(_ alerts: [GooglePlayReleaseAlert]) -> Content? {
        guard let first = alerts.first else { return nil }
        let isOneApp = alerts.allSatisfy { $0.accountId == first.accountId && $0.packageName == first.packageName }
        if isOneApp {
            return Content(title: first.appName, body: collapsedBody(alerts.map(\.text)),
                           deepLink: .app(accountId: first.accountId, appId: first.packageName))
        }
        return Content(
            title: String(localized: "\(alerts.count) Google Play release updates",
                          comment: "Title of the grouped notification of Google Play release and rollout changes (several apps). The argument is the number of changes."),
            body: collapsedBody(alerts.map { "\($0.appName) — \($0.text)" }),
            deepLink: .home
        )
    }

    /// One notification per delivery that ended (ready or failed) since the
    /// last record (`DeliveryRecorder`): "Amperia QA 3.6.0 (2041) ready in
    /// TestFlight", "Ready after 18:40 · push by avery on deploy/qa/amperia".
    /// At most `maxDeliveries`; the rest stay in Today. Identified by the
    /// delivery, so the system never shows one twice.
    static func scheduleDeliveries(_ deliveries: [Delivery]) async {
        guard !deliveries.isEmpty, await isAuthorized() else { return }
        for delivery in deliveries.prefix(maxDeliveries) {
            await post(
                title: TodayDeliveryPresentation.title(delivery),
                body: TodayDeliveryPresentation.statusLine(delivery, now: delivery.endedAt ?? .now),
                deepLink: deepLink(for: delivery),
                category: "delivery",
                identifier: "delivery.\(delivery.id)"
            )
        }
    }

    /// A delivery notification opens the delivery's tracker.
    static func deepLink(for delivery: Delivery) -> DeepLink {
        .delivery(accountId: delivery.accountId, repositoryId: delivery.repository.id, runId: delivery.run.id)
    }

    // MARK: - Helpers

    static func collapsedBody(_ lines: [String]) -> String {
        guard lines.count > maxLines else { return lines.joined(separator: "\n") }
        let shown = lines.prefix(maxLines).joined(separator: "\n")
        let remaining = lines.count - maxLines
        return shown + "\n" + String(localized: "and \(remaining) more")
    }

    private static func isAuthorized() async -> Bool {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        default:
            return false
        }
    }

    private static func post(title: String, body: String, deepLink: DeepLink, category: String, identifier: String? = nil,
                             threadIdentifier: String? = nil) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let threadIdentifier {
            content.threadIdentifier = threadIdentifier
        }
        content.userInfo = ["deeplink": deepLink.url.absoluteString]

        let request = UNNotificationRequest(
            identifier: identifier ?? "\(category).\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
}
