import XCTest
import StackProtocols
@testable import StackConnect

/// Link Items: one row per store with items, the suggestion's items in
/// place, and a pushed screen per store with its items by company.
@MainActor
final class OnboardingProjectItemsProviderTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var analytics: MockAnalyticsTracker!
    private var projectStore: StackProjectStore!
    private var firebaseApps: StubFirebaseAppsLoader!

    private let apple = AccountProviderGroup.Kind.provider(.apple)
    private let googlePlay = AccountProviderGroup.Kind.provider(.googlePlay)
    private let code = AccountProviderGroup.Kind.category(.code)
    /// No app lock step here (its own tests are in OnboardingFlowViewModelTests).
    private static var noPasscode: MockDeviceOwnerAuthenticator {
        let authenticator = MockDeviceOwnerAuthenticator()
        authenticator.canAuthenticate = false
        return authenticator
    }

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        analytics = MockAnalyticsTracker()
        projectStore = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        firebaseApps = StubFirebaseAppsLoader()
    }

    override func tearDown() async throws {
        storage = nil
        analytics = nil
        projectStore = nil
        firebaseApps = nil
        try await super.tearDown()
    }

    // MARK: Fixtures

    /// Two App Store Connect teams (ICPlay: 6 apps, acme apps: 4), a Google
    /// Play and a Firebase account sharing Checkout, and code repositories of
    /// two owners on GitHub and GitLab.
    private func inventory() async throws -> StackProjectInventory {
        let icplay = AccountModel(id: "asc1", name: "ICPlay", providerType: .apple)
        let acme = AccountModel(id: "asc2", name: "acme apps", providerType: .apple)
        let play = AccountModel(id: "play", name: "Acme Play", providerType: .googlePlay)
        let fb = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)
        let github = AccountModel(id: "gh", name: "Rubens GitHub", providerType: .github)
        let gitlab = AccountModel(id: "gl", name: "Work GitLab", providerType: .gitlab)
        let accounts = [icplay, acme, play, fb, github, gitlab]
        for account in accounts { try await storage.save(account, id: account.id) }

        var inventory = StackProjectInventory()
        inventory.accounts = accounts
        inventory.hasReadAccounts = true
        let icplayApps = ["Checkout", "Wallet", "Radio", "Podcasts", "News", "Weather"].enumerated().map { index, name in
            AppModel(id: "i\(index)", name: name, bundleId: name == "Checkout" ? "com.example.checkout" : "br.icplay.\(name.lowercased())",
                     accountId: "asc1")
        }
        let acmeApps = ["Alpha", "Beta", "Gamma", "Delta"].enumerated().map { index, name in
            AppModel(id: "a\(index)", name: name, bundleId: "com.acme.\(name.lowercased())", accountId: "asc2")
        }
        inventory.appStoreApps = ["asc1": icplayApps, "asc2": acmeApps]
        inventory.googlePlayApps = ["play": [GooglePlayAppItem(id: "com.example.checkout", packageName: "com.example.checkout",
                                                               title: "Checkout", isManuallyAdded: false)]]
        inventory.setFirebaseProjects([FirebaseProjectModel(id: "checkout-prod", displayName: "checkout-prod", projectId: "checkout-prod")],
                                      accountId: "fb")
        firebaseApps.identifiers = [.firebaseProject(accountId: "fb", projectId: "checkout-prod"): ["com.example.checkout"]]
        inventory.repositories = [
            "gh": [repository(.github, "icplay/ios-app", "ios-app"), repository(.github, "rubens/dotfiles", "dotfiles")],
            "gl": [repository(.gitlab, "ICPlay/android", "android")]
        ]
        return inventory
    }

    private func repository(_ host: CodeHostKind, _ path: String, _ name: String) -> CodeRepository {
        CodeRepository(host: host, externalId: path, fullPath: path, name: name, defaultBranch: "main", webURL: nil,
                       visibility: .private, lastActivityAt: nil, summary: nil)
    }

    private func makeSUT(inventory: StackProjectInventory) -> OnboardingFlowViewModel {
        OnboardingFlowViewModel(
            storage: storage,
            preferences: MockKeyStorable(),
            homePreset: RecordingHomePreset(),
            featureFlags: .testing([
                .googlePlayAccounts: true, .projects: true
            ]),
            analytics: analytics,
            userProperties: analytics,
            accountSync: StubOnboardingAccountSync(),
            projectStore: projectStore,
            inventoryLoader: StubStackProjectInventoryLoader(inventory),
            firebaseProjects: nil,
            firebaseApps: firebaseApps,
            appLock: AppLockSwitch(preferences: AppLockPreferences(storage: MockKeyStorable()), lock: MockAppLock(),
                                   authenticator: Self.noPasscode),
            // The push pages (always offered on iOS 17.2+, no flag) are
            // covered by `OnboardingPushStepTests`; here the flow is the one
            // without them, as on an older iOS.
            isPushOnboardingSupported: false,
            appLockConfirmationDelay: .zero
        )
    }

    /// Welcome → profile → connect loops (skipped) → Projects → Create a
    /// project → the Checkout suggestion (or scratch) → named → Link Items.
    private func linkItems(fromSuggestion: Bool = true) async throws -> OnboardingFlowViewModel {
        let sut = makeSUT(inventory: try await inventory())
        await sut.start()
        await sut.skip()
        sut.selectProfile(.developer)
        await sut.primary()
        await sut.skip(); await sut.skip(); await sut.skip()
        XCTAssertEqual(sut.uiState.step, .projectsIntro)
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectSuggestions)
        if fromSuggestion {
            let suggestion = try XCTUnwrap(sut.uiState.suggestions.first { $0.name == "Checkout" })
            sut.pickSuggestion(suggestion)
        } else {
            await sut.primary()
            sut.uiState.draft.name = "Scratch"
        }
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectItems)
        return sut
    }

    private func taps(_ button: AnalyticsButton) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.buttonTap && $0.parameters[AnalyticsParameterKey.buttonName] == .string(button.rawValue)
        }
    }

    private var screenViews: [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.name == AnalyticsEventName.screenView }
    }

    private func company(_ name: String, of kind: AccountProviderGroup.Kind, in sut: OnboardingFlowViewModel) throws -> OnboardingProjectItemCompany {
        try XCTUnwrap(sut.uiState.companies(for: kind).first { $0.name == name })
    }

    // MARK: Link Items

    func testLinkItemsShowsOneRowPerProviderWithCounts() async throws {
        let sut = try await linkItems()

        let summaries = sut.uiState.providerSummaries
        XCTAssertEqual(summaries.map(\.id), ["apple", "googlePlay", "firebase", "code"], "The accounts lists' order")
        XCTAssertEqual(summaries.map(\.itemCount), [10, 1, 1, 3])
        XCTAssertEqual(summaries.map(\.selectedCount), [1, 1, 1, 0], "The suggestion's preselected items")
        XCTAssertEqual(OnboardingFlowCopy.providerSummary(selected: 1, of: 10),
                       String(localized: "\(1) of \(10) selected", comment: "Onboarding Link Items step: a store row, how many of its items are checked, e.g. “3 of 42 selected”."))
        XCTAssertEqual(OnboardingFlowCopy.providerSummary(selected: 0, of: 3), StackProjectCopy.itemCount(3))
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.nextWithCount(3))
    }

    func testSuggestedItemsAreListedAboveTheProviders() async throws {
        let sut = try await linkItems()

        let suggested = sut.uiState.suggestedRows
        XCTAssertEqual(suggested.map(\.item), sut.uiState.draft.suggestion?.items)
        XCTAssertEqual(Set(suggested.map(\.item)), [
            .appStoreApp(accountId: "asc1", appId: "i0"),
            .googlePlayApp(accountId: "play", packageName: "com.example.checkout"),
            .firebaseProject(accountId: "fb", projectId: "checkout-prod")
        ])
        XCTAssertTrue(suggested.allSatisfy { sut.uiState.reason(for: $0.item) != nil }, "Each with its reason chip")
        XCTAssertEqual(suggested.first { $0.provider == .apple }?.subtitle, "ICPlay · com.example.checkout")

        // Toggled in place, without opening a provider.
        sut.toggleItem(.googlePlayApp(accountId: "play", packageName: "com.example.checkout"))
        XCTAssertEqual(taps(.onboardingProjectItem).last?.parameters[AnalyticsParameterKey.screenName], .string("onboarding_project_items"))
        XCTAssertEqual(sut.uiState.providerSummaries.first { $0.kind == googlePlay }?.selectedCount, 0)
    }

    func testFromScratchThereIsNoSuggestedSection() async throws {
        let sut = try await linkItems(fromSuggestion: false)

        XCTAssertTrue(sut.uiState.suggestedRows.isEmpty)
        XCTAssertEqual(sut.uiState.providerSummaries.map(\.selectedCount), [0, 0, 0, 0])
        XCTAssertFalse(sut.uiState.isPrimaryEnabled)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.pickAtLeastOneItem)
    }

    // MARK: Provider screen

    func testOpeningAProviderPushesItsItemsByCompany() async throws {
        let sut = try await linkItems()

        sut.openItemsProvider(apple)

        XCTAssertEqual(sut.uiState.step, .projectItemsProvider(apple))
        let tap = try XCTUnwrap(taps(.onboardingProjectProvider).last)
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.kind], .string("app_store_connect"))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.count], .int(10))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.screenName], .string("onboarding_project_items"))
        let screen = try XCTUnwrap(screenViews.last)
        XCTAssertEqual(screen.parameters[AnalyticsParameterKey.screenName], .string("onboarding_project_items_provider"))
        XCTAssertEqual(screen.parameters[AnalyticsParameterKey.kind], .string("app_store_connect"))
        XCTAssertEqual(sut.uiState.progressPosition, sut.uiState.progressSteps.count, "Still the Projects step of the progress bar")
        XCTAssertTrue(sut.uiState.canSkip)
        XCTAssertTrue(sut.uiState.canGoBack)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.doneTitle)
        XCTAssertTrue(sut.uiState.isPrimaryEnabled)

        let companies = sut.uiState.companies(for: apple)
        XCTAssertEqual(companies.map(\.name), ["acme apps", "ICPlay"], "Companies by name")
        XCTAssertEqual(companies.map { $0.rows.map(\.title) }, [
            ["Alpha", "Beta", "Delta", "Gamma"],
            ["Checkout", "News", "Podcasts", "Radio", "Wallet", "Weather"]
        ])
        XCTAssertEqual(companies.last?.rows.first?.detail, "com.example.checkout", "The bundle ID under the name")
    }

    func testCodeIsGroupedByOwnerAcrossHosts() async throws {
        let sut = try await linkItems()

        sut.openItemsProvider(code)

        XCTAssertEqual(taps(.onboardingProjectProvider).last?.parameters[AnalyticsParameterKey.kind], .string("code"))
        XCTAssertEqual(screenViews.last?.parameters[AnalyticsParameterKey.kind], .string("code"))
        let companies = sut.uiState.companies(for: code)
        XCTAssertEqual(companies.count, 2)
        XCTAssertEqual(companies.first?.rows.map(\.detail), ["icplay/ios-app", "ICPlay/android"],
                       "One owner, whatever the host or the spelling")
        XCTAssertEqual(companies.last?.name, "rubens")
    }

    func testTheCompanyOfAnItem() {
        let account = AccountModel(id: "gh", name: "Rubens GitHub", providerType: .github)
        XCTAssertEqual(OnboardingFlowViewModel.company(of: .repository(accountId: "gh", host: .github, path: "acme/app"), account: account), "acme")
        XCTAssertEqual(OnboardingFlowViewModel.company(of: .repository(accountId: "gh", host: .azureDevOps, path: "northwind/Mobile/Trailhead"),
                                                       account: account), "northwind")
        XCTAssertEqual(OnboardingFlowViewModel.company(of: .repository(accountId: "gh", host: .github, path: "solo"), account: account),
                       "Rubens GitHub", "No owner in the path: the account")
        let team = AccountModel(id: "asc", name: "ICPlay", providerType: .apple)
        XCTAssertEqual(OnboardingFlowViewModel.company(of: .appStoreApp(accountId: "asc", appId: "1"), account: team), "ICPlay")
    }

    // MARK: Select all

    func testSelectAllAndDeselectAllPerCompany() async throws {
        let sut = try await linkItems()
        sut.openItemsProvider(apple)
        let icplay = try company("ICPlay", of: apple, in: sut)
        XCTAssertFalse(icplay.isFullySelected(Set(sut.uiState.draft.items)), "Only Checkout is checked")

        sut.toggleCompany(icplay)

        XCTAssertTrue(icplay.isFullySelected(Set(sut.uiState.draft.items)))
        XCTAssertEqual(sut.uiState.draft.items.count, 3 + 5, "Only the missing ones are added")
        XCTAssertEqual(Set(sut.uiState.draft.items).count, sut.uiState.draft.items.count, "No duplicates")
        var tap = try XCTUnwrap(taps(.onboardingProjectSelectAll).last)
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.kind], .string("app_store_connect"))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.selected], .bool(true))
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.screenName], .string("onboarding_project_items_provider"))
        XCTAssertTrue(taps(.onboardingProjectItem).isEmpty, "Select all is one event, not one per item")
        let acme = try company("acme apps", of: apple, in: sut)
        XCTAssertTrue(acme.rows.allSatisfy { !sut.uiState.draft.items.contains($0.item) }, "Other companies untouched")

        sut.toggleCompany(icplay)

        tap = try XCTUnwrap(taps(.onboardingProjectSelectAll).last)
        XCTAssertEqual(tap.parameters[AnalyticsParameterKey.selected], .bool(false))
        XCTAssertTrue(icplay.rows.allSatisfy { !sut.uiState.draft.items.contains($0.item) })
        XCTAssertEqual(Set(sut.uiState.draft.items), [
            .googlePlayApp(accountId: "play", packageName: "com.example.checkout"),
            .firebaseProject(accountId: "fb", projectId: "checkout-prod")
        ], "Other stores' items stay")
    }

    // MARK: Search

    func testSearchFiltersByNameAndIdentifier() async throws {
        let sut = try await linkItems()
        XCTAssertTrue(sut.uiState.showsItemSearch(for: apple), "10 items")
        XCTAssertFalse(sut.uiState.showsItemSearch(for: googlePlay), "1 item")
        XCTAssertFalse(sut.uiState.showsItemSearch(for: code), "3 items")
        sut.openItemsProvider(apple)

        sut.uiState.itemSearchQuery = "wallet"
        XCTAssertEqual(sut.uiState.companies(for: apple).map(\.name), ["ICPlay"])
        XCTAssertEqual(sut.uiState.companies(for: apple).flatMap(\.rows).map(\.title), ["Wallet"])

        sut.uiState.itemSearchQuery = "  COM.ACME.B "
        XCTAssertEqual(sut.uiState.companies(for: apple).flatMap(\.rows).map(\.title), ["Beta"], "By bundle ID, case-insensitive")

        sut.uiState.itemSearchQuery = "zzz"
        XCTAssertTrue(sut.uiState.companies(for: apple).isEmpty)
        XCTAssertEqual(sut.uiState.itemCount(for: apple), 10, "The count ignores the search")

        // Select all applies to the rows shown.
        sut.uiState.itemSearchQuery = "br.icplay.w"
        let shown = try company("ICPlay", of: apple, in: sut)
        XCTAssertEqual(shown.rows.map(\.title), ["Wallet", "Weather"])
        sut.toggleCompany(shown)
        XCTAssertEqual(sut.uiState.providerSummaries.first { $0.kind == apple }?.selectedCount, 3)

        // A store opens with an empty search.
        sut.back()
        sut.openItemsProvider(apple)
        XCTAssertEqual(sut.uiState.itemSearchQuery, "")
        XCTAssertEqual(sut.uiState.companies(for: apple).flatMap(\.rows).count, 10)
    }

    // MARK: Shared selection

    func testSelectionsAreSharedWithLinkItems() async throws {
        let sut = try await linkItems()
        sut.openItemsProvider(apple)
        let wallet = StackProjectItem.appStoreApp(accountId: "asc1", appId: "i1")

        sut.toggleItem(wallet)

        let toggle = try XCTUnwrap(taps(.onboardingProjectItem).last)
        XCTAssertEqual(toggle.parameters[AnalyticsParameterKey.kind], .string("app_store_connect"))
        XCTAssertEqual(toggle.parameters[AnalyticsParameterKey.selected], .bool(true))
        XCTAssertEqual(toggle.parameters[AnalyticsParameterKey.suggested], .bool(false))
        XCTAssertEqual(toggle.parameters[AnalyticsParameterKey.screenName], .string("onboarding_project_items_provider"))

        // Done: back to Link Items with the new count.
        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .projectItems)
        let done = try XCTUnwrap(taps(.onboardingContinue).last)
        XCTAssertEqual(done.parameters[AnalyticsParameterKey.step], .string("items_provider"))
        XCTAssertEqual(done.parameters[AnalyticsParameterKey.kind], .string("app_store_connect"))
        XCTAssertEqual(done.parameters[AnalyticsParameterKey.count], .int(2))
        XCTAssertEqual(sut.uiState.providerSummaries.first { $0.kind == apple }?.selectedCount, 2)
        XCTAssertEqual(sut.uiState.primaryTitle, OnboardingFlowCopy.nextWithCount(4))
        XCTAssertEqual(sut.uiState.draft.items.last, wallet, "Kept in check order")

        // Back also returns, and keeps the selection.
        sut.openItemsProvider(apple)
        sut.toggleItem(wallet)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .projectItems)
        XCTAssertEqual(taps(.onboardingBack).last?.parameters[AnalyticsParameterKey.screenName], .string("onboarding_project_items_provider"))
        XCTAssertFalse(sut.uiState.draft.items.contains(wallet))

        // On to Review, and Back returns to Link Items (not the store).
        await sut.primary()
        XCTAssertEqual(sut.uiState.step, .projectReview)
        sut.back()
        XCTAssertEqual(sut.uiState.step, .projectItems)
    }

    func testTheInjectedAppLockKeepsTheStepOut() async throws {
        let sut = makeSUT(inventory: try await inventory())

        XCTAssertFalse(sut.uiState.offersAppLock, "Never the machine's own passcode setting")
        XCTAssertFalse(sut.uiState.progressSteps.contains(.appLock))
    }

    // MARK: Added by you

    func testAddedByYouIsHiddenUntilAnItemIsAdded() async throws {
        let sut = try await linkItems()

        XCTAssertTrue(sut.uiState.manualSections.isEmpty, "Only the suggestion's items are checked")
    }

    func testItemsCheckedOnAProviderScreenAreListedInCheckOrder() async throws {
        let sut = try await linkItems()
        let weather = StackProjectItem.appStoreApp(accountId: "asc1", appId: "i5")
        let alpha = StackProjectItem.appStoreApp(accountId: "asc2", appId: "a0")
        sut.openItemsProvider(apple)

        sut.toggleItem(weather)
        sut.toggleItem(alpha)
        XCTAssertEqual(taps(.onboardingProjectItem).last?.parameters[AnalyticsParameterKey.section], .string("provider"))
        await sut.primary()

        XCTAssertEqual(sut.uiState.step, .projectItems)
        let sections = sut.uiState.manualSections
        XCTAssertEqual(sections.map(\.kind), [apple], "One store: a flat list")
        XCTAssertEqual(sections.first?.rows.map(\.item), [weather, alpha], "The order they were checked, not by name")
        XCTAssertEqual(sections.first?.rows.first?.subtitle, "ICPlay · br.icplay.weather", "Account · identifier, as Suggested")
        XCTAssertFalse(sut.uiState.suggestedRows.map(\.item).contains(weather), "Suggested is unchanged")
    }

    func testUncheckingAnAddedItemRemovesItFromTheDraftAndTheSection() async throws {
        let sut = try await linkItems()
        let wallet = StackProjectItem.appStoreApp(accountId: "asc1", appId: "i1")
        sut.openItemsProvider(apple)
        sut.toggleItem(wallet)
        await sut.primary()
        XCTAssertEqual(sut.uiState.manualSections.flatMap(\.rows).map(\.item), [wallet])

        sut.toggleItem(wallet)

        let toggle = try XCTUnwrap(taps(.onboardingProjectItem).last)
        XCTAssertEqual(toggle.parameters[AnalyticsParameterKey.section], .string("manual"))
        XCTAssertEqual(toggle.parameters[AnalyticsParameterKey.selected], .bool(false))
        XCTAssertEqual(toggle.parameters[AnalyticsParameterKey.screenName], .string("onboarding_project_items"))
        XCTAssertFalse(sut.uiState.draft.items.contains(wallet))
        XCTAssertTrue(sut.uiState.manualSections.isEmpty, "Hidden again once empty")
        XCTAssertEqual(sut.uiState.providerSummaries.first { $0.kind == apple }?.selectedCount, 1)
    }

    func testUncheckingASuggestedItemKeepsItInSuggested() async throws {
        let sut = try await linkItems()
        let play = StackProjectItem.googlePlayApp(accountId: "play", packageName: "com.example.checkout")

        sut.toggleItem(play)
        sut.toggleItem(play)

        XCTAssertEqual(taps(.onboardingProjectItem).map { $0.parameters[AnalyticsParameterKey.section] },
                       [.string("suggested"), .string("suggested")])
        XCTAssertTrue(sut.uiState.manualSections.isEmpty, "A re-checked suggested item stays in Suggested")
    }

    func testFromScratchEveryCheckedItemIsAddedByYouByStore() async throws {
        let sut = try await linkItems(fromSuggestion: false)
        let repo = try XCTUnwrap(sut.uiState.companies(for: code).flatMap(\.rows).first { $0.title == "dotfiles" }?.item)
        let radio = StackProjectItem.appStoreApp(accountId: "asc1", appId: "i2")

        sut.openItemsProvider(code)
        sut.toggleItem(repo)
        await sut.primary()
        sut.openItemsProvider(apple)
        sut.toggleItem(radio)
        await sut.primary()

        let sections = sut.uiState.manualSections
        XCTAssertEqual(sections.map(\.kind), [apple, code], "Several stores: grouped, in the accounts lists' order")
        XCTAssertEqual(sections.map { $0.rows.map(\.item) }, [[radio], [repo]])
        XCTAssertEqual(sut.uiState.draft.items, [repo, radio])
    }

    func testSkipOnAProviderScreenEndsTheProjects() async throws {
        let sut = try await linkItems()
        sut.openItemsProvider(code)

        await sut.skip()

        XCTAssertEqual(taps(.onboardingSkip).last?.parameters[AnalyticsParameterKey.scope], .string("project"))
        XCTAssertEqual(sut.uiState.completion, .skippedProjects)
    }

    func testAProviderOpensOnlyFromLinkItems() async throws {
        let sut = try await linkItems()
        sut.back()
        XCTAssertEqual(sut.uiState.step, .projectName)

        sut.openItemsProvider(apple)

        XCTAssertEqual(sut.uiState.step, .projectName)
        XCTAssertTrue(taps(.onboardingProjectProvider).isEmpty)
    }
}
