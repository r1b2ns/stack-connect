import Foundation

/// Which App Store Connect event types an app's webhook carries, from the
/// alert categories on (plan `push-subscription.md`, "Phase 4 contract").
/// Every delivery is a relay request, so a webhook only carries what
/// something on the device needs. Pure: no I/O.
enum AppStoreWebhookEvents {

    /// Always on: it also feeds the app review Live Activity.
    static let base = [AppStoreWebhookEventType.appVersionStateUpdated.rawValue]

    /// Every event type the relay handles, in the order the lists are sent.
    static let all = AppStoreWebhookEventType.allCases.map(\.rawValue)

    /// The event types `category` needs on top of `base`.
    static func eventTypes(for category: PushAlertCategory) -> [String] {
        switch category {
        case .buildProcessing:
            return [AppStoreWebhookEventType.buildUploadStateUpdated.rawValue]
        case .testFlightReview:
            return [AppStoreWebhookEventType.externalBuildStateUpdated.rawValue]
        case .testFlightFeedback:
            return [AppStoreWebhookEventType.feedbackScreenshotCreated.rawValue,
                    AppStoreWebhookEventType.feedbackCrashCreated.rawValue]
        case .appVersionStatus:
            return []
        case .backgroundSync, .revenue, .revenueRenewals:
            // Not webhook events: the relay sends the silent pushes itself
            // and gets the App Store Server Notifications on its revenue
            // hooks.
            return []
        case .reviewRequested, .prReview, .prMerged, .prComment, .prCheckFailed, .ciFailedDefault,
             .deployment, .deploymentApproval, .release, .securityAlert, .star:
            return []
        }
    }

    /// `base` plus the event types of every App Store Connect category on
    /// (a category the preferences don't list counts as on), in `all`'s
    /// order.
    static func eventTypes(for preferences: PushAlertPreferences) -> [String] {
        var wanted = Set(base)
        for category in PushAlertCategory.appStoreConnect where preferences.isOn(category) {
            wanted.formUnion(eventTypes(for: category))
        }
        return all.filter { wanted.contains($0) }
    }

    /// Same set, whatever the order.
    static func isUpToDate(_ current: [String], wanted: [String]) -> Bool {
        Set(current) == Set(wanted)
    }
}
