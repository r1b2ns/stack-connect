import XCTest
import APIProviderFirebase
@testable import StackConnect

/// The project's apps across iOS, Android and web, read in parallel through
/// the real `APIProviderFirebase` with a scripted executor.
final class FirebaseProjectAppsServiceTests: XCTestCase {

    private var executor: ScriptedFirebaseExecutor!
    private var provider: APIProviderFirebase!

    override func setUp() {
        super.setUp()
        executor = ScriptedFirebaseExecutor()
        provider = APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor)
    }

    override func tearDown() {
        provider = nil
        executor = nil
        super.tearDown()
    }

    private static func answer(_ request: URLRequest) -> (status: Int, json: String) {
        let url = request.url?.absoluteString ?? ""
        if url.contains("/iosApps") {
            return (200, #"{"apps": [{"appId": "1:1:ios:b", "displayName": "zeta", "bundleId": "com.zeta"}, {"appId": "1:1:ios:a", "displayName": "Alpha", "bundleId": "com.alpha", "state": "ACTIVE"}, {"appId": "1:1:ios:c", "bundleId": "com.nameless"}]}"#)
        }
        if url.contains("/androidApps") {
            return (200, #"{"apps": [{"appId": "1:1:android:a", "displayName": "Alpha", "packageName": "com.alpha.android"}]}"#)
        }
        if url.contains("/webApps") {
            return (200, #"{"apps": [{"appId": "1:1:web:a", "displayName": "Site", "appUrls": ["https://example.com"]}]}"#)
        }
        return (404, "{}")
    }

    func testAppsOfEveryPlatformAreMergedAndSorted() async {
        executor.handler = { Self.answer($0) }

        let result = await FirebaseProjectAppsService.fetchApps(provider: provider, projectId: "demo")

        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(result.apps.map(\.appId), ["1:1:ios:a", "1:1:ios:c", "1:1:ios:b", "1:1:android:a", "1:1:web:a"],
                       "iOS, Android, web; by name within a platform (case-insensitive)")
        XCTAssertEqual(result.apps[1].displayName, "com.nameless", "No display name: the bundle ID")
        XCTAssertEqual(result.apps[0].bundleId, "com.alpha")
        XCTAssertEqual(result.apps[0].state, "ACTIVE")
        XCTAssertEqual(result.apps[3].packageName, "com.alpha.android")
        XCTAssertEqual(result.apps[3].platform, .android)
        XCTAssertEqual(result.apps[4].appUrls, ["https://example.com"])
        XCTAssertEqual(Set(executor.requests.compactMap { $0.url?.path }),
                       ["/v1beta1/projects/demo/iosApps", "/v1beta1/projects/demo/androidApps", "/v1beta1/projects/demo/webApps"])
    }

    func testOnePlatformFailingKeepsTheOthers() async {
        executor.handler = { request in
            if request.url?.absoluteString.contains("/androidApps") == true {
                return (500, #"{"error": {"code": 500, "status": "INTERNAL"}}"#)
            }
            return Self.answer(request)
        }

        let result = await FirebaseProjectAppsService.fetchApps(provider: provider, projectId: "demo")

        XCTAssertEqual(result.failures.count, 1)
        XCTAssertFalse(result.allFailed)
        XCTAssertFalse(result.apps.contains { $0.platform == .android })
        XCTAssertEqual(result.apps.count, 4)
    }

    func testEveryPlatformFailing() async {
        executor.handler = { _ in (403, ScriptedFirebaseExecutor.serviceDisabledJSON) }

        let result = await FirebaseProjectAppsService.fetchApps(provider: provider, projectId: "demo")

        XCTAssertTrue(result.apps.isEmpty)
        XCTAssertTrue(result.allFailed)
    }

    func testAnEmptyProject() async {
        executor.handler = { _ in (200, "{}") }

        let result = await FirebaseProjectAppsService.fetchApps(provider: provider, projectId: "demo")

        XCTAssertTrue(result.apps.isEmpty)
        XCTAssertTrue(result.failures.isEmpty)
    }
}
