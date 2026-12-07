import XCTest
@testable import StackConnect

/// The single rule of what an account can't use because of how it is
/// connected (`AccountFeature`): an App Store Connect account added with email
/// and password (the Apple ID web session) has no Analytics Reports, no bundle
/// ID rename or delete, and no export. Every other connection keeps them all.
final class AccountFeatureTests: XCTestCase {

    private let session = AccountModel(name: "Session", providerType: .apple, authMethod: .appleIdSignIn)
    private let apiKey = AccountModel(name: "Key", providerType: .apple)

    func testAppleIdSessionSupportsNoneOfTheFeatures() {
        for feature in AccountFeature.allCases {
            XCTAssertFalse(session.supports(feature), "\(feature)")
            XCTAssertNotNil(session.unavailableReason(for: feature), "\(feature) says why")
        }
    }

    func testApiKeyAccountsSupportEveryFeature() {
        for feature in AccountFeature.allCases {
            XCTAssertTrue(apiKey.supports(feature), "\(feature)")
            XCTAssertNil(apiKey.unavailableReason(for: feature), "\(feature)")
        }
    }

    func testOtherProvidersAndMethodsAreNotLimitedByTheRule() {
        let others = [
            AccountModel(name: "Firebase", providerType: .firebase),
            AccountModel(name: "Play", providerType: .googlePlay),
            AccountModel(name: "Play Google", providerType: .googlePlay, authMethod: .googleSignIn),
            AccountModel(name: "Firebase Google", providerType: .firebase, authMethod: .googleSignIn),
            AccountModel(name: "Imported", providerType: .apple, origin: .imported)
        ]
        for account in others {
            for feature in AccountFeature.allCases {
                XCTAssertTrue(account.supports(feature), "\(account.name) \(feature)")
                XCTAssertNil(account.unavailableReason(for: feature), "\(account.name) \(feature)")
            }
        }
    }

    /// The rule follows the stored connection method, not the
    /// `appleIdSignIn` flag: it has no flag input at all, and an account
    /// decoded from storage keeps its method.
    func testTheRuleFollowsTheStoredMethod() throws {
        let decoded = try JSONDecoder().decode(AccountModel.self, from: JSONEncoder().encode(session))

        XCTAssertFalse(decoded.supports(.analyticsReports))
    }

    func testAnalyticsReasonNamesTheApiKey() throws {
        let reason = try XCTUnwrap(session.unavailableReason(for: .analyticsReports))

        XCTAssertTrue(reason.contains("API key"), reason)
        XCTAssertTrue(reason.hasPrefix("Analytics"), reason)
    }

    func testExportUsesTheSameRule() {
        XCTAssertFalse(session.isExportable)
        XCTAssertEqual(session.exportUnavailableReason, session.unavailableReason(for: .export))
        XCTAssertTrue(apiKey.isExportable)
        XCTAssertNil(apiKey.exportUnavailableReason)
        let google = AccountModel(name: "G", providerType: .googlePlay, authMethod: .googleSignIn)
        XCTAssertFalse(google.isExportable, "Google sign-in keeps its own export rule")
        XCTAssertNil(google.exportUnavailableReason, "and stays hidden, as before")
    }
}
