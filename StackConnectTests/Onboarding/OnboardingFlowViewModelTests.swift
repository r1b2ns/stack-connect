import XCTest
import StackProtocols
@testable import StackConnect

// MARK: - Stubs

@MainActor
final class RecordingHomePreset: OnboardingHomePresetApplying {
    private(set) var applied: [[HomeWidgetKind]] = []
    func apply(_ kinds: [HomeWidgetKind]) { applied.append(kinds) }
}

@MainActor
final class StubOnboardingAccountSync: OnboardingAccountSyncing {
    var succeeds = true
    /// What a failed sync reports (`succeeds == false`).
    var failure = AnalyticsFailure(category: .network)
    var failedCount = 1
    /// Holds every sync until opened (open by default).
    var gate: AsyncGate?
    private(set) var syncCount = 0
    func syncNewAccounts() async -> OnboardingSyncResult {
        syncCount += 1
        await gate?.wait()
        return succeeds ? .success : .failed(failure, failedCount: failedCount)
    }
}

@MainActor
final class StubFirebaseAppsLoader: ProjectSuggestionFirebaseAppsLoading {
    var identifiers: [StackProjectItem: [String]] = [:]
    private(set) var callCount = 0
    func identifiers(of projects: [StackProjectItem], accounts: [AccountModel]) async -> [StackProjectItem: [String]] {
        callCount += 1
        return identifiers.filter { projects.contains($0.key) }
    }
}

/// An inventory that can be held mid-load.
@MainActor
final class GatedInventoryLoader: StackProjectInventoryLoading {
    var inventory: StackProjectInventory
    let gate = AsyncGate()
    private(set) var loadCount = 0
    init(_ inventory: StackProjectInventory) { self.inventory = inventory }
    func load() async -> StackProjectInventory {
        loadCount += 1
        await gate.wait()
        return inventory
    }
}

// MARK: - Tests

@MainActor
final class OnboardingFlowViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var preferences: MockKeyStorable!
    private var preset: RecordingHomePreset!
    private var analytics: MockAnalyticsTracker!
    private var accountSync: StubOnboardingAccountSync!
    private var projectStore: StackProjectStore!
    private var firebaseApps: StubFirebaseAppsLoader!
    /// The app lock step: unavailable (no passcode) unless a test turns it on.
    private var lockAuthenticator: MockDeviceOwnerAuthenticator!
    private var lockPreferences: AppLockPreferences!
    private var appLock: MockAppLock!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        preferences = MockKeyStorable()
        preset = RecordingHomePreset()
        analytics = MockAnalyticsTracker()
        accountSync = StubOnboardingAccountSync()
        projectStore = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        firebaseApps = StubFirebaseAppsLoader()
        lockAuthenticator = MockDeviceOwnerAuthenticator()
        lockAuthenticator.canAuthenticate = false
        lockPreferences = AppLockPreferences(storage: MockKeyStorable())
        appLock = MockAppLock()
    }

    override func tearDown() async throws {
        storage = nil
        preferences = nil
        preset = nil
        analytics = nil
        accountSync = nil
        projectStore = nil
        firebaseApps = nil
        lockAuthenticator = nil
        lockPreferences = nil
        appLock = nil
        try await super.tearDown()
    }

    /// Code hosts and Google Play ON, Projects ON unless told otherwise.
    private func makeSUT(
        flags: [FeatureFlag: Bool] = [:],
        inventory: StackProjectInventory = StackProjectInventory(),
        syncLockTimeout: Duration = .seconds(90)
    ) -> OnboardingFlowViewModel {
        makeSUT(flags: flags, inventoryLoader: StubStackProjectInventoryLoader(inventory), syncLockTimeout: syncLockTimeout)
    }

    private func makeSUT(
        flags: [FeatureFlag: Bool] = [:],
        inventoryLoader: StackProjectInventoryLoading,
        syncLockTimeout: Duration = .seconds(90)
    ) -> OnboardingFlowViewModel {
        var values: [FeatureFlag: Bool] = [
            .googlePlayAccounts: true, .projects: true
        ]
        values.merge(flags) { _, new in new }
        return OnboardingFlowViewModel(
            storage: storage,
            preferences: preferences,
            homePreset: preset,
            featureFlags: .testing(values),
            analytics: analytics,
            userProperties: analytics,
            accountSync: accountSync,
            projectStore: projectStore,
            inventoryLoader: inventoryLoader,
            firebaseProjects: nil,
            firebaseApps: firebaseApps,
            appLock: AppLockSwitch(preferences: lockPreferences, lock: appLock, authenticator: lockAuthenticator),
            // The push pages (always offered on iOS 17.2+, no flag) are
            // covered by `OnboardingPushStepTests`; here the flow is the one
            // without them, as on an older iOS.
            isPushOnboardingSupported: false,
            appLockConfirmationDelay: .zero,
            syncLockTimeout: syncLockTimeout
        )
    }

    /// Yields until `condition` holds (a few hundred hops at most).
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    // MARK: Event helpers

    private var screenViews: [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == AnalyticsEventName.screenView }
    }

    private func lastScreen() -> AnalyticsEvent? { screenViews.last }

    private func actions(_ action: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.action && $0.parameters[AnalyticsParameterKey.actionName] == .string(action.rawValue)
        }
    }

    private func taps(_ button: AnalyticsButton) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.buttonTap && $0.parameters[AnalyticsParameterKey.buttonName] == .string(button.rawValue)
        }
    }

    /// Welcome → profile (picked) → first connect loop.
    private func advanceToConnect(_ sut: OnboardingFlowViewModel, profile: OnboardingProfile = .developer) async {
        await sut.start()
        await sut.skip()
        sut.selectProfile(profile)
        await sut.primary()
    }

    /// Connects `account` through the wizard and waits for its first sync.
    private func connectAccount(_ sut: OnboardingFlowViewModel, _ account: AccountModel) async throws {
        _ = sut.connect(account.providerType)
        try await storage.save(account, id: account.id)
        await sut.wizardDidClose()
        for task in sut.syncTasks { await task.value }
    }

    // MARK: Welcome

    func testWelcomePagesThenProfile() async {
        let sut = makeSUT()
        await sut.start()

        XCTAssertEqual(sut.uiState.step, .welcome(1))
        XCTAssertEqual(lastScreen()?.parameters, ["screen_name": .string("onboarding_welcome"), "page": .int(1)])
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertNil(sut.uiState.progressPosition, "No progress bar on the welcome pages")

        await sut.primary()
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .welcome(3))
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.getStarted)
        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .profile)
        XCTAssertEqual(taps(.onboardingNext).map { $0.parameters["page"] }, [.int(1), .int(2), .int(3)])
        XCTAssertEqual(lastScreen()?.parameters["screen_name"], .string("onboarding_profile"))
    }

    func testSwipingToAWelcomePageMovesThereWithoutAButtonTap() async {
        let sut = makeSUT()
        await sut.start()

        sut.swipeToWelcomePage(2)

        XCTAssertEqual(sut.uiState.step, .welcome(2))
        XCTAssertEqual(lastScreen()?.parameters, [
            "screen_name": .string("onboarding_welcome"), "page": .int(2), "source": .string("swipe")
        ])
        XCTAssertEqual(screenViews.count, 2)
        XCTAssertTrue(taps(.onboardingNext).isEmpty, "A swipe is not a Next tap")
        XCTAssertTrue(taps(.onboardingBack).isEmpty)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.next)
        XCTAssertTrue(sut.uiState.canGoBack)

        sut.swipeToWelcomePage(3)
        XCTAssertEqual(sut.uiState.step, .welcome(3))
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.getStarted)

        // Next still works after swiping: it leaves the welcome pages.
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .profile)
        XCTAssertEqual(taps(.onboardingNext).map { $0.parameters["page"] }, [.int(3)])
        XCTAssertNil(lastScreen()?.parameters["source"], "Button moves have no source")
    }

    func testSwipingBackReturnsToThePreviousWelcomePage() async {
        let sut = makeSUT()
        await sut.start()
        await sut.primary()
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .welcome(3))

        sut.swipeToWelcomePage(2)
        XCTAssertEqual(sut.uiState.step, .welcome(2))
        sut.swipeToWelcomePage(1)

        XCTAssertEqual(sut.uiState.step, .welcome(1))
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertEqual(screenViews.map { $0.parameters["page"] }, [.int(1), .int(2), .int(3), .int(2), .int(1)])
        XCTAssertEqual(screenViews.suffix(2).map { $0.parameters["source"] }, [.string("swipe"), .string("swipe")])
        XCTAssertTrue(taps(.onboardingBack).isEmpty, "A swipe is not a Back tap")
    }

    func testSwipeIsIgnoredOffTheWelcomePagesOrOnTheSamePage() async {
        let sut = makeSUT()
        await sut.start()

        sut.swipeToWelcomePage(1)
        sut.swipeToWelcomePage(0)
        sut.swipeToWelcomePage(OnboardingStep.welcomePageCount + 1)
        XCTAssertEqual(sut.uiState.step, .welcome(1))
        XCTAssertEqual(screenViews.count, 1, "No screen_view for the page already shown or an invalid page")

        await sut.skip()
        XCTAssertEqual(sut.uiState.step, .profile)
        let events = analytics.trackedEvents.count

        sut.swipeToWelcomePage(3)

        XCTAssertEqual(sut.uiState.step, .profile, "Only the welcome pages are paged by a swipe")
        XCTAssertEqual(analytics.trackedEvents.count, events)
    }

    func testSkipOnTheWelcomeGoesToTheProfile() async {
        let sut = makeSUT()
        await sut.start()
        await sut.primary()

        await sut.skip()

        XCTAssertEqual(sut.uiState.step, .profile)
        XCTAssertEqual(taps(.onboardingSkip).first?.parameters, [
            "button_name": .string("onboarding_skip"), "screen_name": .string("onboarding_welcome"), "scope": .string("intro")
        ])
    }

    func testBackGoesToThePreviousStep() async {
        let sut = makeSUT()
        await advanceToConnect(sut)
        XCTAssertEqual(sut.uiState.step, .connect(.code))

        sut.back()
        XCTAssertEqual(sut.uiState.step, .profile)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .welcome(3))
        XCTAssertEqual(taps(.onboardingBack).count, 2)
        XCTAssertEqual(taps(.onboardingBack).first?.parameters["screen_name"], .string("onboarding_connect"))
    }

    // MARK: Profile

    func testEachProfileAppliesItsPreset() async {
        let expected: [OnboardingProfile: [HomeWidgetKind]] = [
            .developer: [.runningPipelines, .inReview, .awaitingRelease, .firebaseStability],
            .marketing: [.firebaseActiveUsers, .firebaseRealtime, .recentReviews],
            .manager: [.inReview, .awaitingRelease, .firebaseActiveUsers, .firebaseStability],
            .support: [.recentReviews, .firebaseStability, .inReview],
            .admin: [.inReview, .awaitingRelease, .runningPipelines, .firebaseActiveUsers],
            .other: [.inReview, .recentReviews, .firebaseActiveUsers]
        ]
        for profile in OnboardingProfile.allCases {
            preset = RecordingHomePreset()
            analytics = MockAnalyticsTracker()
            let sut = makeSUT()

            await advanceToConnect(sut, profile: profile)

            XCTAssertEqual(preset.applied, [expected[profile] ?? []], profile.rawValue)
            XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["kind"], .string(profile.rawValue))
            XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["count"], .int(expected[profile]?.count ?? 0))
            XCTAssertEqual(taps(.onboardingProfile).first?.parameters["kind"], .string(profile.rawValue))
            XCTAssertEqual(preferences.string(forKey: OnboardingProfile.storageKey), profile.rawValue, "The profile is kept")
            XCTAssertEqual(analytics.userPropertyUpdates.last, [.userProfile: profile.rawValue])
        }
    }

    func testContinueNeedsAProfile() async {
        let sut = makeSUT()
        await sut.start()
        await sut.skip()

        XCTAssertFalse(sut.uiState.isPrimaryEnabled)
        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .profile)
        XCTAssertTrue(preset.applied.isEmpty)
    }

    func testSkippingTheProfileAppliesOtherAsNone() async {
        let sut = makeSUT()
        await sut.start()
        await sut.skip()

        await sut.skip()

        XCTAssertEqual(sut.uiState.step, .connect(.code))
        XCTAssertEqual(preset.applied, [OnboardingProfile.other.homeWidgets])
        XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["kind"], .string("none"))
        XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["count"], .int(3))
        XCTAssertNil(preferences.string(forKey: OnboardingProfile.storageKey), "No profile chosen")
        XCTAssertEqual(taps(.onboardingSkip).last?.parameters["scope"], .string("step"))
    }

    // MARK: Connect loops

    func testConnectLoopsFollowTheFlags() {
        let all = makeSUT()
        XCTAssertEqual(all.uiState.connectSteps, [.code, .stores, .growth])
        XCTAssertEqual(all.uiState.providers(for: .stores), [.apple, .googlePlay])
        XCTAssertEqual(all.uiState.progressSteps.count, 5)

        let release = makeSUT(flags: [.googlePlayAccounts: false])
        XCTAssertEqual(release.uiState.connectSteps, [.code, .stores, .growth], "Code hosts can always be added")
        XCTAssertEqual(release.uiState.providers(for: .code), [.github, .gitlab, .azureDevOps])
        XCTAssertEqual(release.uiState.providers(for: .stores), [.apple], "Google Play only with its flag")
    }

    func testSkipFromEachConnectLoopGoesToTheNextStep() async {
        let sut = makeSUT()
        await advanceToConnect(sut)

        await sut.skip()
        XCTAssertEqual(sut.uiState.step, .connect(.stores))
        await sut.skip()
        XCTAssertEqual(sut.uiState.step, .connect(.growth))
        await sut.skip()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)
        XCTAssertEqual(screenViews.filter { $0.parameters["screen_name"] == .string("onboarding_connect") }.map { $0.parameters["category"] },
                       [.string("code"), .string("stores"), .string("growth")])
    }

    func testNotNowBeforeAnAccountThenContinue() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.notNow)

        try await connectAccount(sut, AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken))

        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.continueTitle)
        await sut.primary()
        XCTAssertEqual(taps(.onboardingContinue).last?.parameters["category"], .string("code"))
        XCTAssertEqual(taps(.onboardingContinue).last?.parameters["count"], .int(1))
        XCTAssertEqual(sut.uiState.step, .connect(.stores))
    }

    func testAConnectedAccountReturnsToTheSameStepThenSyncs() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)
        await sut.skip()

        let entry = sut.connect(.apple)
        XCTAssertEqual(entry, .kind(.provider(.apple)), "The wizard opens on App Store Connect")
        XCTAssertEqual(taps(.onboardingConnectProvider).last?.parameters["kind"], .string("app_store_connect"))
        XCTAssertEqual(taps(.onboardingConnectProvider).last?.parameters["category"], .string("stores"))
        XCTAssertEqual(lastScreen()?.parameters, ["screen_name": .string("account_wizard"), "kind": .string("app_store_connect"),
                                                  "source": .string("onboarding")])

        try await storage.save(AccountModel(id: "a1", name: "Acme", providerType: .apple), id: "a1")
        await sut.wizardDidClose()

        XCTAssertEqual(sut.uiState.step, .connect(.stores), "Back on the same step: Add another account?")
        let connected = try XCTUnwrap(actions(.onboardingAccountConnected).first)
        XCTAssertEqual(connected.parameters["kind"], .string("app_store_connect"))
        XCTAssertEqual(connected.parameters["category"], .string("stores"))
        XCTAssertEqual(connected.parameters["result"], .string("success"))
        XCTAssertEqual(connected.parameters["count"], .int(1))
        XCTAssertEqual(lastScreen()?.parameters["returning"], .bool(true))
        XCTAssertEqual(lastScreen()?.parameters["category"], .string("stores"))

        for task in sut.syncTasks { await task.value }

        XCTAssertEqual(sut.uiState.accountRows(for: .stores).map(\.isSyncing), [false], "Syncing → Synced")
        let synced = try XCTUnwrap(actions(.onboardingAccountSynced).first)
        XCTAssertEqual(synced.parameters["kind"], .string("app_store_connect"))
        XCTAssertEqual(synced.parameters["result"], .string("success"))
        XCTAssertEqual(synced.parameters["duration_bucket"], .string("under_5s"))

        // A second account of the same provider: the 2nd one.
        try await connectAccount(sut, AccountModel(id: "a2", name: "Beta", providerType: .apple))
        XCTAssertEqual(actions(.onboardingAccountConnected).last?.parameters["count"], .int(2))
        XCTAssertEqual(sut.uiState.accountRows(for: .stores).count, 2)
    }

    func testTheRowSyncsUntilTheFirstSyncEnds() async throws {
        let gate = AsyncGate()
        accountSync.gate = gate
        accountSync.succeeds = false
        let sut = makeSUT()
        await advanceToConnect(sut)
        _ = sut.connect(.github)
        try await storage.save(AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken), id: "gh1")

        await sut.wizardDidClose()

        await gate.waitForArrivals()
        XCTAssertEqual(sut.uiState.accountRows(for: .code).map(\.isSyncing), [true])
        XCTAssertTrue(actions(.onboardingAccountSynced).isEmpty)

        await gate.open()
        for task in sut.syncTasks { await task.value }
        XCTAssertEqual(sut.uiState.accountRows(for: .code).map(\.isSyncing), [false])
        XCTAssertEqual(actions(.onboardingAccountSynced).first?.parameters["result"], .string("failure"))
    }

    func testClosingTheWizardWithoutAnAccountIsACancel() async {
        let sut = makeSUT()
        await advanceToConnect(sut)
        _ = sut.connect(.gitlab)

        await sut.wizardDidClose()

        XCTAssertEqual(taps(.onboardingWizardCancel).first?.parameters["kind"], .string("gitlab"))
        XCTAssertTrue(actions(.onboardingAccountConnected).isEmpty)
        XCTAssertEqual(sut.uiState.step, .connect(.code))
        XCTAssertEqual(accountSync.syncCount, 0)
    }

    // MARK: Projects intro

    func testNoAccountsBranch() async {
        let sut = makeSUT()
        await advanceToConnect(sut)
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.goToHome)
        XCTAssertEqual(sut.uiState.secondaryTitle, OnboardingFlowCopy.connectAnAccount)

        await sut.secondary()
        XCTAssertEqual(sut.uiState.step, .connect(.code), "Connect an account: back to the first connect loop")
        XCTAssertEqual(taps(.onboardingConnectFirst).count, 1)

        await sut.skip(); await sut.skip(); await sut.skip()
        await sut.primary()

        XCTAssertEqual(sut.uiState.completion, .noAccounts)
        XCTAssertEqual(actions(.onboardingCompleted).first?.parameters, [
            "action_name": .string("onboarding_completed"), "result": .string("no_accounts"),
            "profile": .string("developer"), "count": .int(0), "project_count": .int(0), "app_lock": .bool(false),
            "push": .string("skipped")
        ])
        XCTAssertEqual(lastScreen()?.parameters, ["screen_name": .string("home"), "source": .string("onboarding")])
    }

    func testSkipOnProjectsIsSkippedProjects() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)
        try await connectAccount(sut, AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken))
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.createAProject)

        await sut.skip()

        XCTAssertEqual(sut.uiState.completion, .skippedProjects)
        XCTAssertEqual(actions(.onboardingCompleted).first?.parameters["count"], .int(1))
        XCTAssertEqual(actions(.onboardingCompleted).count, 1)
    }

    func testMaybeLaterFinishes() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)
        try await connectAccount(sut, AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken))
        await sut.skip(); await sut.skip(); await sut.skip()

        await sut.secondary()

        XCTAssertEqual(sut.uiState.completion, .finished)
        XCTAssertEqual(taps(.onboardingProjectsLater).count, 1)
    }

    func testWithoutTheProjectsFlagTheLastLoopFinishes() async throws {
        let sut = makeSUT(flags: [.projects: false])
        XCTAssertEqual(sut.uiState.progressSteps.count, 4)
        await advanceToConnect(sut)
        try await connectAccount(sut, AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken))

        await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .connect(.growth))
        await sut.primary()

        XCTAssertEqual(sut.uiState.completion, .finished)
        XCTAssertTrue(screenViews.allSatisfy { $0.parameters["screen_name"] != .string("onboarding_projects") })
    }

    // MARK: Project creation

    /// An App Store Connect, a Google Play and a Firebase account holding one
    /// product (Checkout) plus its staging Firebase project.
    private func checkoutInventory() async throws -> StackProjectInventory {
        let asc = AccountModel(id: "asc", name: "Acme Apple", providerType: .apple)
        let play = AccountModel(id: "play", name: "Acme Play", providerType: .googlePlay)
        let fb = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)
        for account in [asc, play, fb] { try await storage.save(account, id: account.id) }
        var inventory = StackProjectInventory()
        inventory.accounts = [asc, play, fb]
        inventory.hasReadAccounts = true
        inventory.appStoreApps = ["asc": [AppModel(id: "1", name: "Checkout", bundleId: "com.example.checkout", accountId: "asc")]]
        inventory.googlePlayApps = ["play": [GooglePlayAppItem(id: "com.example.checkout", packageName: "com.example.checkout",
                                                               title: "Checkout", isManuallyAdded: false)]]
        inventory.setFirebaseProjects([FirebaseProjectModel(id: "checkout-prod", displayName: "checkout-prod", projectId: "checkout-prod"),
                                       FirebaseProjectModel(id: "checkout-hml", displayName: "checkout-hml", projectId: "checkout-hml")],
                                      accountId: "fb")
        firebaseApps.identifiers = [
            .firebaseProject(accountId: "fb", projectId: "checkout-prod"): ["com.example.checkout"],
            .firebaseProject(accountId: "fb", projectId: "checkout-hml"): ["com.example.checkout.hml"]
        ]
        return inventory
    }

    private func advanceToProjects(_ sut: OnboardingFlowViewModel) async {
        await advanceToConnect(sut)
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)
    }

    func testTheSuggestionsTitleShowsOnlyWithSuggestions() async throws {
        XCTAssertFalse(OnboardingFlowUiState().showsSuggestionsTitle, "no suggestion, no title")

        let sut = makeSUT(inventory: try await checkoutInventory())
        await advanceToProjects(sut)
        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .projectSuggestions)
        XCTAssertFalse(sut.uiState.suggestions.isEmpty)
        XCTAssertTrue(sut.uiState.showsSuggestionsTitle)
        XCTAssertEqual(OnboardingFlowCopy.suggestionsSectionTitle, "Suggestions:")
    }

    func testCreatingAProjectFromASuggestion() async throws {
        let sut = makeSUT(inventory: try await checkoutInventory())
        await advanceToProjects(sut)

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .projectSuggestions)
        XCTAssertEqual(taps(.onboardingCreateProject).first?.parameters["count"], .int(0))
        let suggestion = try XCTUnwrap(sut.uiState.suggestions.first)
        XCTAssertEqual(suggestion.name, "Checkout")
        XCTAssertEqual(suggestion.members.count, 4)

        sut.pickSuggestion(suggestion)
        XCTAssertEqual(taps(.onboardingProjectSuggestion).first?.parameters["count"], .int(4))
        XCTAssertEqual(sut.uiState.step, .projectName)
        XCTAssertEqual(sut.uiState.draft.name, "Checkout")
        XCTAssertEqual(sut.uiState.draft.items.count, 3, "The staging variant starts unchecked")
        XCTAssertEqual(sut.uiState.reason(for: .firebaseProject(accountId: "fb", projectId: "checkout-hml")), .variant)

        sut.selectColor(.purple)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectItems)
        XCTAssertEqual(taps(.onboardingContinue).last?.parameters["from_suggestion"], .bool(true))
        XCTAssertEqual(sut.uiState.itemSections.map(\.id), ["apple", "googlePlay", "firebase"])

        let hml = StackProjectItem.firebaseProject(accountId: "fb", projectId: "checkout-hml")
        sut.toggleItem(hml)
        XCTAssertEqual(taps(.onboardingProjectItem).last?.parameters["kind"], .string("firebase"))
        XCTAssertEqual(taps(.onboardingProjectItem).last?.parameters["selected"], .bool(true))
        XCTAssertEqual(taps(.onboardingProjectItem).last?.parameters["suggested"], .bool(true))
        sut.toggleItem(.googlePlayApp(accountId: "play", packageName: "com.example.checkout"))
        XCTAssertEqual(sut.uiState.draft.items.count, 3)

        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectReview)
        XCTAssertEqual(sut.uiState.reviewSections.map(\.id), ["apple", "firebase"])

        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .projectCreated)
        let stored = try await projectStore.projects()
        XCTAssertEqual(stored.map(\.name), ["Checkout"])
        XCTAssertEqual(stored.first?.color, .purple)
        XCTAssertEqual(stored.first?.items.count, 3)
        let created = try XCTUnwrap(actions(.onboardingProjectCreated).first)
        XCTAssertEqual(created.parameters["count"], .int(3))
        XCTAssertEqual(created.parameters["section_count"], .int(2))
        XCTAssertEqual(created.parameters["from_suggestion"], .bool(true))
        XCTAssertEqual(created.parameters["suggested_kept"], .int(3))
        XCTAssertFalse(sut.uiState.canSkip, "No Skip on the last screen")

        // Create another: the used items are gone from the suggestions.
        await sut.secondary()
        XCTAssertEqual(taps(.onboardingProjectAnother).first?.parameters["project_count"], .int(1))
        XCTAssertEqual(sut.uiState.step, .projectName, "Nothing left to suggest: straight to the name")
        XCTAssertTrue(sut.uiState.suggestions.isEmpty)
        XCTAssertEqual(sut.uiState.draft.color, .green, "The next palette color")

        sut.back()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)
        await sut.skip()
        XCTAssertEqual(sut.uiState.completion, .finished, "Skipping after a project still finishes")
        XCTAssertEqual(actions(.onboardingCompleted).first?.parameters["project_count"], .int(1))
    }

    func testBuildingAProjectFromScratch() async throws {
        let sut = makeSUT(inventory: try await checkoutInventory())
        await advanceToProjects(sut)
        await sut.primary()

        await sut.primary()

        XCTAssertEqual(taps(.onboardingProjectScratch).count, 1)
        XCTAssertEqual(sut.uiState.step, .projectName)
        XCTAssertTrue(sut.uiState.draft.items.isEmpty)
        XCTAssertNil(sut.uiState.draft.suggestion)
        XCTAssertFalse(sut.uiState.isPrimaryEnabled, "Needs a name")

        sut.uiState.draft.name = "  Payments  "
        await sut.primary()
        XCTAssertEqual(taps(.onboardingContinue).last?.parameters["from_suggestion"], .bool(false))
        XCTAssertFalse(sut.uiState.isPrimaryEnabled, "Needs at least one item")
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.pickAtLeastOneItem)
        XCTAssertNil(sut.uiState.reason(for: .appStoreApp(accountId: "asc", appId: "1")), "No reasons without a suggestion")
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectItems)

        sut.toggleItem(.appStoreApp(accountId: "asc", appId: "1"))
        await sut.primary()
        await sut.primary()

        let stored = try await projectStore.projects()
        XCTAssertEqual(stored.first?.name, "Payments")
        XCTAssertEqual(actions(.onboardingProjectCreated).first?.parameters["from_suggestion"], .bool(false))
        XCTAssertEqual(actions(.onboardingProjectCreated).first?.parameters["suggested_kept"], .int(0))

        await sut.primary()
        XCTAssertEqual(sut.uiState.completion, .finished)
        XCTAssertEqual(taps(.onboardingGoHome).last?.parameters["project_count"], .int(1))
    }

    // MARK: Review: name, description, rows

    /// The Checkout suggestion as picked, straight to Review.
    private func advanceToReview(_ sut: OnboardingFlowViewModel) async throws {
        await advanceToProjects(sut)
        await sut.primary()
        sut.pickSuggestion(try XCTUnwrap(sut.uiState.suggestions.first))
        await sut.primary()
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectReview)
    }

    func testReviewListsOneRowPerItemByStore() async throws {
        let sut = makeSUT(inventory: try await checkoutInventory())
        try await advanceToReview(sut)

        let sections = sut.uiState.reviewSections
        XCTAssertEqual(sections.map(\.id), ["apple", "googlePlay", "firebase"])
        XCTAssertEqual(sections.map { $0.rows.map(\.title) }, [["Checkout"], ["Checkout"], ["checkout-prod"]])
        XCTAssertEqual(sections.map { $0.rows.map(\.subtitle) }, [
            ["Acme Apple · com.example.checkout"], ["Acme Play · com.example.checkout"], ["Acme Firebase"]
        ], "Account · identifier under each name (an identifier equal to the name isn't repeated, as on Link Items)")
        XCTAssertEqual(sections.map { $0.rows.map(\.provider) }, [[.apple], [.googlePlay], [.firebase]])
    }

    func testEditingTheNameOnReviewIsValidatedAndKeptGoingBack() async throws {
        let sut = makeSUT(inventory: try await checkoutInventory())
        try await advanceToReview(sut)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)

        sut.uiState.draft.name = "   "
        XCTAssertFalse(sut.uiState.isPrimaryEnabled, "Same rule as the Name step: not empty once trimmed")
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectReview)
        XCTAssertTrue(actions(.onboardingProjectCreated).isEmpty)

        sut.uiState.draft.name = "Checkout Pro"
        sut.back()
        sut.back()
        XCTAssertEqual(sut.uiState.step, .projectName)
        XCTAssertEqual(sut.uiState.draft.name, "Checkout Pro", "The Name step shows the name edited on Review")

        await sut.primary()
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectReview)
        await sut.primary()

        let stored = try await projectStore.projects()
        XCTAssertEqual(stored.map(\.name), ["Checkout Pro"])
        let created = try XCTUnwrap(actions(.onboardingProjectCreated).first)
        XCTAssertEqual(created.parameters["name_edited_in_review"], .bool(true), "Kept after leaving Review and coming back")
        XCTAssertEqual(created.parameters["has_description"], .bool(false))
    }

    func testTheDescriptionIsTrimmedAndSaved() async throws {
        let sut = makeSUT(inventory: try await checkoutInventory())
        try await advanceToReview(sut)

        sut.uiState.draft.description = "  Payments for the web store.\n "
        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .projectCreated)
        let stored = try await projectStore.projects()
        XCTAssertEqual(stored.first?.description, "Payments for the web store.")
        XCTAssertEqual(stored.first?.name, "Checkout")
        let created = try XCTUnwrap(actions(.onboardingProjectCreated).first)
        XCTAssertEqual(created.parameters["has_description"], .bool(true))
        XCTAssertEqual(created.parameters["name_edited_in_review"], .bool(false))
        XCTAssertFalse(created.parameters.values.contains(.string("Payments for the web store.")), "No text in analytics")
        XCTAssertFalse(created.parameters.values.contains(.string("Checkout")), "No text in analytics")
    }

    func testABlankDescriptionIsSavedAsNil() async throws {
        let sut = makeSUT(inventory: try await checkoutInventory())
        try await advanceToReview(sut)

        sut.uiState.draft.description = " \n  "
        await sut.primary()

        let stored = try await projectStore.projects()
        XCTAssertEqual(stored.count, 1)
        XCTAssertNil(stored.first?.description)
        XCTAssertEqual(actions(.onboardingProjectCreated).first?.parameters["has_description"], .bool(false))
    }

    // MARK: App lock step

    /// A device with a passcode and `biometry`, the lock still off.
    private func offerAppLock(_ biometry: AppLockBiometry = .faceID) {
        lockAuthenticator.canAuthenticate = true
        lockAuthenticator.biometry = biometry
    }

    private func assertOnAppLock(_ sut: OnboardingFlowViewModel, pending: OnboardingCompletion,
                                 file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(sut.uiState.step, .appLock, file: file, line: line)
        XCTAssertNil(sut.uiState.completion, "The app lock step comes before the Home", file: file, line: line)
        XCTAssertEqual(sut.uiState.pendingCompletion, pending, file: file, line: line)
        XCTAssertEqual(sut.uiState.progressSteps.last, .appLock, "Last in the progress", file: file, line: line)
        XCTAssertEqual(sut.uiState.progressPosition, sut.uiState.progressSteps.count, file: file, line: line)
        XCTAssertFalse(sut.uiState.canGoBack, file: file, line: line)
        XCTAssertTrue(sut.uiState.canSkip, file: file, line: line)
    }

    /// Guards against the live app lock (`AppLockSwitch.live()`) leaking
    /// into the tests: the step list must follow the injected lock only,
    /// whatever passcode the machine running them has.
    func testTheStepsFollowTheInjectedAppLockOnly() async {
        let unavailable = makeSUT()
        offerAppLock()
        let available = makeSUT()

        XCTAssertFalse(unavailable.uiState.offersAppLock, "The injected lock says no passcode")
        XCTAssertTrue(available.uiState.offersAppLock, "The injected lock says a passcode is set")
        XCTAssertFalse(unavailable.uiState.progressSteps.contains(.appLock))
        XCTAssertEqual(available.uiState.progressSteps.last, .appLock)
        XCTAssertEqual(available.uiState.progressSteps.filter { $0 != .appLock }, unavailable.uiState.progressSteps,
                       "Same steps with the lock available or not, except the app lock step")

        lockPreferences.isEnabled = true
        XCTAssertFalse(makeSUT().uiState.offersAppLock, "The injected preferences say the lock is on")
    }

    func testTheAppLockStepIsLastWithoutAccounts() async {
        offerAppLock()
        let sut = makeSUT()
        await advanceToProjects(sut)

        await sut.primary() // Go to Home (no account)

        assertOnAppLock(sut, pending: .noAccounts)
        XCTAssertEqual(lastScreen()?.parameters, ["screen_name": .string("onboarding_app_lock"), "kind": .string("face_id")])
        XCTAssertTrue(actions(.onboardingCompleted).isEmpty)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.turnOnAppLock(.faceID))
        XCTAssertEqual(sut.uiState.secondaryTitle, OnboardingFlowCopy.notNow)

        await sut.secondary() // Not now

        XCTAssertEqual(sut.uiState.completion, .noAccounts)
        XCTAssertEqual(taps(.onboardingAppLockLater).first?.parameters["kind"], .string("face_id"))
        XCTAssertEqual(actions(.onboardingCompleted).first?.parameters["app_lock"], .bool(false))
        XCTAssertEqual(actions(.onboardingCompleted).first?.parameters["result"], .string("no_accounts"))
        XCTAssertFalse(lockPreferences.isEnabled)
    }

    func testTheAppLockStepIsLastWithoutTheProjectsFlag() async {
        offerAppLock()
        let sut = makeSUT(flags: [.projects: false])
        await advanceToConnect(sut) // the welcome pages were skipped

        await sut.skip(); await sut.skip(); await sut.skip()

        assertOnAppLock(sut, pending: .noAccounts)
        XCTAssertFalse(sut.uiState.progressSteps.contains(.projectsIntro))
        await sut.skip()
        XCTAssertEqual(taps(.onboardingSkip).last?.parameters["scope"], .string("step"))
        XCTAssertEqual(sut.uiState.completion, .noAccounts)
    }

    func testTheAppLockStepIsLastAfterProjects() async throws {
        // Maybe later.
        offerAppLock()
        var sut = makeSUT(inventory: try await checkoutInventory())
        await advanceToProjects(sut)
        await sut.secondary()
        assertOnAppLock(sut, pending: .finished)

        // Skip inside project creation.
        sut = makeSUT(inventory: try await checkoutInventory())
        await advanceToProjects(sut)
        await sut.primary()
        await sut.skip()
        assertOnAppLock(sut, pending: .skippedProjects)
        await sut.skip()
        XCTAssertEqual(sut.uiState.completion, .skippedProjects)

        // A project created, then Go to Home.
        sut = makeSUT(inventory: try await checkoutInventory())
        await advanceToProjects(sut)
        await sut.primary()
        sut.pickSuggestion(try XCTUnwrap(sut.uiState.suggestions.first))
        await sut.primary(); await sut.primary(); await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectCreated)
        await sut.primary()
        assertOnAppLock(sut, pending: .finished)
    }

    func testTheAppLockStepIsLeftOutWhenOnOrUnavailable() async {
        // No passcode on the device.
        var sut = makeSUT()
        await advanceToProjects(sut)
        XCTAssertFalse(sut.uiState.progressSteps.contains(.appLock))
        await sut.primary()
        XCTAssertEqual(sut.uiState.completion, .noAccounts)
        XCTAssertFalse(screenViews.contains { $0.parameters["screen_name"] == .string("onboarding_app_lock") })

        // Already on.
        offerAppLock()
        lockPreferences.isEnabled = true
        sut = makeSUT()
        await advanceToProjects(sut)
        XCTAssertFalse(sut.uiState.offersAppLock)
        await sut.primary()
        XCTAssertEqual(sut.uiState.completion, .noAccounts)
        XCTAssertEqual(actions(.onboardingCompleted).last?.parameters["app_lock"], .bool(true))
    }

    func testTurningOnTheAppLockShowsTheConfirmationThenTheHome() async {
        offerAppLock(.touchID)
        let sut = makeSUT()
        await advanceToProjects(sut)
        await sut.primary()
        XCTAssertEqual(lastScreen()?.parameters["kind"], .string("touch_id"))

        await sut.primary() // Turn On Touch ID

        XCTAssertTrue(lockPreferences.isEnabled, "The same path as Settings › Security")
        XCTAssertEqual(appLock.settingChangeCount, 1)
        XCTAssertEqual(lockAuthenticator.reasons.count, 1)
        XCTAssertTrue(sut.uiState.didEnableAppLock)
        XCTAssertEqual(sut.uiState.completion, .noAccounts)
        XCTAssertEqual(taps(.onboardingAppLockEnable).first?.parameters["kind"], .string("touch_id"))
        let enabled = try? XCTUnwrap(actions(.onboardingAppLockEnabled).first)
        XCTAssertEqual(enabled?.parameters["result"], .string("success"))
        XCTAssertEqual(enabled?.parameters["kind"], .string("touch_id"))
        XCTAssertEqual(enabled?.parameters["screen_name"], .string("onboarding_app_lock"))
        XCTAssertEqual(actions(.onboardingCompleted).first?.parameters["app_lock"], .bool(true))
    }

    func testACancelledOrFailedPromptStaysOnTheStep() async {
        offerAppLock()
        lockAuthenticator.succeeds = false
        let sut = makeSUT()
        await advanceToProjects(sut)
        await sut.primary()

        await sut.primary() // cancelled
        XCTAssertEqual(sut.uiState.step, .appLock)
        XCTAssertNil(sut.uiState.completion)
        XCTAssertEqual(sut.uiState.appLockMessage, OnboardingFlowCopy.appLockCancelled)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled, "Try again")
        XCTAssertFalse(lockPreferences.isEnabled)

        lockAuthenticator.declinedOutcome = .failed
        await sut.primary() // failed
        XCTAssertEqual(sut.uiState.appLockMessage, OnboardingFlowCopy.appLockFailed)
        XCTAssertEqual(actions(.onboardingAppLockEnabled).map { $0.parameters["result"] }, [.string("cancelled"), .string("failure")])

        lockAuthenticator.succeeds = true
        await sut.primary() // try again
        XCTAssertNil(sut.uiState.appLockMessage)
        XCTAssertEqual(sut.uiState.completion, .noAccounts)
        XCTAssertEqual(actions(.onboardingAppLockEnabled).last?.parameters["result"], .string("success"))
        XCTAssertEqual(taps(.onboardingAppLockEnable).count, 3)
    }

    func testTheAppLockWordingFollowsTheBiometry() {
        for biometry in [AppLockBiometry.faceID, .touchID, .opticID, .passcode] {
            XCTAssertFalse(OnboardingFlowCopy.appLockTitle(biometry).isEmpty)
            XCTAssertFalse(OnboardingFlowCopy.appLockMessage(biometry).isEmpty)
        }
        XCTAssertEqual(OnboardingFlowCopy.turnOnAppLock(.faceID), "Turn On Face ID")
        XCTAssertEqual(OnboardingFlowCopy.appLockTitle(.opticID), "Protect StackConnect with Optic ID")
        XCTAssertEqual([AppLockBiometry.faceID, .touchID, .opticID, .passcode].map(\.analyticsValue),
                       ["face_id", "touch_id", "optic_id", "passcode"])
    }

    // MARK: Name limit

    func testTheProjectNameStopsAtTheLimitWhenTypedOrPasted() async {
        let sut = makeSUT()
        let forty = String(repeating: "a", count: StackProject.maxNameLength)
        XCTAssertEqual(StackProject.maxNameLength, 40)

        // Typing: each keystroke is the whole field's new value.
        sut.setProjectName(String(forty.dropLast()))
        sut.setProjectName(forty)
        sut.setProjectName(forty + "b")
        XCTAssertEqual(sut.uiState.draft.name, forty, "Typing stops at 40")

        // A paste is cut, counting user-perceived characters after trimming.
        sut.setProjectName("   " + String(repeating: "👩‍👩‍👧", count: 45) + "  ")
        XCTAssertEqual(sut.uiState.draft.name, String(repeating: "👩‍👩‍👧", count: 40))
        XCTAssertEqual(StackProject.nameLength(sut.uiState.draft.name), 40)

        // A short name keeps its spaces while typing.
        sut.setProjectName("Checkout ")
        XCTAssertEqual(sut.uiState.draft.name, "Checkout ")
    }

    func testALongSuggestedNameIsCutWhenItPrefillsTheDraft() async {
        let sut = makeSUT()
        await sut.start()
        let long = "Super Long Product Name For The Brazilian Market Edition"
        XCTAssertGreaterThan(long.count, 40)

        sut.pickSuggestion(ProjectSuggestion(id: "long", name: long, members: []))

        XCTAssertEqual(sut.uiState.draft.name, String(long.prefix(40)).trimmingCharacters(in: .whitespaces))
        XCTAssertLessThanOrEqual(sut.uiState.draft.name.count, 40)
    }

    func testSkipInsideProjectCreationIsScopedToTheProject() async throws {
        let sut = makeSUT(inventory: try await checkoutInventory())
        await advanceToProjects(sut)
        await sut.primary()

        await sut.skip()

        XCTAssertEqual(taps(.onboardingSkip).last?.parameters["scope"], .string("project"))
        XCTAssertEqual(sut.uiState.completion, .skippedProjects)
    }

    // MARK: Home preset

    func testThePresetWritesTheHomeLayoutAndTellsTheHome() {
        let preferences = MockKeyStorable()
        let center = NotificationCenter()
        var posts = 0
        let token = center.addObserver(forName: .homeWidgetsDidChange, object: nil, queue: nil) { _ in posts += 1 }
        defer { center.removeObserver(token) }

        OnboardingHomePreset(preferences: preferences, notificationCenter: center).apply(OnboardingProfile.marketing.homeWidgets)

        let saved: [HomeWidgetConfiguration]? = preferences.object(forKey: HomeViewModel.widgetsStorageKey)
        XCTAssertEqual(saved?.map(\.kind), [.firebaseActiveUsers, .firebaseRealtime, .recentReviews])
        XCTAssertTrue(saved?.allSatisfy { $0.firebaseProject == nil } ?? false, "Pinned later, once a project syncs")
        XCTAssertEqual(posts, 1)
    }

    // MARK: - Sync lock (regressions)

    /// Connects Octo with its first sync held by `gate`.
    private func connectHeld(_ sut: OnboardingFlowViewModel, gate: AsyncGate) async throws {
        accountSync.gate = gate
        await advanceToConnect(sut)
        _ = sut.connect(.github)
        try await storage.save(octo, id: octo.id)
        await sut.wizardDidClose()
    }

    func testContinueAndSkipWaitWhileAnAccountSyncs() async throws {
        let gate = AsyncGate()
        let sut = makeSUT()
        try await connectHeld(sut, gate: gate)
        let step = sut.uiState.step

        XCTAssertTrue(sut.uiState.isWaitingForSync)
        XCTAssertFalse(sut.uiState.isPrimaryEnabled)
        XCTAssertFalse(sut.uiState.canSkip)
        XCTAssertTrue(sut.uiState.showsSkip, "Skip stays visible, disabled")
        XCTAssertTrue(sut.uiState.showsSyncHint)
        XCTAssertTrue(sut.uiState.canGoBack, "Back is never locked")

        let skipTaps = taps(.onboardingSkip).count
        await sut.skip()
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, step, "Nothing moves on while syncing")
        XCTAssertEqual(taps(.onboardingSkip).count, skipTaps, "the locked Skip reports nothing")

        await gate.open()
        for task in sut.syncTasks { await task.value }
    }

    func testContinueAndSkipWorkOnceTheSyncFinished() async throws {
        let gate = AsyncGate()
        let sut = makeSUT()
        try await connectHeld(sut, gate: gate)

        await gate.open()
        for task in sut.syncTasks { await task.value }

        XCTAssertFalse(sut.uiState.isWaitingForSync)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)
        XCTAssertTrue(sut.uiState.canSkip)
        XCTAssertFalse(sut.uiState.showsSyncHint)
    }

    func testContinueAndSkipWorkOnceTheSyncFailed() async throws {
        accountSync.succeeds = false
        let gate = AsyncGate()
        let sut = makeSUT()
        try await connectHeld(sut, gate: gate)
        XCTAssertFalse(sut.uiState.canSkip)

        await gate.open()
        for task in sut.syncTasks { await task.value }

        XCTAssertEqual(sut.uiState.failedSyncAccountIds, [octo.id])
        XCTAssertTrue(sut.uiState.isPrimaryEnabled, "a failed sync doesn't lock the user in")
        XCTAssertTrue(sut.uiState.canSkip)
    }

    func testTheSyncLockLiftsAfterItsTimeout() async throws {
        let gate = AsyncGate()
        let sut = makeSUT(syncLockTimeout: .milliseconds(10))
        try await connectHeld(sut, gate: gate)
        XCTAssertFalse(sut.uiState.canSkip)

        await waitUntil { sut.uiState.isSyncLockReleased }

        XCTAssertTrue(sut.uiState.isSyncingAccounts, "still syncing")
        XCTAssertTrue(sut.uiState.canSkip, "a sync that never ends can't keep the user here")
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)

        await gate.open()
        for task in sut.syncTasks { await task.value }
    }

    func testRetryingAFailedSyncLocksAgain() async throws {
        accountSync.succeeds = false
        let sut = makeSUT()
        try await connectHeld(sut, gate: AsyncGate())
        await accountSync.gate?.open()
        for task in sut.syncTasks { await task.value }
        XCTAssertTrue(sut.uiState.canSkip)

        let gate = AsyncGate()
        accountSync.gate = gate
        sut.retrySync(accountId: octo.id)
        XCTAssertFalse(sut.uiState.canSkip)
        XCTAssertFalse(sut.uiState.isPrimaryEnabled)

        await gate.open()
        for task in sut.syncTasks { await task.value }
        XCTAssertTrue(sut.uiState.canSkip)
    }

    func testTheSyncLockIgnoresTheWelcomePages() {
        var state = OnboardingFlowUiState()
        state.syncingAccountIds = ["a"]
        state.step = .welcome(2)
        XCTAssertFalse(state.isWaitingForSync)
        XCTAssertTrue(state.isPrimaryEnabled)
        XCTAssertTrue(state.canSkip)

        state.step = .profile
        state.profile = .developer
        XCTAssertTrue(state.isWaitingForSync)
        XCTAssertFalse(state.isPrimaryEnabled)
        XCTAssertFalse(state.isSecondaryEnabled)
    }

    // MARK: - Review fixes (regressions)

    private let octo = AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken)

    /// 1. Create a project waits for the first syncs, then reads fresh items.
    func testCreateAProjectWaitsForTheFirstSyncs() async throws {
        let gate = AsyncGate()
        accountSync.gate = gate
        // The lock on Skip lifts at once: Projects is reached mid-sync.
        let sut = makeSUT(syncLockTimeout: .zero)
        await advanceToConnect(sut)
        _ = sut.connect(.github)
        try await storage.save(octo, id: octo.id)
        await sut.wizardDidClose()
        await waitUntil { sut.uiState.isSyncLockReleased }
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)

        XCTAssertFalse(sut.uiState.isPrimaryEnabled)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.syncingAccounts)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectsIntro, "Nothing happens while syncing")
        XCTAssertTrue(taps(.onboardingCreateProject).isEmpty)

        await gate.open()
        for task in sut.syncTasks { await task.value }
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.createAProject)
    }

    /// 1. "Create another project" sees items synced after the first one.
    func testCreateAnotherProjectReadsTheItemsAgain() async throws {
        var inventory = try await checkoutInventory()
        let loader = GatedInventoryLoader(inventory)
        await loader.gate.open()
        let sut = makeSUT(inventoryLoader: loader)
        await advanceToProjects(sut)
        await sut.primary()
        sut.pickSuggestion(try XCTUnwrap(sut.uiState.suggestions.first))
        await sut.primary(); await sut.primary(); await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectCreated)

        // A new product shows up meanwhile (a sync finished).
        inventory.appStoreApps["asc", default: []].append(AppModel(id: "2", name: "Loyalty", bundleId: "com.example.loyalty", accountId: "asc"))
        inventory.googlePlayApps["play", default: []].append(GooglePlayAppItem(id: "com.example.loyalty", packageName: "com.example.loyalty",
                                                                                 title: "Loyalty", isManuallyAdded: false))
        loader.inventory = inventory
        await sut.secondary()

        XCTAssertEqual(loader.loadCount, 2)
        XCTAssertEqual(sut.uiState.step, .projectSuggestions)
        XCTAssertEqual(sut.uiState.suggestions.map(\.name), ["Loyalty"])
        XCTAssertTrue(sut.uiState.itemSections.flatMap(\.rows).contains { $0.title == "Loyalty" })
    }

    /// 1. An empty Firebase read is never cached; a real one is, until the accounts change.
    func testFirebaseAppsAreCachedOnlyWhenFoundAndUntilAccountsChange() async throws {
        let inventory = try await checkoutInventory()
        let registered = firebaseApps.identifiers
        firebaseApps.identifiers = [:]
        let sut = makeSUT(inventory: inventory)
        await advanceToProjects(sut)

        await sut.primary()
        XCTAssertEqual(firebaseApps.callCount, 1)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)

        firebaseApps.identifiers = registered
        await sut.primary()
        XCTAssertEqual(firebaseApps.callCount, 2, "The empty result was not cached")
        XCTAssertEqual(sut.uiState.suggestions.first?.members.count, 4)
        sut.back()

        await sut.primary()
        XCTAssertEqual(firebaseApps.callCount, 2, "A real result is cached")
        sut.back()

        // A new account (wizard from the Projects step) drops the cache.
        sut.back()
        XCTAssertEqual(sut.uiState.step, .connect(.growth))
        try await connectAccount(sut, AccountModel(id: "fb2", name: "Other Firebase", providerType: .firebase))
        await sut.primary()
        await sut.primary()
        XCTAssertEqual(firebaseApps.callCount, 3)
    }

    /// 2. Back and Skip wait while the items load; nothing moves afterwards.
    func testBackAndSkipAreDisabledWhileLoadingProjects() async throws {
        let loader = GatedInventoryLoader(try await checkoutInventory())
        let sut = makeSUT(inventoryLoader: loader)
        await advanceToProjects(sut)

        let creation = Task { await sut.primary() }
        await loader.gate.waitForArrivals()
        XCTAssertTrue(sut.uiState.isLoadingProjects)
        XCTAssertFalse(sut.uiState.canSkip)
        XCTAssertFalse(sut.uiState.canGoBack)
        XCTAssertFalse(sut.uiState.isSecondaryEnabled)
        let tapsBefore = analytics.trackedEvents.count
        sut.back()
        await sut.skip()
        await sut.secondary()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)
        XCTAssertNil(sut.uiState.completion)
        XCTAssertEqual(analytics.trackedEvents.count, tapsBefore, "Ignored taps send nothing")

        await loader.gate.open()
        await creation.value
        XCTAssertEqual(sut.uiState.step, .projectSuggestions)
        XCTAssertTrue(sut.uiState.canGoBack)
    }

    /// 2. A first sync ending after the onboarding finished sends nothing.
    func testNoEventsAfterTheOnboardingFinished() async throws {
        let gate = AsyncGate()
        accountSync.gate = gate
        // The lock on Skip lifts at once: the onboarding ends mid-sync.
        let sut = makeSUT(flags: [.projects: false], syncLockTimeout: .zero)
        await advanceToConnect(sut)
        _ = sut.connect(.github)
        try await storage.save(octo, id: octo.id)
        await sut.wizardDidClose()
        await waitUntil { sut.uiState.isSyncLockReleased }
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.completion, .finished)
        let count = analytics.trackedEvents.count

        await gate.open()
        for task in sut.syncTasks { await task.value }
        sut.back()
        await sut.skip()
        await sut.primary()

        XCTAssertEqual(analytics.trackedEvents.count, count)
        XCTAssertTrue(actions(.onboardingAccountSynced).isEmpty)
    }

    /// 3. An existing Home layout is never overwritten.
    func testAnExistingLayoutKeepsTheHome() async {
        preferences.setObject([HomeWidgetConfiguration(kind: .recentReviews)], forKey: HomeViewModel.widgetsStorageKey)
        let sut = makeSUT()

        await advanceToConnect(sut, profile: .marketing)

        XCTAssertTrue(preset.applied.isEmpty)
        XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["applied"], .bool(false))
        XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["kind"], .string("marketing"))
        XCTAssertEqual(preferences.string(forKey: OnboardingProfile.storageKey), "marketing", "The profile is still kept")
    }

    /// 3. Existing accounts keep the Home too.
    func testExistingAccountsKeepTheHome() async throws {
        try await storage.save(octo, id: octo.id)
        let sut = makeSUT()

        await advanceToConnect(sut)

        XCTAssertTrue(preset.applied.isEmpty)
        XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["applied"], .bool(false))
    }

    func testAFreshInstallReportsThePresetApplied() async {
        let sut = makeSUT()
        await advanceToConnect(sut)
        XCTAssertEqual(actions(.onboardingHomePreset).first?.parameters["applied"], .bool(true))
    }

    /// 4. A failed first sync shows "Sync failed", and Retry runs it again.
    func testAFailedFirstSyncCanBeRetried() async throws {
        accountSync.succeeds = false
        let sut = makeSUT()
        await advanceToConnect(sut)
        try await connectAccount(sut, octo)

        XCTAssertEqual(sut.uiState.accountRows(for: .code).map(\.syncStatus), [.failed])
        XCTAssertFalse(sut.uiState.isSyncingAccounts)

        accountSync.succeeds = true
        sut.retrySync(accountId: octo.id)
        XCTAssertEqual(sut.uiState.accountRows(for: .code).map(\.syncStatus), [.syncing])
        for task in sut.syncTasks { await task.value }

        XCTAssertEqual(accountSync.syncCount, 2)
        XCTAssertEqual(sut.uiState.accountRows(for: .code).map(\.syncStatus), [.synced])
        XCTAssertEqual(actions(.onboardingAccountSynced).map { $0.parameters["result"] }, [.string("failure"), .string("success")])
    }

    /// 5. Continue can't race the account reload after the wizard.
    func testTheButtonsWaitForTheWizardAndItsReload() async throws {
        let sut = makeSUT()
        await advanceToConnect(sut)

        _ = sut.connect(.github)
        XCTAssertFalse(sut.uiState.isPrimaryEnabled)
        XCTAssertFalse(sut.uiState.canSkip)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .connect(.code), "Continue waits for the wizard")

        try await storage.save(octo, id: octo.id)
        await sut.wizardDidClose()
        // Then the first sync (see the sync lock tests).
        for task in sut.syncTasks { await task.value }
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)
        await sut.primary()
        XCTAssertEqual(taps(.onboardingContinue).last?.parameters["count"], .int(1), "Counted the new account")
    }

    /// 5. A failed reload is not reported as a cancel.
    func testAFailedReloadIsNotACancel() async {
        let sut = makeSUT()
        await advanceToConnect(sut)
        _ = sut.connect(.gitlab)
        await storage.failFetchAll(AccountModel.self)

        await sut.wizardDidClose()

        XCTAssertTrue(taps(.onboardingWizardCancel).isEmpty)
        XCTAssertTrue(actions(.onboardingAccountConnected).isEmpty)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled, "The buttons come back")
    }
}
