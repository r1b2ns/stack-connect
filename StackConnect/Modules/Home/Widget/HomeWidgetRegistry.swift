import Foundation

@MainActor
enum HomeWidgetRegistry {

    static let defaultConfigurations: [HomeWidgetConfiguration] = []

    /// - Parameter firebaseWidgets: what the Firebase Analytics widgets read
    ///   (`nil` ⇒ a refresher over `storage`).
    static func make(
        for configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        firebaseWidgets: FirebaseAnalyticsWidgetRefreshing? = nil
    ) -> any HomeWidget {
        switch configuration.kind {
        case .inReview:
            return InReviewWidget(configuration: configuration, storage: storage)
        case .awaitingRelease:
            return AwaitingReleaseWidget(configuration: configuration, storage: storage)
        case .recentReviews:
            return RecentReviewsWidget(configuration: configuration, storage: storage)
        case .firebaseRealtime:
            return FirebaseRealtimeHomeWidget(configuration: configuration, storage: storage,
                                              refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage))
        case .firebaseActiveUsers:
            return FirebaseActiveUsersHomeWidget(configuration: configuration, storage: storage,
                                                 refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage))
        case .firebaseStability:
            return FirebaseStabilityHomeWidget(configuration: configuration, storage: storage,
                                               refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage))
        }
    }
}
