import XCTest
@testable import StackConnect

final class ProjectStoreTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var center: NotificationCenter!
    private var sut: ProjectStore!

    private let iosApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "1")
    private let iosApp2 = LinkedItemRef.appStoreApp(accountId: "asc", appId: "2")
    private let playApp = LinkedItemRef.googlePlayApp(accountId: "play", packageName: "com.acme")
    private let firebase = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "acme-prod")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        center = NotificationCenter()
        sut = ProjectStore(storage: storage, notificationCenter: center)
    }

    override func tearDown() async throws {
        sut = nil
        center = nil
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Create

    func testCreateSavesUnderItsStorageIdWithTrimmedNameAndDedupedLinks() async throws {
        let project = try await sut.create(name: "  Stack  ", color: .green, items: [iosApp, playApp, iosApp])

        let stored = try await storage.fetch(ProjectModel.self, id: "project.\(project.id.uuidString)")
        XCTAssertEqual(stored, project)
        XCTAssertEqual(project.name, "Stack")
        XCTAssertEqual(project.colorKey, .green)
        XCTAssertEqual(project.icon, .initials)
        XCTAssertEqual(project.links.map(\.item), [iosApp, playApp])
        XCTAssertTrue(project.dashboard.isEmpty)
    }

    func testCreateAppendsToTheEndOfTheList() async throws {
        let first = try await sut.create(name: "A", color: .blue, items: [])
        let second = try await sut.create(name: "B", color: .blue, items: [])

        XCTAssertEqual(first.sortIndex, 0)
        XCTAssertEqual(second.sortIndex, 1)
        let names = try await sut.projects().map(\.name)
        XCTAssertEqual(names, ["A", "B"])
    }

    func testCreateWithAnEmptyNameThrows() async {
        do {
            try await sut.create(name: "   ", color: .blue, items: [])
            XCTFail("Expected emptyName")
        } catch {
            XCTAssertEqual(error as? ProjectStoreError, .emptyName)
        }
    }

    func testAWhiteLabelProjectHoldsManyAppsOfOneService() async throws {
        let apps = (1...12).map { LinkedItemRef.appStoreApp(accountId: "asc", appId: "\($0)") }

        let project = try await sut.create(name: "Clínicas", color: .teal, items: apps)

        XCTAssertEqual(project.links.count, 12)
    }

    // MARK: - Rename, color, delete

    func testRenameTrimsAndRejectsEmptyNames() async throws {
        let project = try await sut.create(name: "Old", color: .blue, items: [])

        try await sut.rename(id: project.id, to: " New ")
        let renamed = try await sut.project(id: project.id)
        XCTAssertEqual(renamed?.name, "New")

        do {
            try await sut.rename(id: project.id, to: "")
            XCTFail("Expected emptyName")
        } catch {
            XCTAssertEqual(error as? ProjectStoreError, .emptyName)
        }
    }

    func testSetColor() async throws {
        let project = try await sut.create(name: "P", color: .blue, items: [])

        try await sut.setColor(id: project.id, to: .purple)

        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.colorKey, .purple)
    }

    func testUpdatingAMissingProjectThrowsNotFound() async {
        do {
            try await sut.rename(id: UUID(), to: "X")
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? ProjectStoreError, .notFound)
        }
    }

    func testDelete() async throws {
        let project = try await sut.create(name: "P", color: .blue, items: [iosApp])

        try await sut.delete(id: project.id)

        let projects = try await sut.projects()
        XCTAssertTrue(projects.isEmpty)
    }

    // MARK: - Reorder

    func testReorderSavesTheNewOrder() async throws {
        let a = try await sut.create(name: "A", color: .blue, items: [])
        let b = try await sut.create(name: "B", color: .blue, items: [])
        let c = try await sut.create(name: "C", color: .blue, items: [])

        try await sut.reorder(ids: [c.id, a.id, b.id])

        let names = try await sut.projects().map(\.name)
        XCTAssertEqual(names, ["C", "A", "B"])
    }

    func testReorderKeepsProjectsMissingFromTheListAfterTheOthers() async throws {
        let a = try await sut.create(name: "A", color: .blue, items: [])
        _ = try await sut.create(name: "B", color: .blue, items: [])
        let c = try await sut.create(name: "C", color: .blue, items: [])

        try await sut.reorder(ids: [c.id, a.id])

        let projects = try await sut.projects()
        XCTAssertEqual(projects.map(\.name), ["C", "A", "B"])
        XCTAssertEqual(projects.map(\.sortIndex), [0, 1, 2])
    }

    // MARK: - Links

    func testAddLinksSkipsItemsAlreadyLinkedAndRepeats() async throws {
        let project = try await sut.create(name: "P", color: .blue, items: [iosApp])

        let added = try await sut.addLinks([iosApp, iosApp2, playApp, iosApp2], to: project.id)

        XCTAssertEqual(added.map(\.item), [iosApp2, playApp])
        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.links.map(\.item), [iosApp, iosApp2, playApp])
    }

    func testTheSameItemCanBeInSeveralProjects() async throws {
        let a = try await sut.create(name: "Cliente X", color: .blue, items: [iosApp])
        let b = try await sut.create(name: "All iOS apps", color: .blue, items: [iosApp, iosApp2])

        let storedA = try await sut.project(id: a.id)
        let storedB = try await sut.project(id: b.id)
        XCTAssertTrue(storedA?.contains(iosApp) == true)
        XCTAssertTrue(storedB?.contains(iosApp) == true)
    }

    func testRemoveLinkAlsoResetsAnIconPointingAtIt() async throws {
        var project = try await sut.create(name: "P", color: .blue, items: [iosApp, playApp])
        let removed = project.links[0]
        project.icon = .linkedApp(linkId: removed.id)
        try await storage.save(project, id: project.storageId)

        try await sut.removeLink(id: removed.id, from: project.id)

        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.links.map(\.item), [playApp])
        XCTAssertEqual(stored?.icon, .initials)
    }

    func testRemoveLinksOfAnAccountTouchesOnlyThatAccount() async throws {
        let a = try await sut.create(name: "A", color: .blue, items: [iosApp, playApp, iosApp2])
        let b = try await sut.create(name: "B", color: .blue, items: [firebase])
        let c = try await sut.create(name: "C", color: .blue, items: [iosApp])

        let removed = try await sut.removeLinks(ofAccount: "asc")

        XCTAssertEqual(removed, 3)
        let storedA = try await sut.project(id: a.id)
        let storedB = try await sut.project(id: b.id)
        let storedC = try await sut.project(id: c.id)
        XCTAssertEqual(storedA?.links.map(\.item), [playApp])
        XCTAssertEqual(storedB?.links.map(\.item), [firebase])
        XCTAssertEqual(storedC?.links, [], "An emptied project stays")
    }

    // MARK: - Unknown links

    func testUnknownLinksSurviveEditsThroughTheStore() async throws {
        let raw = try JSONSerialization.data(withJSONObject: ["type": "futureThing", "accountId": "z", "x": "1"], options: [.sortedKeys])
        let unknown = try JSONDecoder().decode(LinkedItemRef.self, from: raw)
        let project = ProjectModel(name: "P", links: [ProjectLink(item: unknown), ProjectLink(item: iosApp)])
        try await storage.save(project, id: project.storageId)

        try await sut.rename(id: project.id, to: "Renamed")
        try await sut.addLinks([playApp], to: project.id)

        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.links.count, 3)
        guard case .unknown(let storedRaw)? = stored?.links.first?.item else { return XCTFail("Unknown link lost") }
        let object = try JSONSerialization.jsonObject(with: storedRaw) as? [String: String]
        XCTAssertEqual(object, ["type": "futureThing", "accountId": "z", "x": "1"])
    }

    // MARK: - Dashboard

    func testCreateSavesTheGivenDashboard() async throws {
        let dashboard = [HomeWidgetConfiguration(kind: .inReview, size: .compact), HomeWidgetConfiguration(kind: .recentReviews)]

        let project = try await sut.create(name: "P", color: .blue, items: [iosApp], dashboard: dashboard)

        let stored = try await sut.project(id: project.id)
        XCTAssertEqual(stored?.dashboard, dashboard)
    }

    func testSetDashboardSavesAndLoadsItInOrderWithSizesAndPins() async throws {
        let project = try await sut.create(name: "P", color: .blue, items: [iosApp, firebase])
        let pinned = HomeWidgetFirebaseTarget(accountId: "fb", projectId: "acme-prod", displayName: "Acme")
        let dashboard = [
            HomeWidgetConfiguration(kind: .firebaseStability, size: .compact, firebaseProject: pinned),
            HomeWidgetConfiguration(kind: .inReview, size: .expanded)
        ]

        try await sut.setDashboard(dashboard, for: project.id)

        let reloaded = try await ProjectStore(storage: storage, notificationCenter: center).project(id: project.id)
        XCTAssertEqual(reloaded?.dashboard, dashboard)
        XCTAssertEqual(reloaded?.links, project.links, "Links untouched")
    }

    func testSetDashboardOfAMissingProjectThrows() async {
        do {
            try await sut.setDashboard([], for: UUID())
            XCTFail("Expected notFound")
        } catch {
            XCTAssertEqual(error as? ProjectStoreError, .notFound)
        }
    }

    // MARK: - Notification

    func testWritesPostProjectsDidChange() async throws {
        let posted = expectation(forNotification: .projectsDidChange, object: nil, notificationCenter: center)

        try await sut.create(name: "P", color: .blue, items: [])

        await fulfillment(of: [posted], timeout: 1)
    }
}
