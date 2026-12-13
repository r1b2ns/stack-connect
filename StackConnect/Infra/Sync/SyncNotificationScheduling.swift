import Foundation

/// Posts the "fake push" local notifications of a background (lightweight)
/// sync: status changes and new reviews. A seam so tests can see what a run
/// scheduled.
@MainActor
protocol SyncNotificationScheduling: AnyObject {
    func scheduleStatusChanges(_ changes: [SyncChange.StatusChange]) async
    func scheduleNewReviews(_ reviews: [SyncChange.NewReview]) async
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
}
