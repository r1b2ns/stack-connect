import APIProviderFirebase
import XCTest
@testable import StackConnect

final class RemoteConfigHistoryServiceTests: XCTestCase {

    private var executor: ScriptedFirebaseExecutor!
    private var sut: RemoteConfigHistoryService!

    override func setUp() {
        super.setUp()
        executor = ScriptedFirebaseExecutor()
        sut = service(projectId: "demo")
    }

    override func tearDown() {
        executor = nil
        sut = nil
        super.tearDown()
    }

    private func service(projectId: String) -> RemoteConfigHistoryService {
        RemoteConfigHistoryService(provider: APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor), projectId: projectId)
    }

    private func query(_ request: URLRequest?) -> [String: String] {
        let items = request?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    func testPagesFollowTheToken() async throws {
        executor.handler = { _ in (200, #"{"versions": [{"versionNumber": "9"}, {}, {"versionNumber": "7"}], "nextPageToken": "a+b/c="}"#) }

        let page = try await sut.versions(pageToken: nil)
        _ = try await sut.versions(pageToken: page.nextPageToken)

        XCTAssertEqual(page.versions.map(\.number), ["9", "7"], "A version without a number can't be opened")
        XCTAssertEqual(executor.requests.map { $0.url?.path }, Array(repeating: "/v1/projects/demo/remoteConfig:listVersions", count: 2))
        XCTAssertEqual(query(executor.requests[0]), ["pageSize": "25"])
        XCTAssertEqual(query(executor.requests[1]), ["pageSize": "25", "pageToken": "a+b/c="])
        XCTAssertTrue(executor.requests[1].url?.query?.contains("a%2Bb") == true, "A bare + is read as a space")
    }

    func testTheLastPageHasNoToken() async throws {
        executor.handler = { _ in (200, #"{"versions": [], "nextPageToken": ""}"#) }
        let page = try await sut.versions(pageToken: "x")
        XCTAssertNil(page.nextPageToken)
        executor.handler = { _ in (200, "{}") }
        let empty = try await sut.versions(pageToken: nil)
        XCTAssertTrue(empty.versions.isEmpty)
    }

    func testListVersionsTakesTheNewestVersionToInclude() throws {
        let request = try FirebaseAPI.v1.remoteConfig(projectId: "demo").listVersions(pageSize: 2, endVersionNumber: "47").asURLRequest(encoder: JSONEncoder())
        XCTAssertEqual(query(request), ["pageSize": "2", "endVersionNumber": "47"])
        XCTAssertNil(try FirebaseAPI.v1.remoteConfig(projectId: "demo").get().asURLRequest(encoder: JSONEncoder()).url?.query, "The active template as before")
    }

    func testAVersionIsReadByNumberAndOnlyOnce() async throws {
        executor.handler = { _ in (200, RemoteConfigHistoryFixtures.template("1")) }
        executor.responseHeaders = ["ETag": "etag-old"]

        let first = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "41"))
        let again = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "41"))

        XCTAssertEqual(executor.requests.count, 1)
        XCTAssertEqual(executor.requests.first?.httpMethod, "GET")
        XCTAssertEqual(executor.requests.first?.url?.path, "/v1/projects/demo/remoteConfig")
        XCTAssertEqual(query(executor.requests.first), ["versionNumber": "41"])
        XCTAssertEqual(first.template.parameters?["p"]?.defaultValue?.value, "1")
        XCTAssertEqual(again.rawJSON, first.rawJSON)
        XCTAssertFalse(String(reflecting: first).contains("etag-old"), "A past version's ETag never leaves the service")
    }

    func testTheCacheKeepsTheMostRecentlyUsed() async throws {
        executor.handler = { _ in (200, "{}") }
        for number in 1...RemoteConfigHistoryService.cacheLimit {
            _ = try await sut.snapshot(of: RemoteConfigVersionInfo(number: String(number)))
        }
        _ = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "1"))
        _ = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "99"))
        let before = executor.requests.count
        XCTAssertEqual(before, RemoteConfigHistoryService.cacheLimit + 1)

        _ = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "1"))
        XCTAssertEqual(executor.requests.count, before, "Used again, so kept")
        _ = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "2"))
        XCTAssertEqual(executor.requests.count, before + 1, "The least recently used one was dropped")
    }

    func testTheCacheIsNotSharedBetweenProjects() async throws {
        executor.handler = { (200, RemoteConfigHistoryFixtures.template($0.url?.path ?? "")) }
        let mine = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "3"))
        let other = try await service(projectId: "other").snapshot(of: RemoteConfigVersionInfo(number: "3"))
        XCTAssertNotEqual(mine.rawJSON, other.rawJSON)
        XCTAssertEqual(executor.requests.count, 2)
    }

    func testErrors() async {
        func error(status: Int, json: String = "{}") async -> Error? {
            executor.handler = { _ in (status, json) }
            do {
                _ = try await sut.snapshot(of: RemoteConfigVersionInfo(number: "41"))
                return nil
            } catch {
                return error
            }
        }
        let expired = await error(status: 404)
        XCTAssertEqual(expired as? RemoteConfigHistoryError, .versionExpired("41"))

        let limited = await error(status: 429)
        guard case .requestFailure(429, _, _)? = limited as? APIProviderFirebase.Error else { return XCTFail("\(String(describing: limited))") }

        let unreadable = await error(status: 200, json: #"{"parameters": "secret-value"}"#)
        guard case .unknownResponseType? = unreadable as? APIProviderFirebase.Error else { return XCTFail("\(String(describing: unreadable))") }
        XCTAssertFalse("\(String(describing: unreadable))".contains("secret-value"), "The template never travels in an error")
    }
}
