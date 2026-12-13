import XCTest
@testable import StackConnect

@MainActor
private final class RecordingLookupNotifier: DeploymentReviewNotifying {
    private(set) var failures: [(DeploymentReviewOutcome, DeploymentReviewRequest)] = []

    func notifyFailure(_ outcome: DeploymentReviewOutcome, request: DeploymentReviewRequest) async {
        failures.append((outcome, request))
    }
}

/// GitLab from the CI run Live Activity: its state names the pipeline and
/// the job waiting, so the blocked deployment of that job is looked up
/// (`GET /projects/:id/deployments?status=blocked`) before the existing
/// approve (+ play) / reject flow. No blocked deployment: the job waits for
/// a manual run only (`manualActionOnly`). GitLab wire through a stub
/// transport.
@MainActor
final class GitLabBlockedDeploymentLookupTests: XCTestCase {

    private let listPath = "/api/v4/projects/1/deployments"
    private let deploymentPath = "/api/v4/projects/1/deployments/15"
    private let approvalPath = "/api/v4/projects/1/deployments/15/approval"
    private let playPath = "/api/v4/projects/1/jobs/380/play"

    /// Newest first: deployment 16 (job 381, pipeline 4568), 15 (job 380,
    /// pipeline 4567), 14 (no job).
    private let blocked = #"""
    [{"id":16,"status":"blocked","deployable":{"id":381,"pipeline":{"id":4568}}},
     {"id":15,"status":"blocked","deployable":{"id":380,"pipeline":{"id":4567}}},
     {"id":14,"status":"blocked","deployable":null}]
    """#

    private var transport: StubCodeHostTransport!
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var notifier: RecordingLookupNotifier!
    private var analytics: MockAnalyticsTracker!
    private let account = CodeHostFixtures.account(.gitlab, id: "gl.1")

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        notifier = RecordingLookupNotifier()
        analytics = MockAnalyticsTracker()
        try await storage.save(account, id: account.id)
        CodeHostCredentials(host: .gitlab, token: "glpat-test", instanceURL: URL(string: "https://gitlab.com"))
            .save(accountId: account.id, keychain: keychain)
        // The stored list holds GitLab's numeric project id.
        let repository = CodeRepository(host: .gitlab, externalId: "1", fullPath: "group/sub/app", name: "app", visibility: .private)
        try await storage.save(CodeRepositoryListCache(accountId: account.id, repositories: [repository], fetchedAt: .now),
                               id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    private var provider: GitLabCodeHostProvider {
        GitLabCodeHostProvider(token: "glpat-test", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)
    }

    private func makeHandler() -> DeploymentApprovalHandler {
        DeploymentApprovalHandler(storage: storage, keychain: keychain, providers: LiveCodeHostProviderFactory(transport: transport),
                                  notifier: notifier, analytics: analytics, featureFlags: .testing([.ciLiveActivity: true]))
    }

    private func liveActivityRequest(_ state: CodeDeploymentReviewState = .approved, jobId: String? = "380",
                                     repositoryId: String = "gitlab:group/sub/app") -> DeploymentReviewRequest {
        var request = DeploymentReviewRequest(accountId: account.id, repositoryId: repositoryId, runId: "4567",
                                              environment: nil, state: state)
        request.approvalJobId = jobId
        request.source = .liveActivity
        return request
    }

    private func requests(_ method: String, to path: String) -> [URLRequest] {
        transport.requests(to: path).filter { $0.httpMethod == method }
    }

    // MARK: - Provider lookup

    func testFindsTheBlockedDeploymentOfTheJob() async throws {
        transport.on(listPath, method: "GET", body: blocked)

        let id = try await provider.blockedDeploymentId(jobId: "380", pipelineId: "4567", projectId: "1")

        XCTAssertEqual(id, "15")
        let query = try XCTUnwrap(transport.requests(to: listPath).first?.url?.query)
        XCTAssertTrue(query.contains("status=blocked"), query)
        XCTAssertTrue(query.contains("order_by=created_at"), query)
        XCTAssertTrue(query.contains("sort=desc"), query)
    }

    func testWithoutAJobFindsTheNewestBlockedDeploymentOfThePipeline() async throws {
        transport.on(listPath, method: "GET", body: blocked)

        let id = try await provider.blockedDeploymentId(jobId: nil, pipelineId: "4568", projectId: "1")

        XCTAssertEqual(id, "16")
    }

    func testNoBlockedDeploymentForTheJobIsNil() async throws {
        transport.on(listPath, method: "GET", body: blocked)

        let id = try await provider.blockedDeploymentId(jobId: "777", pipelineId: "4567", projectId: "1")

        XCTAssertNil(id, "The job only waits to be run by hand")
    }

    func testAPathProjectIdIsEncodedAsOneSegment() async throws {
        transport.on("/api/v4/projects/group/sub/app/deployments", method: "GET", body: "[]")

        _ = try await provider.blockedDeploymentId(jobId: "380", pipelineId: "4567", projectId: "group/sub/app")

        let url = try XCTUnwrap(transport.requests.first?.url)
        XCTAssertTrue(url.absoluteString.contains("/projects/group%2Fsub%2Fapp/deployments"), url.absoluteString)
    }

    func testLookupErrorsAreThrown() async {
        transport.on(listPath, method: "GET", status: 500, body: #"{"message":"500 Internal Server Error"}"#)

        do {
            _ = try await provider.blockedDeploymentId(jobId: "380", pipelineId: "4567", projectId: "1")
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual(DeploymentReviewOutcome.from(error), .unreachable)
        }
    }

    // MARK: - Handler

    func testApproveFromTheLiveActivityApprovesTheFoundDeploymentAndPlaysItsJob() async throws {
        transport.on(listPath, method: "GET", body: blocked)
        transport.on(deploymentPath, method: "GET", body: #"{"id":15,"status":"blocked","pending_approval_count":1}"#)
        transport.on(approvalPath, method: "POST", status: 201, body: #"{"status":"approved"}"#)

        let outcome = await makeHandler().handle(liveActivityRequest())

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(requests("POST", to: approvalPath).count, 1)
        // The stub still answers one approval pending after it: the job waits.
        XCTAssertTrue(requests("POST", to: playPath).isEmpty)
        XCTAssertTrue(notifier.failures.isEmpty)
        let event = analytics.actions(of: .reviewDeployment).first
        XCTAssertEqual(event?.parameters["result"], .string("success"))
        XCTAssertEqual(event?.parameters["source"], .string("live_activity"))
        XCTAssertEqual(event?.parameters["verdict"], .string("approved"))
    }

    func testRejectFromTheLiveActivityRejectsTheFoundDeployment() async throws {
        transport.on(listPath, method: "GET", body: blocked)
        transport.on(approvalPath, method: "POST", status: 201, body: #"{"status":"rejected"}"#)

        let outcome = await makeHandler().handle(liveActivityRequest(.rejected))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        let post = try XCTUnwrap(requests("POST", to: approvalPath).first?.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: post) as? [String: Any])
        XCTAssertEqual(body["status"] as? String, "rejected")
    }

    func testAJobWithoutABlockedDeploymentIsAManualActionOnly() async throws {
        transport.on(listPath, method: "GET", body: blocked)

        let outcome = await makeHandler().handle(liveActivityRequest(jobId: "777"))

        XCTAssertEqual(outcome, .manualActionOnly)
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty, "Nothing approved, nothing played")
        XCTAssertEqual(notifier.failures.map(\.0), [.manualActionOnly])
        let notified = try XCTUnwrap(notifier.failures.first?.1)
        XCTAssertEqual(notified.runId, "4567", "The notice opens the pipeline")
        let event = analytics.actions(of: .reviewDeployment).first
        XCTAssertEqual(event?.parameters["error_category"], .string("validation"))
        XCTAssertEqual(event?.parameters["source"], .string("live_activity"))
    }

    func testALookupFailureIsUnreachableAndNotified() async {
        transport.on(listPath, method: "GET", status: 503, body: "{}")

        let outcome = await makeHandler().handle(liveActivityRequest())

        XCTAssertEqual(outcome, .unreachable)
        XCTAssertEqual(notifier.failures.map(\.0), [.unreachable])
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty)
    }

    func testARepositoryNotStoredIsLookedUpByItsPath() async throws {
        transport.on("/api/v4/projects/other/app/deployments", method: "GET", body: "[]")

        let outcome = await makeHandler().handle(liveActivityRequest(repositoryId: "gitlab:other/app"))

        XCTAssertEqual(outcome, .manualActionOnly)
        let url = try XCTUnwrap(transport.requests.first?.url)
        XCTAssertTrue(url.absoluteString.contains("/projects/other%2Fapp/deployments"), "Encoded once: \(url.absoluteString)")
    }

    func testAGitHubAccountCantReviewAGitLabRun() async throws {
        let gitHub = CodeHostFixtures.account(.github, id: "gh.1")
        try await storage.save(gitHub, id: gitHub.id)
        CodeHostCredentials(host: .github, token: "ghp").save(accountId: gitHub.id, keychain: keychain)
        var request = liveActivityRequest()
        request = DeploymentReviewRequest(accountId: gitHub.id, repositoryId: request.repositoryId, runId: request.runId,
                                          environment: nil, state: .approved, approvalJobId: "380", source: .liveActivity)

        let outcome = await makeHandler().handle(request)

        XCTAssertEqual(outcome, .unavailable)
        XCTAssertTrue(transport.requests.isEmpty)
    }
}
