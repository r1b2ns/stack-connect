import XCTest
@testable import StackConnect

@MainActor
private final class RecordingGitLabReviewNotifier: DeploymentReviewNotifying {
    private(set) var failures: [(DeploymentReviewOutcome, DeploymentReviewRequest)] = []

    func notifyFailure(_ outcome: DeploymentReviewOutcome, request: DeploymentReviewRequest) async {
        failures.append((outcome, request))
    }
}

/// `DeploymentApprovalHandler` on GitLab (plan `push-subscription.md`,
/// "Phase 3 contract: GitLab"), GitLab wire through a stub transport.
/// Approve: the deployment must wait for an approval (not only a manual
/// job), the approval is sent, then the job is played once no approval is
/// missing. Reject: the rejection only. Self-approval and permission
/// refusals map to their own notices.
@MainActor
final class GitLabDeploymentApprovalHandlerTests: XCTestCase {

    private let deploymentPath = "/api/v4/projects/1/deployments/15"
    private let approvalPath = "/api/v4/projects/1/deployments/15/approval"
    private let playPath = "/api/v4/projects/1/jobs/380/play"

    private var transport: StubCodeHostTransport!
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var notifier: RecordingGitLabReviewNotifier!
    private var analytics: MockAnalyticsTracker!
    private let account = CodeHostFixtures.account(.gitlab, id: "gl.1")

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        notifier = RecordingGitLabReviewNotifier()
        analytics = MockAnalyticsTracker()
        try await storage.save(account, id: account.id)
        CodeHostCredentials(host: .gitlab, token: "glpat-test", instanceURL: URL(string: "https://gitlab.com"))
            .save(accountId: account.id, keychain: keychain)
    }

    private func makeHandler(approver: ScriptedApprover? = nil) -> DeploymentApprovalHandler {
        let providers: any CodeHostProviderMaking = approver.map { ApproverFactory(approver: $0, transport: transport) }
            ?? LiveCodeHostProviderFactory(transport: transport)
        return DeploymentApprovalHandler(storage: storage, keychain: keychain, providers: providers,
                                         notifier: notifier, analytics: analytics, featureFlags: .testing([.ciLiveActivity: true]))
    }

    private func request(_ state: CodeDeploymentReviewState = .approved, jobId: String? = "380") -> DeploymentReviewRequest {
        DeploymentReviewRequest(accountId: account.id, repositoryId: "gitlab:gitlab-org/gitlab-test", runId: jobId ?? "",
                                environment: "production", state: state,
                                gitLab: GitLabDeploymentTarget(projectId: "1", deploymentId: "15", jobId: jobId))
    }

    private func deployment(status: String = "blocked", pending: Int) -> String {
        #"{"id":15,"status":""# + status + #"","pending_approval_count":"# + String(pending) + "}"
    }

    private func requests(_ method: String, to path: String) -> [URLRequest] {
        transport.requests(to: path).filter { $0.httpMethod == method }
    }

    private func approvalBody() throws -> [String: Any] {
        let post = try XCTUnwrap(requests("POST", to: approvalPath).first)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(post.httpBody)) as? [String: Any])
    }

    // MARK: - Approve

    func testApproveThenPlaysTheJobWhenNoApprovalIsMissing() async throws {
        // One approval missing before; none once approved.
        let approver = ScriptedApprover(statuses: [
            CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 1),
            CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 0)
        ])

        let outcome = await makeHandler(approver: approver).handle(request())

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(approver.calls, ["status", "approval:approved", "status", "play:380"])
        XCTAssertTrue(notifier.failures.isEmpty)
    }

    func testApproveWhileApprovalsArePendingDoesNotPlayTheJob() async throws {
        transport.on(deploymentPath, method: "GET", body: deployment(pending: 2))
        transport.on(approvalPath, method: "POST", status: 201, body: #"{"status":"approved"}"#)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(try approvalBody()["status"] as? String, "approved")
        XCTAssertEqual(transport.requests.first?.value(forHTTPHeaderField: "PRIVATE-TOKEN"), "glpat-test")
        XCTAssertTrue(transport.requests(to: playPath).isEmpty, "Approvals still pending: the job waits")
        XCTAssertEqual(requests("GET", to: deploymentPath).count, 2, "Read before and after the approval")
        XCTAssertEqual(analytics.actions(of: .reviewDeployment).first?.parameters["result"], .string("success"))
    }

    func testPlayJobPostsToTheJob() async throws {
        transport.on(playPath, method: "POST", body: #"{"id":380,"status":"pending"}"#)
        let provider = GitLabCodeHostProvider(token: "glpat-test", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)

        try await provider.playJob(id: "380", projectId: "1")

        XCTAssertEqual(requests("POST", to: playPath).count, 1)
    }

    func testABlockedDeploymentWaitingOnlyForAManualJobIsNotApproved() async {
        transport.on(deploymentPath, method: "GET", body: deployment(pending: 0))

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .manualActionOnly)
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty, "Neither approved nor played")
        XCTAssertEqual(notifier.failures.map(\.0), [.manualActionOnly])
        XCTAssertEqual(analytics.actions(of: .reviewDeployment).first?.parameters["error_category"], .string("validation"))
    }

    func testADeploymentNoLongerBlockedIsAlreadyDecided() async {
        transport.on(deploymentPath, method: "GET", body: deployment(status: "running", pending: 0))

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .alreadyDecided)
        XCTAssertTrue(transport.requests.filter { $0.httpMethod == "POST" }.isEmpty)
    }

    func testOlderGitLabCountsMissingApprovalsFromTheSummary() async throws {
        let summary = #"{"id":15,"status":"blocked","approval_summary":{"rules":[{"required_approvals":2,"deployment_approvals":[{"status":"approved"}]}]}}"#
        transport.on(deploymentPath, method: "GET", body: summary)
        let provider = GitLabCodeHostProvider(token: "t", instanceURL: URL(string: "https://gitlab.com")!, transport: transport)

        let status = try await provider.deploymentApprovalStatus(deploymentId: "15", projectId: "1")

        XCTAssertEqual(status, CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 1))
        XCTAssertTrue(status.awaitsApproval)
    }

    func testSelfApprovalRefusalHasItsOwnNotice() async {
        transport.on(deploymentPath, method: "GET", body: deployment(pending: 1))
        transport.on(approvalPath, method: "POST", status: 400,
                     body: #"{"message":"You cannot approve your own deployment. This configuration can be adjusted in the protected environment settings."}"#)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .selfApprovalNotAllowed)
        XCTAssertTrue(transport.requests(to: playPath).isEmpty)
        XCTAssertEqual(notifier.failures.map(\.0), [.selfApprovalNotAllowed])
        let text = LocalDeploymentReviewNotifier.text(for: .selfApprovalNotAllowed, state: .approved, host: .gitlab)
        XCTAssertTrue(text?.body.contains("own deployment") ?? false)
    }

    func testNotAnApproverIsNotAllowed() async {
        transport.on(deploymentPath, method: "GET", body: deployment(pending: 1))
        transport.on(approvalPath, method: "POST", status: 400,
                     body: #"{"message":"You don't have permission to review this deployment. Contact the project or group owner for help."}"#)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .notAllowed)
    }

    func testForbiddenReadIsNotAllowed() async {
        transport.on(deploymentPath, method: "GET", status: 403, body: #"{"message":"403 Forbidden"}"#)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .notAllowed)
    }

    func testAJobGitLabCannotPlayStartsOnItsOwn() async {
        let approver = ScriptedApprover(statuses: [
            CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 1),
            CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 0)
        ], playError: CodeHostError.actionRejected)

        let outcome = await makeHandler(approver: approver).handle(request())

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertTrue(notifier.failures.isEmpty)
    }

    func testAJobThatFailsToStartIsNotified() async {
        let approver = ScriptedApprover(statuses: [
            CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 1),
            CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 0)
        ], playError: CodeHostError.missingScope)

        let outcome = await makeHandler(approver: approver).handle(request())

        XCTAssertEqual(outcome, .approvedJobNotStarted)
        XCTAssertEqual(notifier.failures.map(\.0), [.approvedJobNotStarted])
    }

    func testADeploymentThatWentOnByItselfIsNotPlayed() async {
        let approver = ScriptedApprover(statuses: [
            CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 1),
            CodeDeploymentApprovalStatus(status: "running", pendingApprovalCount: 0)
        ])

        let outcome = await makeHandler(approver: approver).handle(request())

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(approver.calls, ["status", "approval:approved", "status"])
    }

    func testWithoutAJobIdNothingIsPlayed() async {
        let approver = ScriptedApprover(statuses: [CodeDeploymentApprovalStatus(status: "blocked", pendingApprovalCount: 1)])

        let outcome = await makeHandler(approver: approver).handle(request(jobId: nil))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(approver.calls, ["status", "approval:approved"])
    }

    // MARK: - Reject

    func testRejectOnlyRejects() async throws {
        transport.on(approvalPath, method: "POST", status: 201, body: #"{"status":"rejected"}"#)

        let outcome = await makeHandler().handle(request(.rejected))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(try approvalBody()["status"] as? String, "rejected")
        XCTAssertTrue(requests("GET", to: deploymentPath).isEmpty)
        XCTAssertTrue(transport.requests(to: playPath).isEmpty)
    }

    // MARK: - Account

    func testAGitHubAccountCannotReviewAGitLabDeployment() async {
        let github = CodeHostFixtures.account(.github, id: "gh.1")
        try? await storage.save(github, id: github.id)
        let wrong = DeploymentReviewRequest(accountId: github.id, repositoryId: "gitlab:gitlab-org/gitlab-test", runId: "380",
                                            environment: nil, state: .approved,
                                            gitLab: GitLabDeploymentTarget(projectId: "1", deploymentId: "15", jobId: "380"))

        let outcome = await makeHandler().handle(wrong)

        XCTAssertEqual(outcome, .unavailable)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Notices

    func testEveryGitLabFailureHasANoticeNamingGitLab() {
        XCTAssertNil(LocalDeploymentReviewNotifier.text(for: .reviewed(count: 1), state: .approved, host: .gitlab))
        let outcomes: [DeploymentReviewOutcome] = [.notAllowed, .alreadyDecided, .unreachable, .unavailable,
                                                   .manualActionOnly, .selfApprovalNotAllowed, .approvedJobNotStarted]
        for outcome in outcomes {
            let text = LocalDeploymentReviewNotifier.text(for: outcome, state: .approved, host: .gitlab)
            XCTAssertFalse(text?.title.isEmpty ?? true, "\(outcome)")
            XCTAssertFalse(text?.body.isEmpty ?? true, "\(outcome)")
            XCTAssertFalse(text?.body.contains("GitHub") ?? true, "\(outcome)")
        }
    }
}

// MARK: - Doubles

/// Serves deployment reads in order (the last one repeats) and records the
/// calls.
private final class ScriptedApprover: CodeHostDeploymentApproving, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [CodeDeploymentApprovalStatus]
    private let playError: Error?
    private var _calls: [String] = []

    var calls: [String] { lock.withLock { _calls } }

    init(statuses: [CodeDeploymentApprovalStatus], playError: Error? = nil) {
        self.statuses = statuses
        self.playError = playError
    }

    func deploymentApprovalStatus(deploymentId: String, projectId: String) async throws -> CodeDeploymentApprovalStatus {
        lock.withLock {
            _calls.append("status")
            return statuses.count > 1 ? statuses.removeFirst() : statuses[0]
        }
    }

    func submitDeploymentApproval(deploymentId: String, projectId: String, state: CodeDeploymentReviewState,
                                  comment: String) async throws {
        lock.withLock { _calls.append("approval:\(state.rawValue)") }
    }

    func playJob(id jobId: String, projectId: String) async throws {
        lock.withLock { _calls.append("play:\(jobId)") }
        if let playError { throw playError }
    }
}

/// The live factory, with `approver` as the approval side.
private struct ApproverFactory: CodeHostProviderMaking {
    let approver: ScriptedApprover
    let transport: StubCodeHostTransport

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        LiveCodeHostProviderFactory(transport: transport).makeProvider(credentials: credentials)
    }

    func makeDeploymentApprover(credentials: CodeHostCredentials) -> (any CodeHostDeploymentApproving)? {
        approver
    }
}
