import XCTest
@testable import StackConnect

/// The flags of plan `code-repositories-and-feed.md`: `codeDiscovery`,
/// `codeIssues` and `codeFeed`, remote reveals, OFF by default and only
/// effective with `codeBrowsing` ON.
final class CodeDiscoveryFlagTests: XCTestCase {

    private let flags: [(FeatureFlag, String, String)] = [
        (.codeDiscovery, "featureFlag.codeDiscovery", "code_discovery_enabled"),
        (.codeIssues, "featureFlag.codeIssues", "code_issues_enabled"),
        (.codeFeed, "featureFlag.codeFeed", "code_feed_enabled")
    ]

    func testTheFlagsAreRemoteAndOffByDefault() {
        for (flag, rawValue, remoteKey) in flags {
            XCTAssertFalse(flag.defaultValue, rawValue)
            XCTAssertEqual(flag.rawValue, rawValue)
            XCTAssertEqual(flag.remoteConfigKey, remoteKey)
            XCTAssertTrue(FeatureFlag.allCases.contains(flag), rawValue)
        }

        let defaults = FeatureFlags.testing([:])
        XCTAssertFalse(defaults.allowsCodeDiscovery)
        XCTAssertFalse(defaults.allowsCodeIssues)
        XCTAssertFalse(defaults.allowsCodeFeed)
    }

    func testEachFlagNeedsCodeBrowsing() {
        let withoutBrowsing = FeatureFlags.testing([.codeBrowsing: false, .codeDiscovery: true, .codeIssues: true, .codeFeed: true])
        XCTAssertFalse(withoutBrowsing.allowsCodeDiscovery)
        XCTAssertFalse(withoutBrowsing.allowsCodeIssues)
        XCTAssertFalse(withoutBrowsing.allowsCodeFeed)

        let browsingOnly = FeatureFlags.testing([.codeBrowsing: true])
        XCTAssertFalse(browsingOnly.allowsCodeDiscovery)
        XCTAssertFalse(browsingOnly.allowsCodeIssues)
        XCTAssertFalse(browsingOnly.allowsCodeFeed)
    }

    func testEachFlagIsIndependentOnTopOfBrowsing() {
        let discovery = FeatureFlags.testing([.codeBrowsing: true, .codeDiscovery: true])
        XCTAssertTrue(discovery.allowsCodeDiscovery)
        XCTAssertFalse(discovery.allowsCodeIssues)
        XCTAssertFalse(discovery.allowsCodeFeed)

        let issues = FeatureFlags.testing([.codeBrowsing: true, .codeIssues: true])
        XCTAssertFalse(issues.allowsCodeDiscovery)
        XCTAssertTrue(issues.allowsCodeIssues)
        XCTAssertFalse(issues.allowsCodeFeed)

        let feed = FeatureFlags.testing([.codeBrowsing: true, .codeFeed: true])
        XCTAssertFalse(feed.allowsCodeDiscovery)
        XCTAssertFalse(feed.allowsCodeIssues)
        XCTAssertTrue(feed.allowsCodeFeed)
    }

    func testRemoteValuesTurnThemOn() {
        let suite = "CodeDiscoveryFlagTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let remote = StubRemoteFeatureValues(values: [
            "code_browsing_enabled": true, "code_discovery_enabled": true, "code_issues_enabled": true, "code_feed_enabled": true
        ])

        let flags = FeatureFlags(defaults: defaults, remoteValues: remote)

        XCTAssertTrue(flags.allowsCodeDiscovery)
        XCTAssertTrue(flags.allowsCodeIssues)
        XCTAssertTrue(flags.allowsCodeFeed)
    }

    func testAStoredValueWinsOverTheRemoteOne() {
        let suite = "CodeDiscoveryFlagTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(false, forKey: FeatureFlag.codeFeed.rawValue)
        let remote = StubRemoteFeatureValues(values: ["code_browsing_enabled": true, "code_feed_enabled": true])

        XCTAssertFalse(FeatureFlags(defaults: defaults, remoteValues: remote).allowsCodeFeed)
    }
}
