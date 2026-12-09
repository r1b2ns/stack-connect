import Foundation

@MainActor
enum HomeWidgetRegistry {

    static let defaultConfigurations: [HomeWidgetConfiguration] = []

    /// - Parameters:
    ///   - scope: what the widget reads: every account (the global Home, the
    ///     default) or one project's items (a project dashboard).
    ///   - firebaseWidgets: what the Firebase Analytics widgets read
    ///     (`nil` ⇒ a refresher over `storage`).
    ///   - projectServices: the network services of the project widgets that
    ///     need one (Downloads, TestFlight, Remote Config, CI; `nil` ⇒ live).
    static func make(
        for configuration: HomeWidgetConfiguration,
        storage: PersistentStorable,
        scope: WidgetScope = .everything,
        firebaseWidgets: FirebaseAnalyticsWidgetRefreshing? = nil,
        projectServices: ProjectWidgetServices? = nil
    ) -> any HomeWidget {
        switch configuration.kind {
        case .inReview:
            return InReviewWidget(configuration: configuration, storage: storage, scope: scope)
        case .awaitingRelease:
            return AwaitingReleaseWidget(configuration: configuration, storage: storage, scope: scope)
        case .recentReviews:
            return RecentReviewsWidget(configuration: configuration, storage: storage, scope: scope)
        case .firebaseRealtime:
            return FirebaseRealtimeHomeWidget(configuration: configuration, storage: storage, scope: scope,
                                              refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage))
        case .firebaseActiveUsers:
            return FirebaseActiveUsersHomeWidget(configuration: configuration, storage: storage, scope: scope,
                                                 refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage))
        case .firebaseStability:
            return FirebaseStabilityHomeWidget(configuration: configuration, storage: storage, scope: scope,
                                               refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage))
        case .currentRelease:
            return CurrentReleaseWidget(configuration: configuration, storage: storage, scope: scope)
        case .ratingAllStores:
            return RatingAllStoresWidget(configuration: configuration, storage: storage, scope: scope)
        case .crashesByRelease:
            return CrashesByReleaseWidget(configuration: configuration, storage: storage, scope: scope,
                                          refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage))
        case .downloads:
            return DownloadsWidget(configuration: configuration, storage: storage, scope: scope,
                                   service: (projectServices ?? .live()).downloads)
        case .playTracks:
            return PlayTracksWidget(configuration: configuration, storage: storage, scope: scope)
        case .remoteConfig:
            return RemoteConfigWidget(configuration: configuration, storage: storage, scope: scope,
                                      refresher: firebaseWidgets ?? FirebaseAnalyticsWidgetRefresher(storage: storage),
                                      service: (projectServices ?? .live()).remoteConfig)
        case .testFlight:
            return TestFlightWidget(configuration: configuration, storage: storage, scope: scope,
                                    service: (projectServices ?? .live()).testFlight)
        case .projectApps:
            return ProjectAppsWidget(configuration: configuration, storage: storage, scope: scope)
        case .codeCI:
            return CodeCIWidget(configuration: configuration, storage: storage, scope: scope,
                                service: (projectServices ?? .live()).codeCI)
        }
    }
}
