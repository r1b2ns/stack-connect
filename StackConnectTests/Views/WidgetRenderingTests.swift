import XCTest
import SwiftUI
import WidgetKit
import StackCore

/// Renders the home-screen widgets (the extension's layouts, compiled into the
/// tests) from the snapshot in the App Group, to compare them with the
/// prototype. Not a snapshot test: nothing is asserted against a baseline.
///
/// Runs only when `TEST_RUNNER_STACK_RENDER_WIDGETS_DIR` names an output folder
/// (xcodebuild passes it to the tests as `STACK_RENDER_WIDGETS_DIR`), e.g.
/// after launching the app with `-StackFakeData YES -StackFakeDataWidgets YES`.
@MainActor
final class WidgetRenderingTests: XCTestCase {

    func testRenderHomeScreenWidgets() throws {
        guard let path = ProcessInfo.processInfo.environment["STACK_RENDER_WIDGETS_DIR"] else {
            throw XCTSkip("Set TEST_RUNNER_STACK_RENDER_WIDGETS_DIR to render the widgets.")
        }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let snapshot = WidgetDataLoader.load()
        let dashboard = snapshot.dashboard

        // iPhone 17 Pro Max widget sizes (points).
        let medium = CGSize(width: 364, height: 170)
        let large = CGSize(width: 364, height: 382)
        let renders: [(String, WidgetFamily, CGSize, AnyView)] = [
            ("in-review-medium", .systemMedium, medium, AnyView(WidgetAppListView(
                family: .systemMedium, title: "In Review", tint: WidgetTint.inReview, rows: dashboard.inReview,
                totalCount: dashboard.inReviewCount, emptyText: "No apps in review", snapshot: snapshot))),
            ("in-review-large", .systemLarge, large, AnyView(WidgetAppListView(
                family: .systemLarge, title: "In Review", tint: WidgetTint.inReview, rows: dashboard.inReview,
                totalCount: dashboard.inReviewCount, emptyText: "No apps in review", snapshot: snapshot))),
            ("awaiting-release-large", .systemLarge, large, AnyView(WidgetAppListView(
                family: .systemLarge, title: "Awaiting Release", tint: WidgetTint.awaiting, rows: dashboard.awaitingRelease,
                totalCount: dashboard.awaitingReleaseCount, emptyText: "Nothing awaiting release", snapshot: snapshot))),
            ("awaiting-release-medium", .systemMedium, medium, AnyView(WidgetAppListView(
                family: .systemMedium, title: "Awaiting Release", tint: WidgetTint.awaiting, rows: dashboard.awaitingRelease,
                totalCount: dashboard.awaitingReleaseCount, emptyText: "Nothing awaiting release", snapshot: snapshot))),
            ("recent-reviews-medium", .systemMedium, medium, AnyView(RecentReviewsWidgetView(family: .systemMedium, snapshot: snapshot))),
            ("recent-reviews-large", .systemLarge, large, AnyView(RecentReviewsWidgetView(family: .systemLarge, snapshot: snapshot)))
        ]
        for (name, _, size, view) in renders {
            try render(view, size: size, to: output.appendingPathComponent("widget-\(name).png"))
        }
    }

    /// The overflow bug's case (3+ phased releases), from fixed rows rather
    /// than the App Group: the rows must fit whole with "+N more".
    func testRenderAwaitingReleaseWithPhasedReleases() throws {
        guard let path = ProcessInfo.processInfo.environment["STACK_RENDER_WIDGETS_DIR"] else {
            throw XCTSkip("Set TEST_RUNNER_STACK_RENDER_WIDGETS_DIR to render the widgets.")
        }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let names = ["Ledger Pocket", "Pulse Timer", "Trailhead Maps and Offline Trails", "Cosmo Notes",
                     "Harbor", "Fern Budget", "Quill", "Atlas"]
        let rows = names.enumerated().map { index, name in
            let rollout = index == 4
            return WidgetDashboardRow(
                id: "\(index)", name: name, iconUrl: nil, platform: rollout ? .android : .iOS,
                statusText: rollout ? "Production · Rolling out 20%" : "Ready for Sale",
                statusColor: rollout ? .blue : .green, versionText: "2.\(index).0",
                progress: rollout
                    ? .rollout(fraction: 0.2, halted: false, asOf: nil)
                    : .phased(day: index % 7 + 1, total: 7, paused: index == 2),
                deepLink: "stackconnect://app/a/\(index)")
        }
        let medium = CGSize(width: 364, height: 170)
        let large = CGSize(width: 364, height: 382)
        let cases: [(String, WidgetFamily, CGSize, [WidgetDashboardRow])] = [
            ("awaiting-release-medium-3-phased", .systemMedium, medium, Array(rows.prefix(3))),
            ("awaiting-release-medium-4-phased", .systemMedium, medium, Array(rows.prefix(4))),
            ("awaiting-release-medium-small-4-phased", .systemMedium, CGSize(width: 321, height: 148),
             Array(rows.prefix(4))),
            ("awaiting-release-large-3-phased", .systemLarge, large, Array(rows.prefix(3))),
            ("awaiting-release-medium-8-mixed", .systemMedium, medium, rows),
            ("awaiting-release-large-8-mixed", .systemLarge, large, rows)
        ]
        for (name, family, size, list) in cases {
            let snapshot = WidgetSnapshot(dashboard: WidgetDashboardSnapshot(
                generatedAt: .now, inReview: [], awaitingRelease: list, recentReviews: []))
            let view = WidgetAppListView(
                family: family, title: "Awaiting Release", tint: WidgetTint.awaiting, rows: list,
                totalCount: list.count, emptyText: "Nothing awaiting release", snapshot: snapshot,
                moreURL: URL(string: "stackconnect://home"))
            try render(AnyView(view), size: size, to: output.appendingPathComponent("widget-\(name).png"))
        }
    }

    /// The Firebase Analytics widgets (small and medium) of every project in
    /// the App Group snapshot (`-StackFakeData YES -StackFakeDataWidgets YES`
    /// lists Trailhead and Mosaic Notes), or the gallery sample without one.
    func testRenderFirebaseAnalyticsWidgets() throws {
        guard let path = ProcessInfo.processInfo.environment["STACK_RENDER_WIDGETS_DIR"] else {
            throw XCTSkip("Set TEST_RUNNER_STACK_RENDER_WIDGETS_DIR to render the widgets.")
        }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let snapshot = FirebaseAnalyticsWidgetDataLoader.load()
        let entities = FirebaseProjectEntityQuery.entities(in: snapshot)
        let states: [(String, FirebaseAnalyticsWidgetState)] = entities.isEmpty
            ? [("sample", .sample)]
            : entities.map { ($0.name.lowercased().replacingOccurrences(of: " ", with: "-"), .resolve(snapshot: snapshot, entity: $0)) }
        let small = CGSize(width: 170, height: 170)
        let medium = CGSize(width: 364, height: 170)
        for metric in FirebaseWidgetMetric.allCases {
            for (project, state) in states {
                for (family, size, suffix) in [(WidgetFamily.systemSmall, small, "small"), (.systemMedium, medium, "medium")] {
                    let view = FirebaseAnalyticsWidgetView(metric: metric, family: family, state: state)
                    try render(AnyView(view), size: size, to: output.appendingPathComponent("widget-firebase-\(metric)-\(project)-\(suffix).png"))
                }
            }
        }
    }

    /// Draws `view` as a home-screen widget card (16 pt content margins).
    private func render(_ view: AnyView, size: CGSize, to url: URL) throws {
        let card = view
            .padding(16)
            .frame(width: size.width, height: size.height)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22))
            .padding(20)
            .background(Color(red: 0.85, green: 0.86, blue: 0.89))
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        let data = try XCTUnwrap(renderer.uiImage?.pngData())
        try data.write(to: url)
    }
}
