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
    /// Holds every sync until opened (open by default).
    var gate: AsyncGate?
    private(set) var syncCount = 0
    func syncNewAccounts() async -> Bool {
        syncCount += 1
        await gate?.wait()
        return succeeds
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

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        preferences = MockKeyStorable()
        preset = RecordingHomePreset()
        analytics = MockAnalyticsTracker()
        accountSync = StubOnboardingAccountSync()
        projectStore = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        firebaseApps = StubFirebaseAppsLoader()
    }

    override func tearDown() async throws {
        storage = nil
        preferences = nil
        preset = nil
        analytics = nil
        accountSync = nil
        projectStore = nil
        firebaseApps = nil
        try await super.tearDown()
    }

    /// Code hosts and Google Play ON, Projects ON unless told otherwise.
    private func makeSUT(
        flags: [FeatureFlag: Bool] = [:],
        inventory: StackProjectInventory = StackProjectInventory()
    ) -> OnboardingFlowViewModel {
        makeSUT(flags: flags, inventoryLoader: StubStackProjectInventoryLoader(inventory))
    }

    private func makeSUT(
        flags: [FeatureFlag: Bool] = [:],
        inventoryLoader: StackProjectInventoryLoading
    ) -> OnboardingFlowViewModel {
        var values: [FeatureFlag: Bool] = [
            .githubAccounts: true, .gitlabAccounts: true, .azureDevOpsAccounts: true,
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
            firebaseApps: firebaseApps
        )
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

        let release = makeSUT(flags: [.githubAccounts: false, .gitlabAccounts: false, .azureDevOpsAccounts: false,
                                      .googlePlayAccounts: false])
        XCTAssertEqual(release.uiState.connectSteps, [.stores, .growth], "No code host can be added: no Code step")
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
            "profile": .string("developer"), "count": .int(0), "project_count": .int(0)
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

    // MARK: - Review fixes (regressions)

    private let octo = AccountModel(id: "gh1", name: "Octo", providerType: .github, authMethod: .accessToken)

    /// 1. Create a project waits for the first syncs, then reads fresh items.
    func testCreateAProjectWaitsForTheFirstSyncs() async throws {
        let gate = AsyncGate()
        accountSync.gate = gate
        let sut = makeSUT()
        await advanceToConnect(sut)
        _ = sut.connect(.github)
        try await storage.save(octo, id: octo.id)
        await sut.wizardDidClose()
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
        let sut = makeSUT(flags: [.projects: false])
        await advanceToConnect(sut)
        _ = sut.connect(.github)
        try await storage.save(octo, id: octo.id)
        await sut.wizardDidClose()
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
