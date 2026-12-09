import XCTest
@testable import StackConnect

final class ProjectLinkResolverTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var sut: ProjectLinkResolver!

    private let asc = AccountModel(id: "asc", name: "Acme Inc.", providerType: .apple)
    private let play = AccountModel(id: "play", name: "Acme Play", providerType: .googlePlay)
    private let firebase = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        sut = ProjectLinkResolver(storage: storage)
    }

    override func tearDown() async throws {
        sut = nil
        storage = nil
        try await super.tearDown()
    }

    private func resolveOne(_ item: LinkedItemRef, firebase catalog: FirebaseCatalog = .empty) async throws -> ProjectLinkInfo {
        let infos = await sut.resolve([ProjectLink(item: item)], firebase: catalog)
        return try XCTUnwrap(infos.first)
    }

    // MARK: - App Store

    func testAvailableAppStoreAppShowsNameIconStatusAndAccount() async throws {
        try await ProjectTestFixtures.seed(asc, in: storage)
        try await ProjectTestFixtures.seedApp(
            id: "1", name: "Stack", account: asc, state: .readyForSale, version: "2.4.0",
            iconUrl: "https://example.com/icon.png", in: storage
        )

        let info = try await resolveOne(.appStoreApp(accountId: "asc", appId: "1"))

        XCTAssertTrue(info.isAvailable)
        XCTAssertEqual(info.title, "Stack")
        XCTAssertEqual(info.subtitle, "App Store Connect · Acme Inc.")
        XCTAssertEqual(info.iconURL, URL(string: "https://example.com/icon.png"))
        XCTAssertEqual(info.status?.text, "2.4.0 · \(AppStoreState.readyForSale.displayName)")
        XCTAssertEqual(info.status?.color, .green)
        XCTAssertEqual(info.service, .appStore)
    }

    func testAppStoreAppGoneIsUnavailable() async throws {
        try await ProjectTestFixtures.seed(asc, in: storage)

        let info = try await resolveOne(.appStoreApp(accountId: "asc", appId: "missing"))

        XCTAssertFalse(info.isAvailable)
        XCTAssertEqual(info.unavailability, .itemRemoved)
        XCTAssertEqual(info.title, "missing", "Shows the stored id")
    }

    func testAccountGoneIsUnavailable() async throws {
        // The app is still cached but its account is gone.
        try await ProjectTestFixtures.seedApp(id: "1", name: "Stack", account: asc, in: storage)

        let info = try await resolveOne(.appStoreApp(accountId: "asc", appId: "1"))

        XCTAssertEqual(info.unavailability, .accountRemoved)
        XCTAssertEqual(info.subtitle, "App Store Connect")
    }

    func testNicknameWinsOverTheItemName() async throws {
        try await ProjectTestFixtures.seed(asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "1", name: "Stack", account: asc, in: storage)

        let infos = await sut.resolve([ProjectLink(item: .appStoreApp(accountId: "asc", appId: "1"), nickname: "Clínica Vida")], firebase: .empty)

        XCTAssertEqual(infos.first?.title, "Clínica Vida")
    }

    // MARK: - Google Play

    func testGooglePlayAppAvailableAndGone() async throws {
        try await ProjectTestFixtures.seed(play, in: storage)
        try await ProjectTestFixtures.seedPlayApps([ProjectTestFixtures.playApp("com.acme", title: "Acme")], account: play, in: storage)

        let available = try await resolveOne(.googlePlayApp(accountId: "play", packageName: "com.acme"))
        let gone = try await resolveOne(.googlePlayApp(accountId: "play", packageName: "com.gone"))

        XCTAssertTrue(available.isAvailable)
        XCTAssertEqual(available.title, "Acme")
        XCTAssertEqual(available.subtitle, "Google Play · Acme Play")
        XCTAssertEqual(gone.unavailability, .itemRemoved)
    }

    // MARK: - Firebase

    func testFirebaseProjectOfflineShowsTheStoredIdAsAvailable() async throws {
        try await ProjectTestFixtures.seed(firebase, in: storage)

        let info = try await resolveOne(.firebaseProject(accountId: "fb", projectId: "acme-prod"))

        XCTAssertTrue(info.isAvailable)
        XCTAssertEqual(info.title, "acme-prod")
        XCTAssertEqual(info.subtitle, "Firebase · Acme Firebase")
    }

    func testFirebaseProjectNamedByTheLiveList() async throws {
        try await ProjectTestFixtures.seed(firebase, in: storage)
        var catalog = FirebaseCatalog()
        catalog.setLive([FirebaseCatalogProject(accountId: "fb", projectId: "acme-prod", displayName: "Acme Prod")], accountId: "fb")

        let named = try await resolveOne(.firebaseProject(accountId: "fb", projectId: "acme-prod"), firebase: catalog)
        let gone = try await resolveOne(.firebaseProject(accountId: "fb", projectId: "old"), firebase: catalog)

        XCTAssertEqual(named.title, "Acme Prod")
        XCTAssertTrue(named.isAvailable)
        XCTAssertEqual(gone.unavailability, .itemRemoved, "Missing from a live list: gone")
    }

    func testFirebaseProjectAndAppNamedByTheGrowthCache() async throws {
        try await ProjectTestFixtures.seed(firebase, in: storage)
        let project = GrowthProject(
            origin: RecordOrigin(accountId: "fb", provider: .firebase, externalId: "acme-prod"),
            name: "Acme Cached",
            apps: [GrowthApp(externalId: "1:2:ios:3", name: "Acme iOS", platform: .ios, identifier: "com.acme")]
        )
        try await GrowthRepository(storage: storage).saveProjects([project], scope: GrowthScope(account: firebase))

        let projectInfo = try await resolveOne(.firebaseProject(accountId: "fb", projectId: "acme-prod"))
        let appInfo = try await resolveOne(.firebaseApp(accountId: "fb", projectId: "acme-prod", appId: "1:2:ios:3"))

        XCTAssertEqual(projectInfo.title, "Acme Cached")
        XCTAssertEqual(appInfo.title, "Acme iOS")
    }

    func testFirebaseAccountGoneIsUnavailable() async throws {
        let info = try await resolveOne(.firebaseProject(accountId: "fb", projectId: "acme-prod"))

        XCTAssertEqual(info.unavailability, .accountRemoved)
    }

    // MARK: - Repositories and unknown links

    /// Repository links: `ProjectCodeHostTests`.
    func testARepositoryOfAnUnknownAccountIsUnavailable() async throws {
        let info = try await resolveOne(.repository(accountId: "gh", host: .github, path: "acme/app"))

        XCTAssertEqual(info.unavailability, .accountRemoved)
        XCTAssertEqual(info.title, "app")
        XCTAssertEqual(info.subtitle, "GitHub")
    }

    func testUnknownLinksAreLeftOut() async throws {
        let infos = await sut.resolve([ProjectLink(item: .unknown(raw: Data("{}".utf8)))], firebase: .empty)

        XCTAssertTrue(infos.isEmpty)
    }

    func testFirebaseAccountsOfTheLinks() async throws {
        try await ProjectTestFixtures.seed(firebase, in: storage)
        try await ProjectTestFixtures.seed(asc, in: storage)
        let links = [
            ProjectLink(item: .firebaseProject(accountId: "fb", projectId: "x")),
            ProjectLink(item: .appStoreApp(accountId: "asc", appId: "1")),
            ProjectLink(item: .firebaseProject(accountId: "gone", projectId: "y"))
        ]

        let accounts = await sut.firebaseAccounts(in: links)

        XCTAssertEqual(accounts.map(\.id), ["fb"])
    }
}
