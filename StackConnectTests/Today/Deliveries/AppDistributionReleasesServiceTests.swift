import XCTest
@testable import StackConnect

/// `AppDistributionReleasesService` (plan `today.md` §14 item 9): the
/// releases list of a Firebase app, read only with the `cloud-platform`
/// scope already granted; Today never asks for it.
@MainActor
final class AppDistributionReleasesServiceTests: XCTestCase {

    private let appId = "1:1234567890:ios:abc123def456"
    private var keychain: MockKeyStorable!
    private var executor: ScriptedFirebaseExecutor!
    private let account = GoogleSignInFirebaseFixtures.account()

    override func setUp() async throws {
        keychain = MockKeyStorable()
        executor = ScriptedFirebaseExecutor { _ in (200, Self.fixture) }
        GoogleSignInFirebaseFixtures.storeCredentials(for: account, in: keychain)
    }

    private func makeSUT(scopes: [String]) -> AppDistributionReleasesService {
        AppDistributionReleasesService(keychain: keychain, googleAuth: GoogleSignInFirebaseFixtures.auth(extraScopes: scopes),
                                       providers: ScriptedFirebaseProviderFactory(executor: executor))
    }

    static let fixture = #"""
    { "releases": [
        { "name": "projects/1234567890/apps/1:1234567890:ios:abc123def456/releases/0a1b2c", "displayVersion": "3.6.0",
          "buildVersion": "2041", "createTime": "2026-12-07T10:25:00.123456Z", "binaryType": "IPA",
          "releaseNotes": { "text": "QA build" }, "firebaseConsoleUri": "https://console.firebase.google.com/project/amperia/appdistribution/app/ios:com.northwind.amperia/releases/0a1b2c",
          "testingUri": "https://appdistribution.firebase.google.com/testerapps/x", "binaryDownloadUri": "https://signed.example/ipa" },
        { "name": "projects/1234567890/apps/1:1234567890:ios:abc123def456/releases/9z8y7x", "displayVersion": "3.5.9",
          "buildVersion": "2039", "createTime": "2026-12-06T08:00:00Z" }
      ],
      "nextPageToken": "next" }
    """#

    func testTheReleasesAreMappedNewestFirst() async throws {
        let releases = try await makeSUT(scopes: [GoogleOAuthScope.cloudPlatform]).releases(firebaseAppId: appId, account: account)

        XCTAssertEqual(releases.map(\.id), ["0a1b2c", "9z8y7x"])
        XCTAssertEqual(releases.first?.displayVersion, "3.6.0")
        XCTAssertEqual(releases.first?.buildVersion, "2041")
        let expected = ISO8601DateFormatter().date(from: "2026-12-07T10:25:00Z")!.addingTimeInterval(0.123)
        XCTAssertEqual(releases.first?.createTime.timeIntervalSince1970 ?? 0, expected.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(releases.first?.consoleURL?.host, "console.firebase.google.com")
        XCTAssertNil(releases.last?.consoleURL)
    }

    func testTheRequestUsesTheProjectNumberOfTheAppId() async throws {
        _ = try await makeSUT(scopes: [GoogleOAuthScope.cloudPlatform]).releases(firebaseAppId: appId, account: account)

        let url = try XCTUnwrap(executor.requests.first?.url)
        XCTAssertEqual(url.host, "firebaseappdistribution.googleapis.com")
        XCTAssertEqual(url.path, "/v1/projects/1234567890/apps/\(appId)/releases")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(query.first { $0.name == "orderBy" }?.value, "createTime desc")
        XCTAssertEqual(executor.bearerTokens, ["access-token"])
    }

    func testWithoutTheCloudPlatformScopeNothingIsAsked() async {
        let auth = GoogleSignInFirebaseFixtures.auth()
        let sut = AppDistributionReleasesService(keychain: keychain, googleAuth: auth,
                                                 providers: ScriptedFirebaseProviderFactory(executor: executor))

        do {
            _ = try await sut.releases(firebaseAppId: appId, account: account)
            XCTFail("expected needsGoogleAccess")
        } catch {
            XCTAssertEqual(error as? ProjectWidgetServiceError, .needsGoogleAccess)
        }
        XCTAssertTrue(executor.requests.isEmpty, "no call")
        XCTAssertTrue(auth.additionalScopesCalls.isEmpty, "never a new consent")
    }

    func testAnAppIdWithoutProjectNumberIsRefused() async {
        do {
            _ = try await makeSUT(scopes: [GoogleOAuthScope.cloudPlatform]).releases(firebaseAppId: "web-app", account: account)
            XCTFail("expected invalidAppId")
        } catch {
            XCTAssertEqual(error as? AppDistributionError, .invalidAppId)
        }
        XCTAssertTrue(executor.requests.isEmpty)
    }

    func testProjectNumberAndTimeParsing() {
        XCTAssertEqual(AppDistributionReleasesService.projectNumber(firebaseAppId: appId), "1234567890")
        XCTAssertNil(AppDistributionReleasesService.projectNumber(firebaseAppId: "1:abc:ios:x"))
        XCTAssertNotNil(AppDistributionReleasesService.parseTime("2026-12-07T10:25:00.123456789Z"))
        XCTAssertNotNil(AppDistributionReleasesService.parseTime("2026-12-07T10:25:00Z"))
        XCTAssertNotNil(AppDistributionReleasesService.parseTime("2026-12-07T10:25:00.5+01:00"))
    }

    func testStoredReleasesBecomeReadyBuildsAtTheirCreateTime() {
        let created = Date(timeIntervalSince1970: 1_800_000_000)
        let entry = DeliveryAppDistributionReleases(
            accountId: "fb", appId: appId,
            releases: [AppDistributionRelease(id: "r1", displayVersion: "3.6.0", buildVersion: "2041", createTime: created)],
            fetchedAt: created
        )

        let build = entry.storeBuilds(appKey: "fad.fb.\(appId)").first

        XCTAssertEqual(build?.state, .ready)
        XCTAssertEqual(build?.earliest, created)
        XCTAssertEqual(build?.latest, created)
        XCTAssertEqual(build?.buildNumber, "2041")
    }
}
