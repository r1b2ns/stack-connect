import XCTest
@testable import StackConnect

/// Shared HTTP helpers of the code host adapters (status mapping, rate limit
/// waits, `Link` parsing, URL building, dates) and the wizard's input
/// normalization.
final class CodeHostHTTPClientTests: XCTestCase {

    private let url = URL(string: "https://api.example.com/x")!

    private func response(_ status: Int, _ headers: [String: String] = [:]) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
    }

    // MARK: - Status mapping

    func testStatusesMapToErrors() {
        let now = Date()
        XCTAssertNil(CodeHostHTTPClient.error(for: response(200), now: now))
        XCTAssertNil(CodeHostHTTPClient.error(for: response(204), now: now))
        XCTAssertEqual(CodeHostHTTPClient.error(for: response(401), now: now), .invalidToken)
        XCTAssertEqual(CodeHostHTTPClient.error(for: response(403), now: now), .missingScope)
        XCTAssertEqual(CodeHostHTTPClient.error(for: response(403, ["Retry-After": "30"]), now: now), .rateLimited(retryAfter: 30))
        XCTAssertEqual(CodeHostHTTPClient.error(for: response(404), now: now), .notFound)
        XCTAssertEqual(CodeHostHTTPClient.error(for: response(429), now: now), .rateLimited(retryAfter: nil))
        XCTAssertEqual(CodeHostHTTPClient.error(for: response(502), now: now), .server(statusCode: 502))
    }

    func testRetryAfterNeverGoesNegative() {
        let now = Date(timeIntervalSince1970: 2_000)
        XCTAssertEqual(CodeHostHTTPClient.retryAfter(response(429, ["X-RateLimit-Reset": "1000"]), now: now), 0)
        XCTAssertEqual(CodeHostHTTPClient.retryAfter(response(429, ["RateLimit-Reset": "2060"]), now: now), 60)
    }

    func testTransportFailuresMapToOfflineOrNetwork() {
        XCTAssertEqual(CodeHostError.from(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(CodeHostError.from(CodeHostError.missingScope), .missingScope)
    }

    func testErrorMessagesNameTheHost() {
        XCTAssertTrue(CodeHostError.invalidToken.message(host: .gitlab).contains("GitLab"))
        XCTAssertFalse(CodeHostError.rateLimited(retryAfter: 120).message(host: .github).isEmpty)
    }

    // MARK: - Pagination

    func testLinkHeaderNextIsFound() {
        let header = #"<https://api.github.com/user/repos?page=1>; rel="prev", <https://api.github.com/user/repos?page=3>; rel="next", <https://api.github.com/user/repos?page=9>; rel="last""#
        XCTAssertEqual(CodeHostHTTPClient.nextPageURL(linkHeader: header)?.absoluteString, "https://api.github.com/user/repos?page=3")
        XCTAssertNil(CodeHostHTTPClient.nextPageURL(linkHeader: #"<https://a.example/x?page=9>; rel="last""#))
    }

    func testPaginationStopsAtMaxPages() async throws {
        let transport = StubCodeHostTransport()
        transport.on("/items", headers: ["Link": #"<https://api.example.com/items?page=2>; rel="next""#], body: "[1]")
        var client = CodeHostHTTPClient(host: .github, transport: transport, headers: [:])
        client.maxPages = 3

        let items = try await client.getAllPages([Int].self, from: URL(string: "https://api.example.com/items")!)

        XCTAssertEqual(items, [1, 1, 1])
        XCTAssertEqual(transport.requests.count, 3)
    }

    // MARK: - URLs and dates

    func testURLEncodesPlusAndSegments() {
        let built = CodeHostHTTPClient.url(URL(string: "https://h.example/api/")!, path: "/a/" + CodeHostHTTPClient.segment("Mosaic Notes/x"),
                                           query: [("q", "a+b")])
        XCTAssertEqual(built?.absoluteString, "https://h.example/api/a/Mosaic%20Notes%2Fx?q=a%2Bb")
    }

    func testDatesWithAndWithoutFractionsParse() {
        XCTAssertNotNil(CodeHostDate.parse("2026-12-01T10:00:00Z"))
        XCTAssertNotNil(CodeHostDate.parse("2026-12-01T10:00:00.123Z"))
        XCTAssertNotNil(CodeHostDate.parse("2026-12-01T10:00:00.1234567Z"))
        XCTAssertNotNil(CodeHostDate.parse("2026-12-01T10:00:00.000+01:00"))
        XCTAssertEqual(CodeHostDate.parse("2026-12-01T10:00:00.5Z").map { $0.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) } ?? 0, 0.5, accuracy: 0.001)
        XCTAssertNil(CodeHostDate.parse(""))
        XCTAssertNil(CodeHostDate.parse(nil))
        XCTAssertNil(CodeHostDate.parse("yesterday"))
    }

    // MARK: - Input

    func testGitLabInstanceURLNormalization() {
        XCTAssertEqual(CodeHostInput.normalizedInstanceURL(""), CodeHostInput.defaultGitLabInstance)
        XCTAssertEqual(CodeHostInput.normalizedInstanceURL("git.example.com")?.absoluteString, "https://git.example.com")
        XCTAssertEqual(CodeHostInput.normalizedInstanceURL(" https://git.example.com/gitlab/ ")?.absoluteString, "https://git.example.com/gitlab")
        XCTAssertEqual(CodeHostInput.normalizedInstanceURL("https://gitlab.com/api/v4")?.absoluteString, "https://gitlab.com")
        XCTAssertNil(CodeHostInput.normalizedInstanceURL("ftp://git.example.com"))
        XCTAssertNil(CodeHostInput.normalizedInstanceURL("https://"))
    }

    func testAzureOrganizationNormalization() {
        XCTAssertEqual(CodeHostInput.normalizedOrganization("northwind"), "northwind")
        XCTAssertEqual(CodeHostInput.normalizedOrganization("https://dev.azure.com/northwind/Mobile/_git/Trailhead"), "northwind")
        XCTAssertEqual(CodeHostInput.normalizedOrganization("https://northwind.visualstudio.com/"), "northwind")
        XCTAssertNil(CodeHostInput.normalizedOrganization("  "))
        XCTAssertNil(CodeHostInput.normalizedOrganization("north wind"))
    }

    func testTokensAreTrimmed() {
        XCTAssertEqual(CodeHostInput.normalizedToken("  ghp_abc\n"), "ghp_abc")
    }

    // MARK: - Credentials

    func testCredentialsLiveUnderTheAccountsKeychainKey() {
        let keychain = MockKeyStorable()
        let credentials = CodeHostCredentials(host: .gitlab, token: "glpat", instanceURL: URL(string: "https://git.example.com"), organization: nil)

        credentials.save(accountId: "acc-1", keychain: keychain)

        XCTAssertEqual(CodeHostCredentials.storageKey(accountId: "acc-1"), "credentials.acc-1")
        XCTAssertEqual(CodeHostCredentials.load(accountId: "acc-1", keychain: keychain), credentials)
        XCTAssertEqual(credentials.locationLabel, "git.example.com")
    }
}
