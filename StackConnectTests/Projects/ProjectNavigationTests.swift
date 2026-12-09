import Combine
import SwiftUI
import XCTest
@testable import StackConnect

/// Records what a deep link asked the root on screen to do.
@MainActor
private final class RecordingNavigator: HomeRootNavigating {
    enum Call: Equatable {
        case home, allReviews, networkAudit, route(HomeRoute), account(String), project(UUID), projects
    }

    private(set) var calls: [Call] = []

    func showHome() { calls.append(.home) }
    func showAllReviews() { calls.append(.allReviews) }
    func showNetworkAudit() { calls.append(.networkAudit) }
    func show(_ route: HomeRoute) { calls.append(.route(route)) }
    func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) { calls.append(.account(account.id)) }
    func showProject(id: UUID) { calls.append(.project(id)) }
    func showProjects() { calls.append(.projects) }
}

/// Phase 6 navigation (plan `projects.md` §9): the `project` deep link, the
/// iPhone (Projects tab) and iPad (sidebar) paths, unknown ids, the flag, and
/// the split view sidebar's Projects section.
@MainActor
final class ProjectNavigationTests: XCTestCase {

    private let projectsOn = FeatureFlags.testing([.projects: true])
    private let projectsOff = FeatureFlags.testing([.projects: false])

    override func tearDown() async throws {
        ProjectsListNoticeRouter.shared.pending = nil
        try await super.tearDown()
    }

    // MARK: - Parsing

    func testProjectLinkRoundTripsThroughItsURL() throws {
        let id = UUID()
        let url = DeepLink.project(id: id).url

        XCTAssertEqual(url.absoluteString, "stackconnect://project/\(id.uuidString)")
        XCTAssertEqual(DeepLink(url: url), .project(id: id))
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: url), .project)
    }

    func testProjectLinkAcceptsTheWidgetSourceAndRejectsAnInvalidId() throws {
        let id = UUID()
        let marked = try XCTUnwrap(URL(string: "stackconnect://project/\(id.uuidString)?source=widget"))

        XCTAssertEqual(DeepLink(url: marked), .project(id: id))
        XCTAssertNil(DeepLink(url: try XCTUnwrap(URL(string: "stackconnect://project/not-a-uuid"))))
        XCTAssertNil(DeepLink(url: try XCTUnwrap(URL(string: "stackconnect://project"))))
    }

    // MARK: - Handler

    func testKnownProjectOpensItsHome() async throws {
        let storage = MockPersistentStorable()
        let project = ProjectModel(name: "Trailhead")
        try await storage.save(project, id: project.storageId)
        let navigator = RecordingNavigator()

        await HomeDeepLinkHandler(navigator: navigator, storage: storage, featureFlags: projectsOn).openProject(id: project.id)

        XCTAssertEqual(navigator.calls, [.project(project.id)])
        XCTAssertNil(ProjectsListNoticeRouter.shared.pending, "No notice for a project that exists")
    }

    func testUnknownProjectOpensTheListWithANotice() async {
        let navigator = RecordingNavigator()

        await HomeDeepLinkHandler(navigator: navigator, storage: MockPersistentStorable(), featureFlags: projectsOn).openProject(id: UUID())

        XCTAssertEqual(navigator.calls, [.projects])
        XCTAssertEqual(ProjectsListNoticeRouter.shared.consume(), .projectNotFound)
        XCTAssertNil(ProjectsListNoticeRouter.shared.pending, "Consumed once")
    }

    func testFlagOffIgnoresTheLinkAndOpensHome() async throws {
        let storage = MockPersistentStorable()
        let project = ProjectModel(name: "Trailhead")
        try await storage.save(project, id: project.storageId)
        let navigator = RecordingNavigator()

        HomeDeepLinkHandler(navigator: navigator, storage: storage, featureFlags: projectsOff).handle(DeepLink.project(id: project.id).url)

        XCTAssertEqual(navigator.calls, [.home])
    }

    // MARK: - iPhone

    func testCompactRootOpensTheProjectOnTheProjectsTab() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: projectsOn)
        let id = UUID()

        sut.showProject(id: id)

        XCTAssertEqual(sut.selection, .projects)
        XCTAssertEqual(sut.projectsCoordinator.path.count, 1, "The project over the list")
        XCTAssertTrue(sut.accountsCoordinator.path.isEmpty)

        sut.showProjects()
        XCTAssertEqual(sut.selection, .projects)
        XCTAssertTrue(sut.projectsCoordinator.path.isEmpty, "The list itself")
    }

    func testCompactRootWithoutTheProjectsTabOpensHome() {
        let sut = RootTabCoordinator(analytics: MockAnalyticsTracker(), featureFlags: projectsOff)

        sut.showProject(id: UUID())

        XCTAssertEqual(sut.selection, .accounts)
        XCTAssertTrue(sut.projectsCoordinator.path.isEmpty)
    }

    func testPlainHomeStackPushesTheProject() {
        let sut = HomeCoordinator()

        sut.showProject(id: UUID())
        XCTAssertEqual(sut.path.count, 1)

        sut.showProjects()
        XCTAssertTrue(sut.path.isEmpty, "No projects list on a plain stack: the Home")
    }

    // MARK: - iPad

    func testSplitRootSelectsTheProjectInTheSidebar() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.showNetworkAudit()
        let id = UUID()

        sut.showProject(id: id)

        XCTAssertEqual(sut.selection, .project(id: id))
        XCTAssertFalse(sut.selection.usesContentColumn, "A project's home uses the wide detail column")
        XCTAssertNil(sut.detailRoute)
        XCTAssertEqual(sut.columnVisibility, .automatic, "Leaving the full-width audit brings the columns back")

        sut.showProjects()
        XCTAssertEqual(sut.selection, .projects)
        XCTAssertTrue(sut.selection.usesContentColumn, "The list fills the middle column")
    }

    func testAProjectPickedInTheListOpensAsTheDetailRoot() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        sut.select(.projects, origin: .sidebar)
        let id = UUID()

        sut.contentCoordinator.navigateToProjects(.project(id: id))

        XCTAssertEqual(sut.detailRoute, .project(id: id))
        XCTAssertTrue(sut.contentCoordinator.path.isEmpty, "Not pushed in the middle column")
    }

    func testADeletedSelectedProjectFallsBackToTheList() {
        let sut = RootSplitCoordinator(analytics: MockAnalyticsTracker())
        let kept = UUID()
        let deleted = UUID()
        sut.showProject(id: deleted)

        sut.projectsDidReload(ids: [kept])
        XCTAssertEqual(sut.selection, .projects)

        sut.showProject(id: kept)
        sut.projectsDidReload(ids: [kept])
        XCTAssertEqual(sut.selection, .project(id: kept), "A project still there stays selected")
    }

    func testTheWizardOfTheSidebarSelectsTheNewProject() {
        let analytics = MockAnalyticsTracker()
        let sut = RootSplitCoordinator(analytics: analytics)
        let id = UUID()

        sut.presentProjectWizard()
        XCTAssertTrue(sut.isPresentingProjectWizard)
        sut.projectWizardDidFinish(createdId: nil)
        XCTAssertFalse(sut.isPresentingProjectWizard)
        XCTAssertEqual(sut.selection, .dashboard, "Cancelled: the selection stays")

        sut.presentProjectWizard()
        sut.projectWizardDidFinish(createdId: id)
        XCTAssertEqual(sut.selection, .project(id: id))
        XCTAssertEqual(analytics.trackedEvents.last?.parameters["destination"], .string("project"), "Never the project's id")
    }

    func testProjectSidebarItemsReportTheirKindOnly() {
        XCTAssertEqual(AnalyticsSidebarDestination(.projects), .projects)
        XCTAssertEqual(AnalyticsSidebarDestination(.project(id: UUID())), .project)
    }

    // MARK: - Sidebar

    func testSidebarListsTheProjectsInListOrderWithTheFlagOn() async throws {
        let first = ProjectModel(name: "Beta", colorKey: .green, sortIndex: 0)
        let second = ProjectModel(name: "Alpha", colorKey: .red, sortIndex: 1)
        let store = MockProjectStore(projects: [second, first])
        let sut = makeSidebar(flags: projectsOn, store: store)

        await sut.load()

        XCTAssertTrue(sut.uiState.showsProjects)
        XCTAssertEqual(sut.uiState.projects, [
            RootSidebarProject(id: first.id, name: "Beta", color: .green),
            RootSidebarProject(id: second.id, name: "Alpha", color: .red)
        ])
    }

    func testSidebarHasNoProjectsWithTheFlagOff() async {
        let store = MockProjectStore(projects: [ProjectModel(name: "Hidden")])
        let sut = makeSidebar(flags: projectsOff, store: store)

        await sut.load()

        XCTAssertFalse(sut.uiState.showsProjects)
        XCTAssertEqual(sut.uiState.projects, [])
    }

    func testSidebarReloadsItsProjectsWhenTheyChange() async throws {
        let center = NotificationCenter()
        let store = MockProjectStore()
        let sut = makeSidebar(flags: projectsOn, store: store, center: center)
        await sut.load()
        XCTAssertEqual(sut.uiState.projects, [])

        let created = ProjectModel(name: "New")
        await store.seed(created)
        center.post(name: .projectsDidChange, object: nil)

        let reloaded = expectation(description: "reloaded")
        Task {
            for _ in 0..<50 where sut.uiState.projects.isEmpty {
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            reloaded.fulfill()
        }
        await fulfillment(of: [reloaded], timeout: 3)
        XCTAssertEqual(sut.uiState.projects.map(\.id), [created.id])
    }

    private func makeSidebar(flags: FeatureFlags, store: MockProjectStore, center: NotificationCenter = NotificationCenter()) -> RootSidebarViewModel {
        RootSidebarViewModel(
            storage: MockPersistentStorable(),
            reloadTrigger: Empty<Void, Never>().eraseToAnyPublisher(),
            queueCounter: { _ in 0 },
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            statusProvider: nil,
            projectStore: store,
            notificationCenter: center
        )
    }
}
