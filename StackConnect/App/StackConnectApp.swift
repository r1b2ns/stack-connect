import Combine
import SwiftUI
import SwiftData
import TipKit

@main
struct StackConnectApp: App {

    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var showOnboarding: Bool
    /// DEBUG fake data mode only: the push pages on their own
    /// (`-StackFakePushOnboarding YES`, `FakePushOnboardingScenario`).
    @State private var showPushOnboarding = false
    @State private var showReleaseNotes: Bool
    @State private var releaseNotes: ReleaseNotes?

    private let modelContainer: ModelContainer
    private let releaseNotesPresenter = ReleaseNotesPresenter()
    /// Finishes tip transactions completed outside the tip jar (Ask to Buy,
    /// interrupted purchases). Lives as long as the app; `nil` in a unit-test host.
    private let tipJarTransactionObserver: TipJarTransactionObserver?
    /// StackConnect Push renewals, refunds and expiries (finished and
    /// reported to the push service).
    private let pushTransactionObserver: PushTransactionObserver?

    init() {
        // The on-device network audit (flag `networkAudit`) goes in first,
        // before Firebase or any screen builds a URLSession, so every session
        // made from the default / ephemeral configurations is recorded.
        #if DEBUG
        let isFakeDataMode = FakeDataMode.current.isEnabled
        #else
        let isFakeDataMode = false
        #endif
        NetworkAuditBootstrap.install(isUnitTestHost: Self.isUnitTestHost, isFakeDataMode: isFakeDataMode)

        #if DEBUG
        // UI tests (`-UITestsDisableAnimations YES`): no animation to wait
        // for, before the first window shows.
        UITestAnimations.installIfRequested()

        // The StackAudit debug inspector (shake to open), right after the
        // network audit (it wraps its configuration getters: StackAudit first,
        // then the network audit) and before Firebase, Remote Config or any
        // later flag read, so those sessions and reads are captured too. Not in
        // fake data mode (it would bypass the fake network guard) nor in a
        // unit-test host.
        StackAuditBootstrap.start(isFakeDataMode: isFakeDataMode, isUnitTestHost: Self.isUnitTestHost)
        #endif

        // The core's diagnostic log sink goes in before anything can `connect`
        // (fake data mode included: the fakes just never produce core lines).
        CoreLoggerInstaller.shared.install()

        // Analytics first, before the app delegate and any view: builds
        // `AnalyticsService.shared` (configuring Firebase only when
        // GoogleService-Info.plist is bundled) and applies the user's opt-out
        // setting to the SDK before anything can be tracked.
        AnalyticsService.shared.applyCollectionSetting()

        // Remote feature flags, right after Firebase was (maybe) configured and
        // before any screen reads a flag: the values activated by an earlier
        // launch apply before the first frame, then the launch fetch, real-time
        // Remote Config updates and every return to the foreground apply live
        // (`FeatureFlagsStore`): screens update without a relaunch.
        RemoteFeatureFlagsBootstrap.install(firebaseConfigured: AnalyticsBootstrap.didConfigureFirebase)
        if !Self.isUnitTestHost {
            // The widget extension can't read `FeatureFlags`: mirror
            // `googlePlayAccounts` into the App Group now and on
            // every flag change (timelines reload when a value changed). Each
            // snapshot write widens Google Play to "flag ON or a stored Google
            // Play account" (`WidgetDashboardSnapshotWriter.write`).
            WidgetFeatureFlagsMirror.shared.start()
        }

        // Listen to `Transaction.updates` as early as possible, so a tip
        // approved while the app was closed is finished right away.
        tipJarTransactionObserver = Self.isUnitTestHost ? nil : TipJarTransactionObserver()
        // Same for StackConnect Push: a renewal or a refund made while the
        // app was closed reaches the push service (`PushEntitlementSync`).
        pushTransactionObserver = Self.isUnitTestHost ? nil : PushTransactionObserver()

        let hasSeenWelcome = UserDefaults.standard.bool(forKey: Self.hasSeenWelcomeKey)
        // Highlights gated by a feature flag (`featureFlag` in the JSON) show
        // only while it is ON: the remote values activated so far were applied
        // just above. Decided once, at launch: the sheet is not rebuilt when a
        // flag changes later.
        let notes = ReleaseNotes.load()?.visible(featureFlags: .shared)
        let presenter = ReleaseNotesPresenter()
        _releaseNotes = State(initialValue: notes)

        // A fresh install gets the onboarding (`Modules/Onboarding`), which
        // marks the current version's release notes as seen when it ends.
        // Existing users (the onboarding, or the welcome screen before it,
        // or release notes already seen) never see it: they get the release
        // notes on every app update (once per version).
        _showOnboarding = State(initialValue: !hasSeenWelcome)
        _showReleaseNotes = State(initialValue: hasSeenWelcome && notes != nil && presenter.shouldPresent)

        do {
            let container = try Self.makeModelContainer()
            self.modelContainer = container
            SwiftDataStorable.shared = SwiftDataStorable.make(modelContainer: container)
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }

        // The app lock (Settings › Security), right after the preferences
        // store is ready (the fake data mode swaps it in `makeModelContainer`):
        // a launch with the lock on starts locked, before any screen shows.
        if !Self.isUnitTestHost {
            _ = AppLockController.shared
        }

        // Analytics derived from storage, now that it's ready: the account
        // user properties (kept in sync on every account change) and the
        // existing-install check of the one-shot `first_apps_loaded`. Not in a
        // unit-test host, which must not read the simulator's real store.
        if !Self.isUnitTestHost {
            // Once per device: what the removed Projects feature stored
            // (saved projects, its widgets' caches and snapshot) is deleted,
            // so the new Projects start clean. Never in the fake data mode
            // (its own store has no legacy data).
            if !isFakeDataMode {
                Task { @MainActor in
                    await LegacyProjectsCleanup(storage: SwiftDataStorable.shared).runIfNeeded()
                }
            }
            AnalyticsUserPropertiesUpdater.shared.start()
            // `install_channel` (debug / sandbox / app_store), once per
            // launch, so internal and App Review devices can be filtered out.
            InstallChannelReporter.shared.start()
            // Signs in again on its own, with the saved password, to an Apple
            // ID whose session expired (foreground only, once per expiry).
            AppleSessionAutoReauthenticator.shared.start()
            // CI Live Activities, over push only: forwards the ActivityKit
            // push tokens to the relay on every launch (background launches
            // for push-to-start included) while a repository is turned on in
            // Settings › Push. Never starts one itself.
            LiveActivityTokenObserver.shared.start()
            // App review Live Activities (Phase 4): the review push-to-start
            // token while an App Store Connect app is on in Settings › Push ›
            // App Store Connect.
            LiveActivityTokenObserver.appReview.start()
            // Code host and App Store Connect alert pushes: while a
            // repository or an App Store Connect app is turned on and
            // notifications are allowed, the APNs device token sent to the
            // relay when it changed, and the webhooks' events brought up to
            // date once per launch. Nothing turned on clears the token.
            PushAlertTokenController.shared.start()
            // The relay forgot the device (401) and the client registered
            // it again: the turned-on repositories' webhooks are created
            // again for the new owner.
            CIPushSubscriptionService.shared.startObservingRelayReRegistration()
            // Same for the App Store Connect apps' webhooks and the revenue
            // hooks (App Store Server Notifications URLs, Google Play Pub/Sub
            // push subscriptions): all moved by API, nothing to paste.
            AppStorePushService.shared.startObservingRelayReRegistration()
            AppStoreRevenueAlertService.shared.startObservingRelayReRegistration()
            GooglePlayRevenueAlertService.shared.startObservingRelayReRegistration()
            // StackConnect Push billing: every registration of the device
            // reports the subscription (no user action), and at launch a
            // report that failed before, or a subscription the push service
            // doesn't know yet, is sent again. After the fake data mode
            // swapped the relay (`makeModelContainer`).
            PushEntitlementSync.shared.start()
            FirstAppsLoadedTracker.shared.seedForExistingInstall(storage: SwiftDataStorable.shared)
            // The user's apps in Spotlight, rebuilt after every sync and
            // account change. Never the demo apps of the fake data mode.
            if !isFakeDataMode {
                AppSpotlightIndexer.shared.start(syncState: SyncService.shared.$state.eraseToAnyPublisher())
            }
        }

        try? Tips.configure([
            .displayFrequency(.immediate),
            .datastoreLocation(.applicationDefault)
        ])

        #if DEBUG
        // Demo / screenshot sessions start straight on the dashboard: no
        // onboarding, release notes or tips over the fake data.
        if FakeDataMode.current.isEnabled {
            // `-StackFakeShowOnboarding YES` shows it anyway (the push
            // pages inside it, `FakePushOnboardingScenario`).
            _showOnboarding = State(initialValue: FakePushOnboardingScenario.current?.showsOnboarding ?? false)
            _showPushOnboarding = State(initialValue: FakePushOnboardingScenario.current?.showsPushOnboarding ?? false)
            _showReleaseNotes = State(initialValue: false)
            Tips.hideAllTipsForTesting()
        }
        #endif
    }

    /// The App Group store shared with the widget extension, or — in the DEBUG
    /// fake data mode — a private store with demo accounts, after every backend
    /// seam has been swapped for its fake (`FakeDataBootstrap`).
    @MainActor
    private static func makeModelContainer() throws -> ModelContainer {
        #if DEBUG
        if FakeDataMode.current.isEnabled {
            return try FakeDataBootstrap.install(mode: .current)
        }
        #endif
        let configuration = ModelConfiguration(
            groupContainer: .identifier(AppGroup.identifier)
        )
        return try ModelContainer(for: PersistedItem.self, configurations: configuration)
    }

    /// `UserDefaults` key set once the onboarding (or, before it, the
    /// welcome screen or the release notes) was seen. Kept from the welcome
    /// screen's days so existing users never see the onboarding.
    static let hasSeenWelcomeKey = "hasSeenWelcome"

    /// After a factory reset: the onboarding of a fresh install, except in
    /// the DEBUG fake data mode (demo and UI test sessions skip it).
    static func showsOnboardingAfterReset(hasSeenWelcome: Bool, isFakeDataMode: Bool) -> Bool {
        !hasSeenWelcome && !isFakeDataMode
    }

    private static var isFakeDataMode: Bool {
        #if DEBUG
        FakeDataMode.current.isEnabled
        #else
        false
        #endif
    }

    /// The app is the host of a unit-test run: it shows no UI, so the Home
    /// never starts a sync against the simulator's real accounts (network and
    /// Google Play quota) while tests run.
    private static let isUnitTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    var body: some Scene {
        WindowGroup {
            if Self.isUnitTestHost {
                Color.clear
            } else {
                buildRoot()
                    // Dates, durations and lists rendered by SwiftUI (Text with
                    // a format, DatePicker, Charts axes) follow the language the
                    // app shows, keeping the user's region. See `AppLocale`.
                    .environment(\.locale, .app)
                    .uiTestAnimationsDisabledInDebug()
            }
        }
        // Menu bar (Mac) and hardware keyboard shortcuts (iPad), driven by
        // the split view's selection.
        .commands { AppCommands() }
    }

    @ViewBuilder
    private func buildRoot() -> some View {
        AppRootViewFactory.build()
            .offlineBanner()
            // "Sign in again" when an Apple ID session expires (accounts
            // added with Sign in with Apple ID).
            .appleSessionExpiryPrompt()
            // "Ask an Admin" from a notification (a refused deployment
            // review): the share sheet with the permission request.
            .permissionRequestSharePrompt()
            // App Store review request after a successful foreground sync,
            // every third launch, at most once per launch; then the Home tip
            // card (never in the same launch as a review request).
            .reviewPromptOnSuccessfulSync()
            .fullScreenCover(isPresented: $showOnboarding) {
                OnboardingFlowViewFactory.build {
                    // Finished or skipped: done for good. A fresh install
                    // already saw what is new, so the current version's
                    // release notes don't follow.
                    UserDefaults.standard.set(true, forKey: Self.hasSeenWelcomeKey)
                    releaseNotesPresenter.markAsSeen()
                    // The push pages were offered inside it: the prompt
                    // after an update is for earlier users only.
                    PushUpdatePromptPreferences().markShown()
                    showOnboarding = false
                }
            }
            .fullScreenCover(isPresented: $showPushOnboarding) {
                buildFakePushOnboarding()
            }
            .sheet(isPresented: $showReleaseNotes) {
                if let releaseNotes {
                    ReleaseNotesView(releaseNotes: releaseNotes) {
                        releaseNotesPresenter.markAsSeen()
                        // Showing the release notes also completes onboarding,
                        // so the onboarding won't appear afterwards.
                        UserDefaults.standard.set(true, forKey: Self.hasSeenWelcomeKey)
                        showReleaseNotes = false
                    }
                    .interactiveDismissDisabled(true)
                }
            }
            // Settings › "Delete All Accounts" left the app as freshly
            // installed: the onboarding shows again (never over fake data).
            .onReceive(AppResetSession.shared.$generation.dropFirst()) { _ in
                showOnboarding = Self.showsOnboardingAfterReset(
                    hasSeenWelcome: UserDefaults.standard.bool(forKey: Self.hasSeenWelcomeKey),
                    isFakeDataMode: Self.isFakeDataMode
                )
            }
            // The StackConnect Push pages over the Home, once, for users who
            // completed the onboarding before them (never over the
            // onboarding, release notes, the app lock or another sheet).
            .pushUpdatePrompt(isSuppressed: showOnboarding || showReleaseNotes || showPushOnboarding)
            .modelContainer(modelContainer)
            // The account deletion screen's window, above every sheet and
            // cover while an account (or every account) is being deleted,
            // below the app lock's.
            .accountDeletionCover()
            // The app lock's window, above every sheet and cover of the scene
            // (lock screen, and the privacy cover of the app switcher).
            .appLockCover()
    }

    /// The push pages on their own, scripted by the launch arguments (DEBUG
    /// fake data mode only); empty otherwise.
    @ViewBuilder
    private func buildFakePushOnboarding() -> some View {
        #if DEBUG
        if let scenario = FakePushOnboardingScenario.current {
            PushOnboardingViewFactory.build(context: scenario.context, startStep: scenario.startStep) { _ in
                showPushOnboarding = false
            }
        }
        #endif
    }
}

private extension View {
    /// `uiTestAnimationsDisabled()` in DEBUG (UI tests); identity in Release.
    @ViewBuilder
    func uiTestAnimationsDisabledInDebug() -> some View {
        #if DEBUG
        uiTestAnimationsDisabled()
        #else
        self
        #endif
    }
}
