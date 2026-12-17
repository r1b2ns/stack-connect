import XCTest
import APIProviderFirebase
import StackProtocols
@testable import StackConnect

/// The ViewModels of the Growth screens (flag `accountCategories`): cache
/// first then refresh, writes through the adapter, annotations, analytics.
@MainActor
final class GrowthViewModelsTests: XCTestCase {

    private typealias F = GrowthFixtures

    private var storage: MockPersistentStorable!
    private var adapter: MockGrowthAdapter!
    private var analytics: MockAnalyticsTracker!
    private var keychain: MockKeyStorable!
    private var repository: GrowthRepository!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        adapter = MockGrowthAdapter()
        analytics = MockAnalyticsTracker()
        keychain = MockKeyStorable()
        repository = GrowthRepository(storage: storage)
    }

    override func tearDown() async throws {
        repository = nil
        keychain = nil
        analytics = nil
        adapter = nil
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Project list

    private func projectList(account: AccountModel = F.account(), adapter: MockGrowthAdapter? = nil, noAdapter: Bool = false) -> GrowthProjectListViewModel {
        GrowthProjectListViewModel(
            account: account,
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            googleAuth: MockGoogleAuthService(),
            adapterFactory: MockGrowthAdapterFactory(adapter: noAdapter ? nil : (adapter ?? self.adapter)),
            statusProvider: MockAccountStatusProvider()
        )
    }

    func testProjectListShowsTheRefreshedProjectsWithinScope() async {
        adapter.projectsResult = .success([F.project("beta"), F.project("alpha")])
        let sut = projectList(account: F.account(projects: ["alpha"]))

        await sut.load()

        XCTAssertEqual(sut.uiState.projects.map(\.id), ["acc.alpha"])
        XCTAssertNil(sut.uiState.error)
        XCTAssertFalse(sut.uiState.isLoading)
        XCTAssertTrue(analytics.trackedEvents.isEmpty, "Loading is not tracked")
    }

    func testProjectListKeepsTheCacheWhenTheRefreshFails() async throws {
        try await repository.saveProjects([F.project("alpha")], scope: GrowthScope(account: F.account()))
        adapter.projectsResult = .failure(URLError(.notConnectedToInternet))
        let sut = projectList()

        await sut.load()

        XCTAssertEqual(sut.uiState.projects.map(\.id), ["acc.alpha"], "Offline: the cache stays")
        XCTAssertNil(sut.uiState.error, "Over a cache the failure is a toast")
        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    func testProjectListWithoutCacheOrCredentialsShowsTheError() async {
        let sut = projectList(noAdapter: true)

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, String(localized: "No credentials found for this account."))
        XCTAssertEqual(analytics.actions(of: .refresh), [.action(.refresh, on: .growthProjectList, result: .failure)])
    }

    func testFavoriteAndArchiveAreAnnotations() async {
        adapter.projectsResult = .success([F.project("alpha"), F.project("beta"), F.project("gamma")])
        let sut = projectList()
        await sut.load()
        let gamma = sut.uiState.projects[2]
        let alpha = sut.uiState.projects[0]

        await sut.toggleFavorite(gamma)
        await sut.toggleArchive(alpha)

        XCTAssertEqual(sut.uiState.visibleProjects.map(\.origin.externalId), ["gamma", "beta"], "Favorites first, archived hidden")
        sut.uiState.showsArchived = true
        XCTAssertEqual(sut.uiState.visibleProjects.map(\.origin.externalId), ["gamma", "alpha", "beta"])
        XCTAssertEqual(sut.uiState.archivedCount, 1)
        XCTAssertEqual(analytics.actions(of: .toggleFavorite).first?.parameters["enabled"], .bool(true))
        XCTAssertEqual(analytics.results(of: .toggleArchive), [.success])

        // A fresh screen reads them back (annotations survive the re-sync).
        let reloaded = projectList()
        await reloaded.load()
        XCTAssertTrue(reloaded.uiState.isFavorite(gamma))
        XCTAssertTrue(reloaded.uiState.isArchived(alpha))
    }

    func testFavoriteFailureIsTracked() async {
        await storage.failSaveRecords(typeName: RecordAnnotation.storageTypeName)
        let sut = projectList()

        await sut.toggleFavorite(F.project("alpha"))

        XCTAssertEqual(analytics.results(of: .toggleFavorite), [.failure])
        XCTAssertFalse(sut.uiState.isFavorite(F.project("alpha")))
    }

    func testProjectSearchMatchesNameAndId() async {
        adapter.projectsResult = .success([F.project("alpha", name: "Trailhead"), F.project("beta", name: "Mosaic")])
        let sut = projectList()
        await sut.load()

        sut.uiState.searchQuery = "trail"
        XCTAssertEqual(sut.uiState.visibleProjects.map(\.origin.externalId), ["alpha"])
        sut.uiState.searchQuery = "beta"
        XCTAssertEqual(sut.uiState.visibleProjects.map(\.origin.externalId), ["beta"])
    }

    // MARK: - Project detail

    func testDetailMenuComesFromTheCapabilities() {
        let state = GrowthProjectDetailUiState(project: F.project(), account: F.account())

        XCTAssertEqual(state.sections, [.apps, .flags, .audiences, .metrics, .messaging])
        XCTAssertEqual(GrowthMenuSection.sections(for: .growth([.projects, .flags])), [.apps, .flags])
        XCTAssertEqual(GrowthMenuSection.sections(for: .stores([.apps])), [])
    }

    func testDetailMenuOrderIsSavedAsAnAnnotation() async throws {
        let project = F.project()
        try await repository.saveProjects([project], scope: GrowthScope(account: F.account()))
        let sut = GrowthProjectDetailViewModel(project: project, account: F.account(), storage: storage, analytics: analytics)
        await sut.load()

        await sut.moveSection(from: IndexSet(integer: 4), to: 0)

        XCTAssertEqual(sut.uiState.sections.first, .messaging)
        XCTAssertEqual(analytics.actions(of: .reorderServices), [.action(.reorderServices, on: .growthProjectDetail, result: .success)])
        let reloaded = GrowthProjectDetailViewModel(project: project, account: F.account(), storage: storage, analytics: analytics)
        await reloaded.load()
        XCTAssertEqual(reloaded.uiState.sections, [.messaging, .apps, .flags, .audiences, .metrics])
    }

    func testDetailCarriesTheFirebaseScreensMenuOrderOnce() async throws {
        let project = F.project()
        try await repository.saveProjects([project], scope: GrowthScope(account: F.account()))
        let legacy = FirebaseProjectMenuOrder(projectId: project.origin.externalId, orderedItems: ["analyticsDashboard", "remoteConfig", "apps", "messaging"])
        try await storage.save(legacy, id: "firebase-menu-order.\(project.origin.externalId)")
        let sut = GrowthProjectDetailViewModel(project: project, account: F.account(), storage: storage, analytics: analytics)

        await sut.load()

        XCTAssertEqual(sut.uiState.sections, [.metrics, .flags, .audiences, .apps, .messaging])
        let annotation = try await repository.annotation(for: project)
        XCTAssertEqual(annotation?.menuOrder, ["metrics", "flags", "audiences", "apps", "messaging"], "Carried into the annotation")

        // Once: the user's new order wins over the legacy one afterwards.
        await sut.moveSection(from: IndexSet(integer: 3), to: 0)
        let reloaded = GrowthProjectDetailViewModel(project: project, account: F.account(), storage: storage, analytics: analytics)
        await reloaded.load()
        XCTAssertEqual(reloaded.uiState.sections.first, .apps)
    }

    func testDetailMenuOrderAppendsNewSectionsAndDropsUnknownOnes() {
        let ordered = GrowthMenuSection.ordered([.apps, .flags, .metrics], by: ["metrics", "gone", "apps"])

        XCTAssertEqual(ordered, [.metrics, .apps, .flags])
    }

    func testDetailReorderFailureIsTracked() async {
        await storage.failSaveRecords(typeName: RecordAnnotation.storageTypeName)
        let sut = GrowthProjectDetailViewModel(project: F.project(), account: F.account(), storage: storage, analytics: analytics)

        await sut.moveSection(from: IndexSet(integer: 0), to: 2)

        XCTAssertEqual(analytics.results(of: .reorderServices), [.failure])
    }

    func testDetailShowsTheAppCount() {
        let state = GrowthProjectDetailUiState(project: F.project(), account: F.account())

        XCTAssertNotNil(state.subtitle(for: .apps))
        XCTAssertNil(state.subtitle(for: .flags))
    }

    // MARK: - Flags

    private func flags(project: GrowthProject = F.project(), screen: AnalyticsScreen = .growthFlags, noAdapter: Bool = false,
                       account: AccountModel = F.account(), googleAuth: MockGoogleAuthService = MockGoogleAuthService()) -> GrowthFlagsViewModel {
        GrowthFlagsViewModel(
            project: project,
            account: account,
            screen: screen,
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            googleAuth: googleAuth,
            adapterFactory: MockGrowthAdapterFactory(adapter: noAdapter ? nil : adapter)
        )
    }

    func testFlagsLoadTheServiceDocumentAndCacheIt() async throws {
        let project = F.project()
        adapter.documents = [project.id: .success(F.document(project: project))]
        let sut = flags(project: project)

        await sut.load()

        XCTAssertTrue(sut.uiState.isLive)
        XCTAssertTrue(sut.uiState.canEdit)
        XCTAssertFalse(sut.uiState.canPublish, "Nothing to publish yet")
        XCTAssertEqual(sut.uiState.document.flags.map(\.key), ["banner", "limit"])
        let cached = try await repository.document(for: project)
        XCTAssertEqual(cached.flags.map(\.key), ["banner", "limit"])
        XCTAssertNil(cached.revision)
    }

    func testCachedFlagsAreReadOnlyOffline() async throws {
        let project = F.project()
        try await repository.saveDocument(F.document(project: project), scope: GrowthScope(account: F.account()))
        adapter.documents = [project.id: .failure(URLError(.notConnectedToInternet))]
        let sut = flags(project: project)

        await sut.load()

        XCTAssertEqual(sut.uiState.document.flags.count, 2)
        XCTAssertFalse(sut.uiState.isLive)
        XCTAssertFalse(sut.uiState.canEdit)
        XCTAssertNil(sut.uiState.error)
        XCTAssertNotNil(sut.uiState.toastMessage)
        sut.deleteFlag(key: "banner")
        XCTAssertEqual(sut.uiState.document.flags.count, 2, "Edits need a live document")
    }

    func testEditingThenPublishingGoesThroughTheAdapter() async throws {
        let project = F.project()
        adapter.documents = [project.id: .success(F.document(project: project))]
        let sut = flags(project: project)
        await sut.load()
        var limit = try XCTUnwrap(sut.uiState.document.flag(key: "limit"))
        limit.defaultValue = .number(10)

        sut.saveFlag(limit, replacing: "limit")
        sut.deleteFlag(key: "banner")
        XCTAssertTrue(sut.uiState.canPublish)
        await sut.publish()

        let sent = try XCTUnwrap(adapter.published.first)
        XCTAssertEqual(sent.flags.map(\.key), ["limit"])
        XCTAssertEqual(sent.flag(key: "limit")?.defaultValue, .number(10))
        XCTAssertEqual(sent.revision?.token, "etag-1", "Published on top of the revision read")
        XCTAssertEqual(sut.uiState.document.revision?.token, "etag-published")
        XCTAssertFalse(sut.uiState.hasUnpublishedChanges)
        XCTAssertEqual(analytics.taps(of: .publish).count, 1)
        let publish = try XCTUnwrap(analytics.actions(of: .publishGrowthFlags).first)
        XCTAssertEqual(publish.parameters, [
            "action_name": .string("publish_growth_flags"),
            "screen_name": .string("growth_flags"),
            "result": .string("success"),
            "count": .int(1),
            "condition_count": .int(2),
            "kind": .string("firebase")
        ], "Counts only, never keys or values")
        let cached = try await repository.document(for: project)
        XCTAssertEqual(cached.flags.map(\.key), ["limit"])
    }

    func testFailedPublishKeepsTheEditsAndSaysSo() async throws {
        let project = F.project()
        adapter.documents = [project.id: .success(F.document(project: project))]
        adapter.publishResult = .failure(APIProviderFirebase.Error.requestFailure(412, nil, nil))
        let sut = flags(project: project)
        await sut.load()
        sut.deleteFlag(key: "banner")

        await sut.publish()

        XCTAssertTrue(sut.uiState.hasUnpublishedChanges)
        XCTAssertEqual(sut.uiState.document.flags.map(\.key), ["limit"])
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Failed to publish"))
        XCTAssertEqual(analytics.results(of: .publishGrowthFlags), [.failure])
    }

    func testFlagsOfAGoogleSignInWithoutTheScopeAskFirst() async {
        let account = GoogleSignInFirebaseFixtures.account()
        GoogleSignInFirebaseFixtures.storeCredentials(for: account, in: keychain)
        let project = F.project(accountId: account.id)
        let sut = flags(project: project, account: account, googleAuth: GoogleSignInFirebaseFixtures.auth())

        await sut.load()

        XCTAssertEqual(sut.uiState.googleAccessPrompt?.reason, .permissionNeeded(.remoteConfig))
        XCTAssertTrue(adapter.calls.isEmpty, "No request for a certain 403")
    }

    func testFlagFavoritesAreAnnotations() async throws {
        let project = F.project()
        adapter.documents = [project.id: .success(F.document(project: project))]
        let sut = flags(project: project)
        await sut.load()
        let limit = try XCTUnwrap(sut.uiState.document.flag(key: "limit"))

        await sut.toggleFavorite(limit)

        XCTAssertEqual(sut.uiState.filteredFlags.map(\.key), ["limit", "banner"], "Favorites first")
        XCTAssertEqual(analytics.actions(of: .toggleFavorite).first?.parameters["screen_name"], .string("growth_flags"))
        let reloaded = flags(project: project)
        await reloaded.load()
        XCTAssertEqual(reloaded.uiState.favoriteFlagIds, [limit.id])
    }

    func testFlagSearchMatchesKeyValueAndDescription() async {
        let project = F.project()
        adapter.documents = [project.id: .success(F.document(project: project))]
        let sut = flags(project: project)
        await sut.load()

        sut.uiState.searchQuery = "banner"
        XCTAssertEqual(sut.uiState.filteredFlags.map(\.key), ["banner"])
        sut.uiState.searchQuery = "5"
        XCTAssertEqual(sut.uiState.filteredFlags.map(\.key), ["limit"])
    }

    // MARK: - Audiences

    func testAudienceEditsArePublishedTogether() async throws {
        let project = F.project()
        adapter.documents = [project.id: .success(F.document(project: project))]
        let sut = flags(project: project, screen: .growthAudiences)
        await sut.load()
        var new = sut.uiState.newAudience
        new.name = "android"
        new.summary = "device.os == 'android'"

        sut.saveAudience(new, replacing: nil)
        sut.moveAudiences(from: IndexSet(integer: 2), to: 0)
        sut.duplicateAudience(id: sut.uiState.document.audiences[1].id)
        sut.deleteAudience(id: sut.uiState.document.audiences.first { $0.name == "beta" }?.id ?? "")
        await sut.publish()

        let sent = try XCTUnwrap(adapter.published.first)
        XCTAssertEqual(sent.audiences.map(\.name), ["android", "ios", "ios_copy"])
        XCTAssertTrue(sent.flag(key: "banner")?.rules.isEmpty ?? false, "beta's values went with it")
        XCTAssertEqual(analytics.actions(of: .publishGrowthFlags).first?.parameters["screen_name"], .string("growth_audiences"))
    }

    // MARK: - Flag form

    private func editor(flag: GrowthFlag? = nil, isNew: Bool = false) -> GrowthFlagEditViewModel {
        let document = F.document()
        let state = GrowthFlagsUiState(project: F.project(), account: F.account(), traits: .firebase)
        return GrowthFlagEditViewModel(
            flag: flag ?? state.newFlag,
            isNew: isNew || flag == nil,
            traits: .firebase,
            audiences: document.audiences,
            takenKeys: Set(document.flags.map(\.key))
        )
    }

    func testNewFlagNeedsAFreeKey() {
        let sut = editor()

        XCTAssertFalse(sut.uiState.isValid)
        sut.uiState.key = "banner"
        XCTAssertTrue(sut.uiState.isKeyTaken)
        XCTAssertNil(sut.makeFlag())
        sut.uiState.key = "  fresh  "
        XCTAssertTrue(sut.uiState.isValid)
        XCTAssertEqual(sut.makeFlag()?.key, "fresh")
    }

    func testEditedFlagKeepsItsOwnKeyFree() throws {
        let banner = try XCTUnwrap(F.document().flag(key: "banner"))

        let sut = editor(flag: banner)

        XCTAssertTrue(sut.uiState.isValid)
        XCTAssertEqual(sut.uiState.values.map(\.audienceName), ["beta"])
        XCTAssertEqual(sut.uiState.availableAudiences.map(\.name), ["ios"])
    }

    func testFormBuildsValuesAndRulesInEvaluationOrder() throws {
        let banner = try XCTUnwrap(F.document().flag(key: "banner"))
        let sut = editor(flag: banner)
        let ios = try XCTUnwrap(sut.uiState.availableAudiences.first)

        sut.addValue(for: ios)
        sut.uiState.values[0].text = "false"
        sut.uiState.usesInAppDefault = true

        let flag = try XCTUnwrap(sut.makeFlag())
        XCTAssertEqual(flag.variants.map(\.key), ["ios", "beta"])
        XCTAssertEqual(flag.variants.map(\.value), [.bool(false), .bool(true)])
        XCTAssertEqual(flag.rules.map(\.audienceId), [ios.id, "acc.demo.beta"])
        XCTAssertNil(flag.defaultValue)
        XCTAssertTrue(flag.usesInAppDefault)
    }

    func testFormRetypesValues() throws {
        let sut = editor()
        sut.uiState.key = "count"
        sut.uiState.valueType = .number
        sut.uiState.defaultText = "42"

        XCTAssertEqual(try XCTUnwrap(sut.makeFlag()).defaultValue, .number(42))
    }

    func testRemovingAValueDropsItsRule() throws {
        let banner = try XCTUnwrap(F.document().flag(key: "banner"))
        let sut = editor(flag: banner)

        sut.removeValues(at: IndexSet(integer: 0))

        let flag = try XCTUnwrap(sut.makeFlag())
        XCTAssertTrue(flag.variants.isEmpty)
        XCTAssertTrue(flag.rules.isEmpty)
    }

    // MARK: - Flag detail

    func testDetailListsAudienceValuesInOrder() throws {
        var document = F.document()
        var banner = try XCTUnwrap(document.flag(key: "banner"))
        banner.variants.append(FlagVariant(key: "orphan", name: nil, value: nil))
        document.upsertFlag(banner)

        let model = GrowthFlagDetailModel(flag: try XCTUnwrap(document.flag(key: "banner")), document: document)

        XCTAssertEqual(model.defaultValue, "false")
        XCTAssertEqual(model.rows.map(\.audienceName), ["beta", "orphan"])
        XCTAssertEqual(model.rows[0].audienceSummary, "percent <= 10")
        XCTAssertEqual(model.rows[1].value, String(localized: "(in-app default)"))
        XCTAssertEqual(GrowthFlagDetailModel(flag: try XCTUnwrap(document.flag(key: "limit")), document: document).group, "Limits")
    }

    // MARK: - Audience form

    func testAudienceFormValidatesAndBuilds() throws {
        let document = F.document()
        let beta = try XCTUnwrap(document.audiences.last)
        let sut = GrowthAudienceEditViewModel(audience: beta, isNew: false, takenNames: Set(document.audiences.map(\.name)), targetingFlagCount: 1)

        XCTAssertTrue(sut.uiState.isValid, "Its own name is free")
        XCTAssertTrue(sut.uiState.showsFirebaseSection)
        sut.uiState.name = "ios"
        XCTAssertTrue(sut.uiState.isNameTaken)
        XCTAssertNil(sut.makeAudience())

        sut.uiState.name = "testers"
        sut.uiState.summary = "percent <= 20"
        sut.uiState.firebaseTagColor = "PINK"
        sut.uiState.description = ""
        let audience = try XCTUnwrap(sut.makeAudience())
        XCTAssertEqual(audience.name, "testers")
        XCTAssertNil(audience.description)
        XCTAssertEqual(audience.details, .firebase(expression: "percent <= 20", tagColor: "PINK"))
    }

    // MARK: - Metrics

    private func metrics(project: GrowthProject = F.project(), noAdapter: Bool = false) -> GrowthMetricsViewModel {
        GrowthMetricsViewModel(
            project: project,
            account: F.account(),
            storage: storage,
            keychain: keychain,
            analytics: analytics,
            googleAuth: MockGoogleAuthService(),
            adapterFactory: MockGrowthAdapterFactory(adapter: noAdapter ? nil : adapter)
        )
    }

    func testMetricsShowTheLatestValuesAndCacheThem() async throws {
        let project = F.project()
        adapter.metricsResults = [project.id: .success([F.series(project: project, interval: .day, values: [10, 12]),
                                                         F.series(project: project, interval: .week, values: [40, 41])])]
        let sut = metrics(project: project)

        await sut.load()

        XCTAssertEqual(sut.uiState.latestActiveUsers(.day), 12)
        XCTAssertEqual(sut.uiState.latestActiveUsers(.week), 41)
        XCTAssertEqual(sut.uiState.latestActiveUsers(.month), 0)
        let cached = try await repository.metrics(for: project)
        XCTAssertEqual(cached.count, 2)
    }

    func testMetricsWithoutPropertyExplainIt() async {
        let project = F.project()
        adapter.metricsResults = [project.id: .failure(GrowthAdapterError.noMetricsSource)]
        let sut = metrics(project: project)

        await sut.refresh()

        XCTAssertEqual(sut.uiState.error, String(localized: "No Google Analytics property linked to this project."))
        XCTAssertEqual(analytics.actions(of: .refresh), [.action(.refresh, on: .growthMetrics, result: .failure)])
    }

    func testMetricsPermissionDeniedOffersTheProjectsIAM() async throws {
        let project = F.project()
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(FirebaseAccessRequestTests.permissionDeniedJSON.utf8))
        adapter.metricsResults = [project.id: .failure(APIProviderFirebase.Error.requestFailure(403, response, nil))]
        let sut = metrics(project: project)

        await sut.load()

        let request = try XCTUnwrap(sut.uiState.accessRequest)
        XCTAssertEqual(request.projectId, "demo")
        XCTAssertEqual(request.consoleLink.url.absoluteString, "https://console.cloud.google.com/iam-admin/iam?project=demo")
        XCTAssertEqual(sut.uiState.error, request.screenMessage)
        XCTAssertNil(sut.uiState.apiActivationURL)
    }

    func testMetricsServiceDisabledKeepsTheActivationLink() async throws {
        let project = F.project()
        let response = try JSONDecoder().decode(ErrorResponse.self, from: Data(ScriptedFirebaseExecutor.serviceDisabledJSON.utf8))
        adapter.metricsResults = [project.id: .failure(APIProviderFirebase.Error.requestFailure(403, response, nil))]
        let sut = metrics(project: project)

        await sut.load()

        XCTAssertNil(sut.uiState.accessRequest)
        XCTAssertEqual(sut.uiState.apiActivationURL, response.activationURL)
    }

    func testCachedMetricsStayWhenOffline() async throws {
        let project = F.project()
        try await repository.saveMetrics([F.series(project: project)], projectId: project.id, scope: GrowthScope(account: F.account()))
        adapter.metricsResults = [project.id: .failure(URLError(.notConnectedToInternet))]
        let sut = metrics(project: project)

        await sut.load()

        XCTAssertTrue(sut.uiState.hasPoints)
        XCTAssertNil(sut.uiState.error)
        XCTAssertNotNil(sut.uiState.toastMessage)
    }

    // MARK: - Flag gate

    func testFlagOffKeepsTheFirebaseScreens() {
        XCTAssertEqual(GrowthScreens.variant(.testing(accountCategories: false)), .firebase)
        XCTAssertEqual(GrowthScreens.variant(.testing(accountCategories: true)), .growth)
    }

    func testFlagIsOffByDefault() {
        XCTAssertFalse(FeatureFlag.accountCategories.defaultValue)
        let suite = "GrowthGate.\(UUID().uuidString)"
        let flags = FeatureFlags(defaults: UserDefaults(suiteName: suite) ?? .standard, remoteValues: StubRemoteFeatureValues())
        XCTAssertEqual(GrowthScreens.variant(flags), .firebase)
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: - Firebase bridges

    func testGrowthProjectBridgesToTheFirebaseModules() throws {
        let firebase = try XCTUnwrap(FirebaseProjectModel(growth: F.project("alpha")))

        XCTAssertEqual(firebase.projectId, "alpha")
        XCTAssertEqual(firebase.storageBucket, "alpha.appspot.com")
        XCTAssertEqual(GrowthProject(firebase: firebase, accountId: "acc").id, "acc.alpha")
    }
}
