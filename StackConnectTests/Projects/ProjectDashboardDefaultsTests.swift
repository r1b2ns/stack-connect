import XCTest
@testable import StackConnect

/// The dashboard a new project starts with, and the 2-column grid's rows.
final class ProjectDashboardDefaultsTests: XCTestCase {

    private let iosApp = LinkedItemRef.appStoreApp(accountId: "asc", appId: "1")
    private let playApp = LinkedItemRef.googlePlayApp(accountId: "play", packageName: "com.acme")
    private let firebaseProject = LinkedItemRef.firebaseProject(accountId: "fb", projectId: "acme")
    private let firebaseApp = LinkedItemRef.firebaseApp(accountId: "fb", projectId: "acme", appId: "1:ios")

    private func kinds(_ items: [LinkedItemRef]) -> [HomeWidgetKind] {
        ProjectDashboardDefaults.configurations(for: items).map(\.kind)
    }

    // MARK: - Defaults

    func testStoreAppsGetTheReleaseAndReviewWidgets() {
        let widgets = ProjectDashboardDefaults.configurations(for: [iosApp, iosApp])

        XCTAssertEqual(widgets.map(\.kind), [.inReview, .awaitingRelease, .recentReviews])
        XCTAssertEqual(widgets.map(\.size), [.compact, .compact, .expanded])
        XCTAssertTrue(widgets.allSatisfy { $0.firebaseProject == nil })
        XCTAssertEqual(Set(widgets.map(\.id)).count, 3, "Each widget has its own id")
    }

    func testAGooglePlayAppAloneIsAStoreAppToo() {
        XCTAssertEqual(kinds([playApp]), [.inReview, .awaitingRelease, .recentReviews])
    }

    func testAFirebaseProjectGetsStabilityUnpinned() {
        let widgets = ProjectDashboardDefaults.configurations(for: [firebaseProject])

        XCTAssertEqual(widgets.map(\.kind), [.firebaseStability])
        XCTAssertNil(widgets.first?.firebaseProject, "Shows the project's Firebase project without a pin")
        XCTAssertEqual(widgets.first?.size, .expanded)
    }

    func testAFirebaseAppCountsAsFirebase() {
        XCTAssertEqual(kinds([firebaseApp]), [.firebaseStability])
    }

    func testStoresAndFirebaseTogether() {
        XCTAssertEqual(kinds([firebaseProject, iosApp]), [.inReview, .awaitingRelease, .recentReviews, .firebaseStability])
    }

    func testAppsOnBothStoresStartWithCurrentRelease() {
        let widgets = ProjectDashboardDefaults.configurations(for: [firebaseProject, playApp, iosApp])
        XCTAssertEqual(widgets.map(\.kind), [.currentRelease, .inReview, .awaitingRelease, .recentReviews, .firebaseStability])
        XCTAssertEqual(widgets.first?.size, .expanded)
    }

    func testThreeStoreAppsAddProjectApps() {
        let otherIOS = LinkedItemRef.appStoreApp(accountId: "asc", appId: "2")
        let thirdIOS = LinkedItemRef.appStoreApp(accountId: "asc", appId: "3")
        XCTAssertEqual(kinds([iosApp, otherIOS]), [.inReview, .awaitingRelease, .recentReviews], "Two apps: no white-label overview")
        XCTAssertEqual(kinds([iosApp, otherIOS, iosApp]), [.inReview, .awaitingRelease, .recentReviews], "The same app twice counts once")
        XCTAssertEqual(kinds([iosApp, otherIOS, thirdIOS]), [.inReview, .awaitingRelease, .recentReviews, .projectApps])
        XCTAssertEqual(kinds([iosApp, otherIOS, playApp]), [.currentRelease, .inReview, .awaitingRelease, .recentReviews, .projectApps])
        XCTAssertEqual(ProjectDashboardDefaults.configurations(for: [iosApp, otherIOS, thirdIOS]).last?.size, .expanded)
    }

    func testNothingToFeedGivesAnEmptyDashboard() {
        XCTAssertTrue(kinds([]).isEmpty)
        XCTAssertTrue(kinds([.unknown(raw: Data("{}".utf8))]).isEmpty)
    }

    /// Every default kind can be fed by the project it was made for.
    func testDefaultsOnlyUseKindsTheProjectCanFeed() {
        let otherIOS = LinkedItemRef.appStoreApp(accountId: "asc", appId: "2")
        for items in [[iosApp], [playApp], [firebaseProject], [iosApp, firebaseApp], [iosApp, playApp, otherIOS, firebaseApp]] {
            let scope = WidgetScope.project(ProjectScope(projectId: UUID(), items: Set(items)))
            XCTAssertTrue(kinds(items).allSatisfy(scope.canFeed), "\(items)")
        }
    }

    // MARK: - Layout (two columns: regular width)

    func testCompactWidgetsPairUpAndExpandedOnesTakeARow() {
        XCTAssertEqual(ProjectDashboardLayout.rows(for: [.compact, .compact, .expanded], columns: 2), [[0, 1], [2]])
        XCTAssertEqual(ProjectDashboardLayout.rows(for: [.compact, .compact, .compact], columns: 2), [[0, 1], [2]])
        XCTAssertEqual(ProjectDashboardLayout.rows(for: [.expanded, .expanded], columns: 2), [[0], [1]])
    }

    func testACompactWidgetBeforeAnExpandedOneStaysAloneInOrder() {
        XCTAssertEqual(ProjectDashboardLayout.rows(for: [.compact, .expanded, .compact, .compact], columns: 2), [[0], [1], [2, 3]])
    }

    func testAnEmptyDashboardHasNoRows() {
        XCTAssertTrue(ProjectDashboardLayout.rows(for: [], columns: 2).isEmpty)
        XCTAssertTrue(ProjectDashboardLayout.rows(for: [], columns: 1).isEmpty)
    }

    // MARK: - Layout (one column: compact width)

    /// Regression: on iPhone two compact widgets shared a row at half width,
    /// wrapping their titles syllable by syllable. One column puts each alone.
    func testOneColumnPutsEveryCompactWidgetAloneInItsRow() {
        XCTAssertEqual(ProjectDashboardLayout.rows(for: [.compact, .compact], columns: 1), [[0], [1]])
        XCTAssertEqual(ProjectDashboardLayout.rows(for: [.compact, .compact, .compact], columns: 1), [[0], [1], [2]])
    }

    func testOneColumnKeepsTheOrderOfMixedSizes() {
        XCTAssertEqual(ProjectDashboardLayout.rows(for: [.expanded, .compact, .compact, .expanded, .compact], columns: 1),
                       [[0], [1], [2], [3], [4]])
    }

    func testOnlyARegularWidthGetsTwoColumns() {
        XCTAssertEqual(ProjectDashboardLayout.columns(isRegularWidth: true), 2)
        XCTAssertEqual(ProjectDashboardLayout.columns(isRegularWidth: false), 1)
    }
}
