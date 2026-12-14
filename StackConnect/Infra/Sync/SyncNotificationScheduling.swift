import Foundation

/// Posts the "fake push" local notifications of a background (lightweight)
/// sync: status changes, new reviews and Google Play release alerts. A seam so tests can see what a run
/// scheduled.
@MainActor
protocol SyncNotificationScheduling: AnyObject {
    func scheduleStatusChanges(_ changes: [SyncChange.StatusChange]) async
    func scheduleNewReviews(_ reviews: [SyncChange.NewReview]) async
    /// Google Play release and rollout changes, one grouped notification.
    func scheduleReleaseAlerts(_ alerts: [GooglePlayReleaseAlert]) async
}

/// `LocalNotificationService`, as the app posts them.
@MainActor
final class LocalSyncNotificationScheduler: SyncNotificationScheduling {

    func scheduleStatusChanges(_ changes: [SyncChange.StatusChange]) async {
        await LocalNotificationService.scheduleStatusChanges(changes)
    }

    func scheduleNewReviews(_ reviews: [SyncChange.NewReview]) async {
        await LocalNotificationService.scheduleNewReviews(reviews)
    }

    func scheduleReleaseAlerts(_ alerts: [GooglePlayReleaseAlert]) async {
        await LocalNotificationService.scheduleReleaseAlerts(alerts)
    }
}
