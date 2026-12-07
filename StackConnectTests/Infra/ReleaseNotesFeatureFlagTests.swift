import XCTest
@testable import StackConnect

/// The What's New sheet (`release_notes`): a highlight with a `featureFlag`
/// shows only while that flag is ON. 2.6.0's email and password item is gated
/// by `appleIdSignIn` (plan `account-connection-conversion.md` §2.5.5).
final class ReleaseNotesFeatureFlagTests: XCTestCase {

    private func flags(appleIdSignIn: Bool) -> FeatureFlags {
        let suite = "ReleaseNotesFeatureFlagTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(appleIdSignIn, forKey: FeatureFlag.appleIdSignIn.rawValue)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues())
    }

    private let json = """
    {
      "version": "2.6.0",
      "title": "What's New",
      "highlights": [
        { "icon": "person.badge.key.fill", "color": "blue", "title": "Connect in About a Minute",
          "description": "Email and password.", "featureFlag": "appleIdSignIn" },
        { "icon": "magnifyingglass", "color": "teal", "title": "Search in Every List", "description": "Search." },
        { "icon": "questionmark", "color": "gray", "title": "Unknown", "description": "Gated by a flag that doesn't exist.",
          "featureFlag": "noSuchFlag" }
      ]
    }
    """

    func testDecodesTheOptionalFeatureFlag() throws {
        let notes = try ReleaseNotes.decode(from: json)

        XCTAssertEqual(notes.highlights.map(\.featureFlag), ["appleIdSignIn", nil, "noSuchFlag"])
    }

    func testFlagOnShowsTheGatedHighlight() throws {
        let notes = try ReleaseNotes.decode(from: json).visible(featureFlags: flags(appleIdSignIn: true))

        XCTAssertEqual(notes?.version, "2.6.0")
        XCTAssertEqual(notes?.highlights.map(\.title), ["Connect in About a Minute", "Search in Every List"])
    }

    func testFlagOffHidesTheGatedHighlight() throws {
        let notes = try ReleaseNotes.decode(from: json).visible(featureFlags: flags(appleIdSignIn: false))

        XCTAssertEqual(notes?.highlights.map(\.title), ["Search in Every List"])
    }

    func testAnUnknownFlagHidesItsHighlight() throws {
        let notes = try ReleaseNotes.decode(from: json).visible(featureFlags: flags(appleIdSignIn: true))

        XCTAssertFalse(notes?.highlights.contains { $0.title == "Unknown" } ?? true)
    }

    func testNoHighlightLeftMeansNoSheet() {
        let notes = ReleaseNotes(version: "2.6.0", title: nil, highlights: [
            .init(icon: "a", color: "blue", title: "Only", description: "Gated", featureFlag: "appleIdSignIn")
        ])

        XCTAssertNil(notes.visible(featureFlags: flags(appleIdSignIn: false)))
        XCTAssertNotNil(notes.visible(featureFlags: flags(appleIdSignIn: true)))
    }

    func testFlagCaseNamesResolve() {
        XCTAssertEqual(FeatureFlag(caseName: "appleIdSignIn"), .appleIdSignIn)
        XCTAssertNil(FeatureFlag(caseName: "featureFlag.appleIdSignIn"), "The case name, not the UserDefaults key")
        XCTAssertNil(FeatureFlag(caseName: "noSuchFlag"))
    }

    // MARK: - Bundled notes

    func testBundledNotesAreForTheCurrentVersionAndGateEmailAndPassword() throws {
        let notes = try XCTUnwrap(ReleaseNotes.load(), "ReleaseNotes.json in the app bundle")
        XCTAssertEqual(notes.version, ReleaseNotesPresenter.appVersion, "The notes describe the version that shows them")

        let gated = notes.highlights.filter { $0.featureFlag != nil }
        XCTAssertEqual(gated.map(\.featureFlag), ["appleIdSignIn"])
        let onTitles = try XCTUnwrap(notes.visible(featureFlags: flags(appleIdSignIn: true))).highlights.map(\.title)
        let offTitles = try XCTUnwrap(notes.visible(featureFlags: flags(appleIdSignIn: false))).highlights.map(\.title)
        XCTAssertEqual(onTitles.count, offTitles.count + 1)
        XCTAssertFalse(offTitles.joined().localizedCaseInsensitiveContains("password"))
        XCTAssertFalse(notes.highlights.map(\.description).joined().contains("iPhone"), "The app runs on iPad too")
    }

    func testEveryLocalizedNotesFileGatesTheSameHighlight() throws {
        let bundle = Bundle(for: AppDelegate.self)
        var checked = 0
        for localization in bundle.localizations where localization != "Base" {
            guard let url = bundle.url(forResource: "ReleaseNotes", withExtension: "json", subdirectory: nil, localization: localization) else { continue }
            let notes = try ReleaseNotes.decode(from: Data(contentsOf: url))
            XCTAssertEqual(notes.version, ReleaseNotesPresenter.appVersion, localization)
            XCTAssertEqual(notes.highlights.compactMap(\.featureFlag), ["appleIdSignIn"], localization)
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 14, "en plus the 13 translations")
    }
}
