import StackCore
import WidgetKit
import XCTest
@testable import StackConnect

/// The project home-screen widget follows the `projects` flag: the app
/// mirrors it to the extension, the gallery offers the widget only while ON,
/// and the snapshot refresher starts only when there's something to write or
/// an old snapshot to delete (never in the fake data mode with the flag OFF).
final class ProjectWidgetFlagTests: XCTestCase {

    func testTheProjectsFlagIsMirroredForTheExtension() throws {
        let suite = "ProjectWidgetFlagTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertFalse(SharedFeatureFlags.isProjectsEnabled(defaults: defaults), "OFF until the app wrote a value")
        SharedFeatureFlags.setProjectsEnabled(true, defaults: defaults)
        XCTAssertTrue(SharedFeatureFlags.isProjectsEnabled(defaults: defaults))
        SharedFeatureFlags.setProjectsEnabled(false, defaults: defaults)
        XCTAssertFalse(SharedFeatureFlags.isProjectsEnabled(defaults: defaults))
    }

    func testTheGalleryOffersTheWidgetOnlyWithTheFlagOn() {
        XCTAssertEqual(ProjectHomeScreenWidgetAvailability.families(projectsEnabled: true), [.systemSmall, .systemMedium])
        XCTAssertEqual(ProjectHomeScreenWidgetAvailability.families(projectsEnabled: false), [], "no family: not in the gallery")
    }

    func testTheRefresherStartsOnlyWhenItHasSomethingToDo() {
        XCTAssertTrue(ProjectWidgetSnapshotRefresher.shouldStart(projectsEnabled: true, isFakeDataMode: false, hasSnapshot: false))
        XCTAssertTrue(ProjectWidgetSnapshotRefresher.shouldStart(projectsEnabled: true, isFakeDataMode: true, hasSnapshot: false),
                      "fake data mode with the flag ON writes the demo projects")
        XCTAssertTrue(ProjectWidgetSnapshotRefresher.shouldStart(projectsEnabled: false, isFakeDataMode: false, hasSnapshot: true),
                      "OFF with an old snapshot: starts to delete it")
        XCTAssertFalse(ProjectWidgetSnapshotRefresher.shouldStart(projectsEnabled: false, isFakeDataMode: false, hasSnapshot: false))
        XCTAssertFalse(ProjectWidgetSnapshotRefresher.shouldStart(projectsEnabled: false, isFakeDataMode: true, hasSnapshot: true))
    }

    func testASnapshotFileIsDetected() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ProjectWidgetFlagTests.\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent(ProjectWidgetSnapshotStore.fileName)

        XCTAssertFalse(ProjectWidgetSnapshotStore.hasSnapshotFile(at: url))
        try Data("{}".utf8).write(to: url)
        XCTAssertTrue(ProjectWidgetSnapshotStore.hasSnapshotFile(at: url))
        XCTAssertFalse(ProjectWidgetSnapshotStore.hasSnapshotFile(at: nil))
    }
}
