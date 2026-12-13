import XCTest
@testable import StackConnect

/// The What's New sheet (`release_notes`): a highlight with a `featureFlag`
/// shows only while that flag is ON. 2.7.0 gates its four Push highlights
/// (live CI runs, code alerts, live app review, revenue alerts) with
/// `ciLiveActivity`; Bug
/// Fixes is never gated. The email and password item
/// (`appleIdSignIn`) was removed: public copy never explains the login method.
final class ReleaseNotesFeatureFlagTests: XCTestCase {

    /// The bundled 2.7.0 notes, in order, gate these flags.
    private let bundledGatedFlags = ["ciLiveActivity", "ciLiveActivity", "ciLiveActivity", "ciLiveActivity"]

    /// Every flag the bundled notes gate is pinned, so the result never depends
    /// on a build-configuration or Remote Config default.
    private func flags(appleIdSignIn: Bool, authenticator: Bool = false, githubAccounts: Bool = false,
                       ciLiveActivity: Bool = false) -> FeatureFlags {
        let suite = "ReleaseNotesFeatureFlagTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.set(appleIdSignIn, forKey: FeatureFlag.appleIdSignIn.rawValue)
        defaults.set(authenticator, forKey: FeatureFlag.authenticator.rawValue)
        defaults.set(githubAccounts, forKey: FeatureFlag.githubAccounts.rawValue)
        defaults.set(ciLiveActivity, forKey: FeatureFlag.ciLiveActivity.rawValue)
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
        XCTAssertEqual(FeatureFlag(caseName: "authenticator"), .authenticator)
        XCTAssertEqual(FeatureFlag(caseName: "githubAccounts"), .githubAccounts)
        XCTAssertEqual(FeatureFlag(caseName: "ciLiveActivity"), .ciLiveActivity)
        XCTAssertNil(FeatureFlag(caseName: "featureFlag.appleIdSignIn"), "The case name, not the UserDefaults key")
        XCTAssertNil(FeatureFlag(caseName: "noSuchFlag"))
    }

    // MARK: - Bundled notes

    func testBundledNotesAreForTheCurrentVersionAndGateTheirFlaggedHighlights() throws {
        let notes = try XCTUnwrap(ReleaseNotes.load(), "ReleaseNotes.json in the app bundle")
        XCTAssertEqual(notes.version, ReleaseNotesPresenter.appVersion, "The notes describe the version that shows them")

        let gated = notes.highlights.compactMap(\.featureFlag)
        XCTAssertEqual(gated, bundledGatedFlags)
        for flag in gated {
            XCTAssertNotNil(FeatureFlag(caseName: flag), "\(flag) must be a FeatureFlag case name, or its highlight never shows")
        }

        let allOn = try XCTUnwrap(notes.visible(featureFlags: flags(appleIdSignIn: true, authenticator: true, githubAccounts: true,
                                                                  ciLiveActivity: true)))
        XCTAssertEqual(allOn.highlights.count, notes.highlights.count, "Every highlight shows with its flag ON")

        let allOff = try XCTUnwrap(notes.visible(featureFlags: flags(appleIdSignIn: false)), "Ungated highlights keep the sheet")
        XCTAssertEqual(allOff.highlights.count, notes.highlights.count - gated.count)
        XCTAssertTrue(allOff.highlights.allSatisfy { $0.featureFlag == nil })

        XCTAssertFalse(notes.highlights.map(\.description).joined().contains("iPhone"), "The app runs on iPad too")
    }

    /// Regression: the What's New copy must not explain the login method
    /// (no App Store Connect email and password item), in any localization.
    func testNoBundledHighlightMentionsAppStoreOrTheLoginMethod() throws {
        let bundle = Bundle(for: AppDelegate.self)
        var checked = 0
        for localization in bundle.localizations where localization != "Base" {
            guard let url = bundle.url(forResource: "ReleaseNotes", withExtension: "json", subdirectory: nil, localization: localization) else { continue }
            let notes = try ReleaseNotes.decode(from: Data(contentsOf: url))
            // Brand name, identical in every language.
            var forbidden = ["App Store"]
            if localization == "en" {
                forbidden += ["password", "email", "e-mail"]
            }
            for highlight in notes.highlights {
                let text = highlight.title + " " + highlight.description
                for word in forbidden {
                    XCTAssertFalse(
                        text.localizedCaseInsensitiveContains(word),
                        "\(localization): \"\(highlight.title)\" mentions \"\(word)\""
                    )
                }
            }
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 14, "en plus the 13 translations")
    }

    func testEveryLocalizedNotesFileGatesTheSameFlagsInTheSameOrder() throws {
        let bundle = Bundle(for: AppDelegate.self)
        var checked = 0
        for localization in bundle.localizations where localization != "Base" {
            guard let url = bundle.url(forResource: "ReleaseNotes", withExtension: "json", subdirectory: nil, localization: localization) else { continue }
            let notes = try ReleaseNotes.decode(from: Data(contentsOf: url))
            XCTAssertEqual(notes.version, ReleaseNotesPresenter.appVersion, localization)
            XCTAssertEqual(notes.highlights.compactMap(\.featureFlag), bundledGatedFlags, localization)
            checked += 1
        }
        XCTAssertGreaterThanOrEqual(checked, 14, "en plus the 13 translations")
    }
}
