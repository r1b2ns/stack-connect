#if DEBUG
import ActivityKit
import Foundation
import StackCore

/// `-StackFakeLiveActivities YES` (with `-StackFakeData YES`): starts the two
/// demo Live Activities locally with `Activity.request`, so the real widget
/// extension draws them on the Lock Screen and in the Dynamic Island (App
/// Store screenshots). In production the app never starts one: the push
/// service does, by APNs push-to-start, and `xcrun simctl push` can't send those.
///
/// Both activities carry exactly the fields the push service writes, English
/// stage names included:
/// 1. A GitHub Actions run of `northwind-labs/trailhead-ios`: "Release #808"
///    on `release/3.2`, Build (done) → Archive and upload (running) →
///    TestFlight (pending), the Running Pipelines run of the fake data.
/// 2. App Review of Ledger Pocket 2.7.0 (iOS), In Review.
///
/// The review activity's attributes carry ids only: the extension reads the
/// app's name, version and icon from the App Group (`AppStoreHookDirectory`,
/// `WidgetIconCache`), which the fake data mode otherwise keeps private. So
/// this switch writes one demo hook entry ("Ledger Pocket", disabled, owned
/// by the fake account) and its icon there. A fake data launch without the
/// switch removes that entry again.
@MainActor
enum FakeLiveActivityStarter {

    /// The demo hook's id in the App Group directory.
    static let reviewHookId = "fake-live-activity-ledger"

    /// Starts the demo activities (`mode.startsLiveActivities`), after ending
    /// every activity already running so relaunches never pile them up.
    /// Without the switch, only removes the demo hook entry.
    static func startIfRequested(mode: FakeDataMode, now: Date = Date()) {
        guard mode.isEnabled else { return }
        guard mode.startsLiveActivities else {
            removeReviewHook()
            return
        }
        writeReviewDisplay(now: now)
        Task { @MainActor in
            await endAll()
            start(now: now)
        }
    }

    // MARK: - CI run

    static let ciAccountId = FakeDataSeeder.AccountID.northwindGitHub
    static let ciRepositoryName = "northwind-labs/trailhead-ios"
    static let ciRepositoryId = "github:\(ciRepositoryName)"
    static let ciRunId = FakeCodeHostCatalog.runningRunId
    static let ciBranch = "release/3.2"

    /// The attributes the push service sends for a run.
    static func ciAttributes() -> CIRunActivityAttributes {
        CIRunActivityAttributes(
            runKey: CIRunActivityAttributes.runKey(accountId: ciAccountId, repositoryId: ciRepositoryId, runId: ciRunId),
            accountId: ciAccountId,
            repositoryId: ciRepositoryId,
            runId: ciRunId,
            host: .github,
            repositoryName: ciRepositoryName,
            workflowName: "Release",
            ref: ciBranch,
            runNumber: "#808",
            deepLink: widgetLink(DeepLink.pipelineRun(accountId: ciAccountId, repositoryId: ciRepositoryId, runId: ciRunId).url),
            title: "Release #808",
            triggerLine: "push by avery-j on \(ciBranch)",
            repositoryShortName: "trailhead-ios"
        )
    }

    /// The content state for a running run whose second of
    /// three jobs runs: started 6 minutes ago, expected to end in 5.
    static func ciState(now: Date) -> CIRunActivityAttributes.ContentState {
        let current = "Archive and upload"
        return CIRunActivityAttributes.ContentState(
            phase: .running,
            currentStep: current,
            stepIndex: 2,
            stepCount: 3,
            completedFraction: 1.0 / 3.0,
            startedAt: now.addingTimeInterval(-6 * 60),
            expectedEndAt: now.addingTimeInterval(5 * 60),
            finishedAt: nil,
            updatedAt: now,
            stages: [
                StackStageStrip.Stage(title: "Build", tone: .done),
                StackStageStrip.Stage(title: current, tone: .running, isHighlighted: true, isActive: true),
                StackStageStrip.Stage(title: "TestFlight", tone: .pending)
            ],
            currentStage: current,
            currentJob: nil,
            stagesLabel: "\(current), job 2 of 3",
            approvalJobId: nil
        )
    }

    // MARK: - App Review

    static var reviewApp: FakeASCAppSeed { FakeAppStoreConnectCatalog.ledger }
    static let reviewVersion = "2.7.0"

    /// The fake App Store Connect's id of Ledger Pocket 2.7.0 (iOS).
    static var reviewVersionId: String {
        "ver-\(FakeAppStoreConnectCatalog.slug(reviewApp.name))-\(FakeAppStoreConnectCatalog.slug("IOS"))-\(reviewVersion)"
    }

    /// The attributes of the review's start payload.
    static func reviewAttributes() -> AppReviewActivityAttributes {
        AppReviewActivityAttributes(
            activityKey: AppReviewActivityAttributes.activityKey(hookId: reviewHookId, versionId: reviewVersionId),
            hookId: reviewHookId,
            versionId: reviewVersionId
        )
    }

    /// The content state for a review: In Review for 25 minutes.
    static func reviewState(now: Date) -> AppReviewActivityAttributes.ContentState {
        AppReviewActivityAttributes.ContentState(
            state: "IN_REVIEW",
            phase: .inReview,
            since: now.addingTimeInterval(-25 * 60),
            updatedAt: now
        )
    }

    /// The App Group hook entry the extension reads the app's name, version
    /// and icon from. Disabled, and owned by the fake account: no real screen
    /// acts on it.
    static func reviewHookEntry(now: Date) -> AppStoreHookEntry {
        AppStoreHookEntry(
            hookId: reviewHookId,
            accountId: FakeDataSeeder.AccountID.northwindAppStore,
            appId: reviewApp.id,
            appName: reviewApp.name,
            bundleId: reviewApp.bundleId,
            iconUrl: FakeAppStoreConnectCatalog.iconURL(for: reviewApp),
            webhookId: "fake-live-activity-webhook",
            isEnabled: false,
            eventTypes: [],
            versions: [reviewVersionId: reviewVersion],
            enabledAt: now
        )
    }

    // MARK: - ActivityKit

    private static func endAll() async {
        let runs = await ActivityKitTokenSource<CIRunActivityAttributes>().endAllImmediately()
        let reviews = await ActivityKitTokenSource<AppReviewActivityAttributes>.appReview().endAllImmediately()
        Log.print.info("[FakeData] Ended \(runs + reviews) Live Activities before starting the demo ones")
    }

    private static func start(now: Date) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            Log.print.warning("[FakeData] Live Activities are turned off: no demo activity started")
            return
        }
        do {
            // The push service's stale date for a live run: 20 minutes.
            _ = try Activity.request(
                attributes: ciAttributes(),
                content: ActivityContent(state: ciState(now: now), staleDate: now.addingTimeInterval(20 * 60), relevanceScore: 100),
                pushType: nil
            )
            _ = try Activity.request(
                attributes: reviewAttributes(),
                content: ActivityContent(state: reviewState(now: now), staleDate: nil, relevanceScore: 50),
                pushType: nil
            )
            Log.print.notice("[FakeData] Demo Live Activities started (-StackFakeLiveActivities)")
        } catch {
            Log.print.error("[FakeData] Demo Live Activity not started: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - App Group

    /// The real App Group hook directory (the fake data mode points
    /// `AppStoreHookDirectory.shared` at a private folder).
    private static var appGroupHooks: AppStoreHookDirectory? {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier) else {
            return nil
        }
        let url = base.appendingPathComponent("PushAlerts", isDirectory: true)
            .appendingPathComponent(AppStoreHookDirectory.fileName)
        return AppStoreHookDirectory(fileURL: url)
    }

    /// Writes the demo hook entry and Ledger Pocket's icon into the App Group.
    private static func writeReviewDisplay(now: Date) {
        let entry = reviewHookEntry(now: now)
        if let hooks = appGroupHooks {
            do {
                try hooks.write(hooks.allEntries().filter { $0.hookId != reviewHookId } + [entry])
            } catch {
                Log.print.error("[FakeData] Demo review hook not written: \(error.localizedDescription, privacy: .public)")
            }
        }
        guard let iconUrl = entry.iconUrl, let url = URL(string: iconUrl), let png = FakeMedia.pngData(for: url) else { return }
        // `WidgetIconCache` keys files by its own hash of the URL: resolve the
        // App Group file through it, with the private override lifted.
        let override = WidgetIconCache.directoryOverride
        WidgetIconCache.directoryOverride = nil
        let fileURL = WidgetIconCache.fileURL(forIconURL: iconUrl)
        WidgetIconCache.directoryOverride = override
        guard let fileURL else { return }
        do {
            try png.write(to: fileURL, options: .atomic)
        } catch {
            Log.print.error("[FakeData] Demo review icon not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Removes the demo hook entry from the App Group, if a previous launch
    /// with the switch left it there.
    private static func removeReviewHook() {
        guard let hooks = appGroupHooks else { return }
        let entries = hooks.allEntries()
        guard entries.contains(where: { $0.hookId == reviewHookId }) else { return }
        try? hooks.write(entries.filter { $0.hookId != reviewHookId })
    }

    /// The run's link plus `?source=widget`.
    private static func widgetLink(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "source", value: "widget")]
        return components.url ?? url
    }
}
#endif
