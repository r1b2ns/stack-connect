import XCTest
@testable import StackConnect

@MainActor
private final class RecordingReviewNotifier: DeploymentReviewNotifying {
    private(set) var failures: [(DeploymentReviewOutcome, DeploymentReviewRequest)] = []

    func notifyFailure(_ outcome: DeploymentReviewOutcome, request: DeploymentReviewRequest) async {
        failures.append((outcome, request))
    }
}

/// `DeploymentApprovalHandler`: Approve / Reject of a "Deploy waiting for
/// approval" push, with the account's GitHub token (GitHub wire through a
/// stub transport): the environment by name (or every one the user can
/// approve when the push names none), can't approve, already decided,
/// network, and the failure notice.
@MainActor
final class DeploymentApprovalHandlerTests: XCTestCase {

    private let pendingPath = "/repos/octo/hello/actions/runs/123/pending_deployments"
    private let pending = #"""
    [{"environment":{"id":11,"name":"production"},"current_user_can_approve":true},
     {"environment":{"id":12,"name":"staging"},"current_user_can_approve":true},
     {"environment":{"id":13,"name":"locked"},"current_user_can_approve":false}]
    """#

    private var transport: StubCodeHostTransport!
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var notifier: RecordingReviewNotifier!
    private var analytics: MockAnalyticsTracker!
    private let account = CodeHostFixtures.account(.github, id: "code.1")

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        notifier = RecordingReviewNotifier()
        analytics = MockAnalyticsTracker()
        try await storage.save(account, id: account.id)
        CodeHostCredentials(host: .github, token: "ghp_test").save(accountId: account.id, keychain: keychain)
    }

    private func makeHandler(flag: Bool = true) -> DeploymentApprovalHandler {
        DeploymentApprovalHandler(storage: storage, keychain: keychain, providers: LiveCodeHostProviderFactory(transport: transport),
                                  notifier: notifier, analytics: analytics, featureFlags: .testing([.ciLiveActivity: flag]))
    }

    private func request(environment: String? = "production", state: CodeDeploymentReviewState = .approved,
                         accountId: String = "code.1") -> DeploymentReviewRequest {
        DeploymentReviewRequest(accountId: accountId, repositoryId: "github:octo/hello", runId: "123",
                                environment: environment, state: state)
    }

    private func postBody() throws -> [String: Any] {
        let post = try XCTUnwrap(transport.requests.first { $0.httpMethod == "POST" })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(post.httpBody)) as? [String: Any])
    }

    // MARK: - Reviewed

    func testApprovesTheNamedEnvironmentTheUserCanApprove() async throws {
        transport.on(pendingPath, method: "GET", body: pending)
        transport.on(pendingPath, method: "POST", body: "[]")

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .reviewed(count: 1))
        let body = try postBody()
        XCTAssertEqual(body["environment_ids"] as? [Int], [11])
        XCTAssertEqual(body["state"] as? String, "approved")
        XCTAssertNotNil(body["comment"] as? String)
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer ghp_test")
        XCTAssertTrue(notifier.failures.isEmpty)
        let event = analytics.actions(of: .reviewDeployment).first
        XCTAssertEqual(event?.parameters["result"], .string("success"))
        XCTAssertEqual(event?.parameters["verdict"], .string("approved"))
        XCTAssertEqual(event?.parameters["source"], .string("notification"))
    }

    func testWithoutAnEnvironmentNameEveryApprovableDeploymentIsReviewed() async throws {
        transport.on(pendingPath, method: "GET", body: pending)
        transport.on(pendingPath, method: "POST", body: "[]")

        let outcome = await makeHandler().handle(request(environment: nil, state: .rejected))

        XCTAssertEqual(outcome, .reviewed(count: 2))
        let body = try postBody()
        XCTAssertEqual(body["environment_ids"] as? [Int], [11, 12], "Not the one the user can't approve")
        XCTAssertEqual(body["state"] as? String, "rejected")
    }

    func testEnvironmentNameMatchesCaseInsensitively() async throws {
        transport.on(pendingPath, method: "GET", body: pending)
        transport.on(pendingPath, method: "POST", body: "[]")

        let outcome = await makeHandler().handle(request(environment: "Staging"))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(try postBody()["environment_ids"] as? [Int], [12])
    }

    // MARK: - Failures

    func testCantApproveIsNotAllowedAndNotified() async {
        transport.on(pendingPath, method: "GET", body: pending)

        let outcome = await makeHandler().handle(request(environment: "locked"))

        XCTAssertEqual(outcome, .notAllowed)
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty)
        XCTAssertEqual(notifier.failures.map(\.0), [.notAllowed])
        let event = analytics.actions(of: .reviewDeployment).first
        XCTAssertEqual(event?.parameters["result"], .string("failure"))
        XCTAssertEqual(event?.parameters["error_category"], .string("forbidden"))
    }

    func testNothingPendingIsAlreadyDecided() async {
        transport.on(pendingPath, method: "GET", body: "[]")

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .alreadyDecided)
        XCTAssertEqual(notifier.failures.map(\.0), [.alreadyDecided])
    }

    func testTheNamedEnvironmentNoLongerPendingIsAlreadyDecided() async {
        transport.on(pendingPath, method: "GET", body: pending)

        let outcome = await makeHandler().handle(request(environment: "qa"))

        XCTAssertEqual(outcome, .alreadyDecided)
    }

    func testAReviewRefusedByGitHubIsAlreadyDecided() async {
        transport.on(pendingPath, method: "GET", body: pending)
        transport.on(pendingPath, method: "POST", status: 422, body: #"{"message":"Unprocessable"}"#)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .alreadyDecided)
        XCTAssertEqual(analytics.actions(of: .reviewDeployment).first?.parameters["error_category"], .string("duplicate"))
    }

    func testForbiddenReadIsNotAllowed() async {
        transport.on(pendingPath, method: "GET", status: 404, body: #"{"message":"Not Found"}"#)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .notAllowed)
    }

    func testServerErrorIsUnreachable() async {
        transport.on(pendingPath, method: "GET", status: 503, body: "")

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .unreachable)
        XCTAssertEqual(notifier.failures.first?.1, request())
    }

    func testUnknownAccountIsUnavailableWithoutAnyCall() async {
        let outcome = await makeHandler().handle(request(accountId: "gone"))

        XCTAssertEqual(outcome, .unavailable)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    func testFlagOffIsUnavailableWithoutAnyCall() async {
        let outcome = await makeHandler(flag: false).handle(request())

        XCTAssertEqual(outcome, .unavailable)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Notice

    func testEveryFailureHasANoticeAndSuccessHasNone() {
        XCTAssertNil(LocalDeploymentReviewNotifier.text(for: .reviewed(count: 1), state: .approved))
        for outcome in [DeploymentReviewOutcome.notAllowed, .alreadyDecided, .unreachable, .unavailable] {
            let text = LocalDeploymentReviewNotifier.text(for: outcome, state: .rejected)
            XCTAssertFalse(text?.title.isEmpty ?? true)
            XCTAssertFalse(text?.body.isEmpty ?? true)
        }
    }
}
