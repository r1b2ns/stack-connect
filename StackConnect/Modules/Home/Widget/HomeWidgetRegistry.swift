import Foundation

@MainActor
enum HomeWidgetRegistry {

    static let defaultConfigurations: [HomeWidgetConfiguration] = []

    /// - Parameters:
    ///   - firebaseWidgets: what the Firebase Analytics widgets read
    ///     (`nil` ⇒ a refresher over `storage`).
    ///   - featureFlags: which code host accounts Running Pipelines reads
    ///     (the ones the sync covers).
    static func make(
        for configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        firebaseWidgets: FirebaseAnalyticsWidgetRefreshing? = nil,
        featureFlags: FeatureFlags = .shared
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
        case .runningPipelines:
            return RunningPipelinesWidget(configuration: configuration, storage: storage, featureFlags: featureFlags)
        }
    }
}
