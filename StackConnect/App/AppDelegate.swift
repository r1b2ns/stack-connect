import BackgroundTasks
import UIKit
import UserNotifications

class AppDelegate: NSObject, UIApplicationDelegate {

    private static let refreshTaskIdentifier = "zeroSixteen.stackconnect.refresh"

    /// Minimum interval the OS will respect before launching the next refresh.
    /// iOS may launch later (or never), depending on usage patterns.
    private static let refreshEarliestInterval: TimeInterval = 30 * 60 // 30 minutes

    /// Versioned flag guarding the one-time purge of analytics CSVs left behind by
    /// the pre-per-app (category-rooted) storage layout. Bump the `.vN` suffix if a
    /// future migration needs the cleanup to run again.
    private static let didPurgeLegacyAnalyticsFilesKey = "analytics.didPurgeLegacyUnscopedFiles.v1"

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        #if DEBUG
        // Fake data mode (DEBUG only) runs on an in-memory store; see the
        // Keychain maintenance guard below.
        let isFakeDataMode = FakeDataMode.current.isEnabled
        #else
        let isFakeDataMode = false
        #endif

        UNUserNotificationCenter.current().delegate = self
        // The relay's alert pushes (flag `ciLiveActivity`): their categories
        // (the deploy approval's Approve / Reject). Harmless while OFF: no
        // push carries them then.
        UNUserNotificationCenter.current().setNotificationCategories(PushNotificationCategory.all)
        // No permission prompt here: it is asked only in the push onboarding's
        // permission step, after the user subscribes (`PushOnboardingViewModel`).
        // `notifications_enabled`: now and whenever the app becomes active
        // (the user may change the permission in Settings).
        NotificationPermissionService.shared.startObserving()

        // One-time cleanup of analytics CSVs orphaned by the pre-per-app storage
        // layout. Runs off the launch path (utility priority) so it never blocks
        // UI, and only once — guarded by a versioned UserDefaults flag.
        if !UserDefaults.standard.bool(forKey: Self.didPurgeLegacyAnalyticsFilesKey) {
            Task.detached(priority: .utility) {
                AnalyticsReportFileStore.purgeLegacyUnscopedFiles()
                UserDefaults.standard.set(true, forKey: Self.didPurgeLegacyAnalyticsFilesKey)
            }
        }

        // Keychain items the background needs become readable after the first
        // unlock (one-time migration), and writes deferred while the device was
        // locked are replayed on unlock. Never on the fake data mode's in-memory
        // store, nor on the simulator's real Keychain while unit tests run.
        let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if !isFakeDataMode && !isUnitTestHost {
            KeychainProtectedDataMaintenance.shared.start(with: KeychainStorable.shared)
        }

        registerBackgroundRefresh()
        scheduleBackgroundRefresh()
        return true
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        scheduleBackgroundRefresh()
    }

    // MARK: - Remote notifications (alert pushes, flag `ciLiveActivity`)

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in await PushAlertTokenController.shared.didRegister(deviceToken: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in PushAlertTokenController.shared.didFailToRegister(error) }
    }

    /// The relay's silent `sync` pushes ("Background checks"): the
    /// background refresh's work, bounded (`SilentPushSyncHandler`). Any
    /// other push: no data.
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        guard SilentPushSyncHandler.isSyncPush(userInfo) else {
            Log.print.debug("[SilentPush] Remote notification ignored: not a sync push")
            completionHandler(.noData)
            return
        }
        // UIKit calls this on the main thread: the handler calls the
        // completion exactly once, synchronously when iOS's time expires.
        MainActor.assumeIsolated {
            let handled = SilentPushSyncHandler.shared.handle(userInfo: userInfo) { result in
                completionHandler(result.fetchResult)
            }
            if !handled { completionHandler(.noData) }
        }
    }

    /// A background wake with no payload: the Simulator's `simctl push` of a
    /// content-available payload arrives here (SpringBoard's background
    /// fetch task carries no notification), not in
    /// `didReceiveRemoteNotification`. The app never sets a minimum
    /// background fetch interval, so iOS sends no other fetch: the same
    /// bounded sync as a `sync` push.
    func application(
        _ application: UIApplication,
        performFetchWithCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        MainActor.assumeIsolated {
            SilentPushSyncHandler.shared.handleBackgroundWake { result in
                completionHandler(result.fetchResult)
            }
        }
    }

    // MARK: - Background refresh

    private func registerBackgroundRefresh() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Self.handle(refreshTask: refreshTask)
        }
    }

    private func scheduleBackgroundRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: Self.refreshEarliestInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
            Log.print.notice("[BGTask] Refresh scheduled")
        } catch {
            Log.print.error("[BGTask] Failed to schedule refresh: \(error.localizedDescription)")
        }
    }

    private static func handle(refreshTask: BGAppRefreshTask) {
        Log.print.notice("[BGTask] Refresh launched")

        // Reschedule before doing work so we don't lose the cadence if anything throws.
        Task { @MainActor in
            (UIApplication.shared.delegate as? AppDelegate)?.scheduleBackgroundRefresh()
        }

        let work = Task { @MainActor in
            await SyncService.shared.syncAll(mode: .lightweight, trigger: .background, screen: nil).value
        }

        refreshTask.expirationHandler = {
            Log.print.warning("[BGTask] Refresh expired before completion")
            work.cancel()
        }

        Task {
            await work.value
            let success = !work.isCancelled
            Log.print.notice("[BGTask] Refresh finished (success=\(success))")
            refreshTask.setTaskCompleted(success: success)
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {

    // Present notifications as a banner AND keep them in Notification Center
    // (`.list`) even when the app is in the foreground.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    // A tap opens the notification's deep link (`deeplink` of the local
    // notifications, `sc.deepLink` of the relay's alert pushes); Approve /
    // Reject of a deploy approval push reviews the deployment in the
    // background, then completes.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let outcome = NotificationResponseRouter.outcome(userInfo: response.notification.request.content.userInfo,
                                                         actionIdentifier: response.actionIdentifier)
        switch outcome {
        case .open(let url):
            Task { @MainActor in DeepLinkRouter.shared.open(url, source: .notification) }
            completionHandler()
        case .reviewDeployment(let request):
            Task { @MainActor in
                await DeploymentApprovalHandler.shared.handle(request)
                completionHandler()
            }
        case .sharePermissionRequest(let request):
            Task { @MainActor in PermissionRequestSharePresenter.shared.share(request) }
            completionHandler()
        case .none:
            completionHandler()
        }
    }
}
