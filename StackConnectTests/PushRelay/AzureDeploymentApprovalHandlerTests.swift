import XCTest
@testable import StackConnect

@MainActor
private final class RecordingAzureReviewNotifier: DeploymentReviewNotifying {
    private(set) var failures: [(DeploymentReviewOutcome, DeploymentReviewRequest)] = []

    func notifyFailure(_ outcome: DeploymentReviewOutcome, request: DeploymentReviewRequest) async {
        failures.append((outcome, request))
    }
}

/// Azure DevOps pipeline approvals (plan `push-subscription.md`, "Phase 3
/// contract: Azure DevOps"): the push's `sc.approval` object, the router's
/// request, and `DeploymentApprovalHandler` sending
/// `PATCH {project}/_apis/pipelines/approvals` (from the notification and
/// from the Live Activity), with Azure's refusals mapped to their notices.
@MainActor
final class AzureDeploymentApprovalHandlerTests: XCTestCase {

    private let approvalsPath = "/fabrikam/project-guid/_apis/pipelines/approvals"
    private let repositoryId = "azureDevOps:fabrikam/Fabrikam/app"

    private var transport: StubCodeHostTransport!
    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var notifier: RecordingAzureReviewNotifier!
    private var analytics: MockAnalyticsTracker!
    private let account = CodeHostFixtures.account(.azureDevOps, id: "az.1")

    override func setUp() async throws {
        try await super.setUp()
        transport = StubCodeHostTransport()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        notifier = RecordingAzureReviewNotifier()
        analytics = MockAnalyticsTracker()
        try await storage.save(account, id: account.id)
        CodeHostCredentials(host: .azureDevOps, token: "azpat", organization: "fabrikam").save(accountId: account.id, keychain: keychain)
    }

    private func makeHandler() -> DeploymentApprovalHandler {
        DeploymentApprovalHandler(storage: storage, keychain: keychain, providers: LiveCodeHostProviderFactory(transport: transport),
                                  notifier: notifier, analytics: analytics, featureFlags: .testing([.ciLiveActivity: true]))
    }

    private func request(_ state: CodeDeploymentReviewState = .approved) -> DeploymentReviewRequest {
        DeploymentReviewRequest(accountId: account.id, repositoryId: repositoryId, runId: "2710088", environment: "production",
                                state: state, azure: AzureApprovalTarget(projectId: "project-guid", approvalId: "aab27959"))
    }

    private func patchBody(at path: String? = nil) throws -> [[String: Any]] {
        let patch = try XCTUnwrap(transport.requests(to: path ?? approvalsPath).first { $0.httpMethod == "PATCH" })
        return try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(patch.httpBody)) as? [[String: Any]])
    }

    // MARK: - Payload

    private func userInfo(approval: [String: Any], host: String? = "azureDevOps") -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": "deployment_approval", "accountId": "az.1", "repositoryId": repositoryId,
                                 "deepLink": "stackconnect://run/az.1/x/2710088", "approval": approval]
        if let host { sc["host"] = host }
        return ["aps": ["category": "DEPLOY_APPROVAL"], "sc": sc]
    }

    func testParsesTheAzureApprovalObject() throws {
        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: userInfo(approval: [
            "approvalId": "aab27959", "projectId": "project-guid", "runId": "2710088",
            "stageName": "Deploy to production", "environment": "production"
        ])))

        let approval = try XCTUnwrap(payload.approval)
        XCTAssertEqual(approval.azure, AzureApprovalTarget(projectId: "project-guid", approvalId: "aab27959"))
        XCTAssertEqual(approval.runId, "2710088")
        XCTAssertEqual(approval.environment, "production")
        XCTAssertNil(approval.gitLab)
    }

    func testOptionalFieldsMayBeMissing() throws {
        let approval = try XCTUnwrap(CodeHostAlertPayload(userInfo: userInfo(approval: [
            "approvalId": "aab27959", "projectId": "project-guid", "stageName": "Deploy"
        ]))?.approval)

        XCTAssertEqual(approval.runId, "", "No run id: the repository opens")
        XCTAssertEqual(approval.environment, "Deploy", "The stage stands for the environment")
    }

    func testTheApprovalIdTellsAzureApartWithoutAHost() throws {
        let approval = try XCTUnwrap(CodeHostAlertPayload(userInfo: userInfo(approval: [
            "approvalId": "aab27959", "projectId": "project-guid"
        ], host: nil))?.approval)

        XCTAssertNotNil(approval.azure)
    }

    func testAnApprovalWithoutItsIdOrProjectIsDropped() {
        XCTAssertNil(CodeHostAlertPayload(userInfo: userInfo(approval: ["projectId": "project-guid", "runId": "1"]))?.approval)
        XCTAssertNil(CodeHostAlertPayload(userInfo: userInfo(approval: ["approvalId": "aab27959"]))?.approval)
    }

    func testRejectActionCarriesTheAzureApproval() {
        let outcome = NotificationResponseRouter.outcome(
            userInfo: userInfo(approval: ["approvalId": "aab27959", "projectId": "project-guid", "runId": "2710088"]),
            actionIdentifier: PushNotificationCategory.rejectAction
        )

        guard case .reviewDeployment(let request) = outcome else { return XCTFail("Expected a review, got \(outcome)") }
        XCTAssertEqual(request.azure, AzureApprovalTarget(projectId: "project-guid", approvalId: "aab27959"))
        XCTAssertEqual(request.host, .azureDevOps)
        XCTAssertEqual(request.state, .rejected)
        XCTAssertEqual(request.runId, "2710088")
    }

    // MARK: - Approve / Reject

    func testApprovePatchesTheApproval() async throws {
        transport.on(approvalsPath, method: "PATCH", body: #"{"count":1,"value":[{"id":"aab27959","status":"approved"}]}"#)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .reviewed(count: 1))
        let body = try patchBody()
        XCTAssertEqual(body.count, 1)
        XCTAssertEqual(body.first?["approvalId"] as? String, "aab27959")
        XCTAssertEqual(body.first?["status"] as? String, "approved")
        XCTAssertEqual(body.first?["comment"] as? String, "")
        let patch = try XCTUnwrap(transport.requests(to: approvalsPath).first)
        XCTAssertEqual(patch.url?.query, "api-version=7.1")
        XCTAssertEqual(patch.url?.host, "dev.azure.com")
        XCTAssertEqual(patch.value(forHTTPHeaderField: "Authorization"), "Basic " + Data(":azpat".utf8).base64EncodedString())
        XCTAssertTrue(notifier.failures.isEmpty)
    }

    func testRejectPatchesTheApprovalAsRejected() async throws {
        transport.on(approvalsPath, method: "PATCH", body: #"{"count":1,"value":[]}"#)

        let outcome = await makeHandler().handle(request(.rejected))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(try patchBody().first?["status"] as? String, "rejected")
    }

    func testATokenWithoutBuildExecuteIsNotAllowed() async {
        for status in [401, 403] {
            transport = StubCodeHostTransport()
            notifier = RecordingAzureReviewNotifier()
            transport.on(approvalsPath, method: "PATCH", status: status, body: "")

            let outcome = await makeHandler().handle(request())

            XCTAssertEqual(outcome, .notAllowed, "\(status)")
            XCTAssertEqual(notifier.failures.map(\.0), [.notAllowed])
        }
    }

    func testAzureRefusalsMapToTheirNotices() async {
        let cases: [(String, DeploymentReviewOutcome)] = [
            ("VS402904: User is not authorized to approve this check.", .notAllowed),
            ("Approvers can't approve the run they requested.", .selfApprovalNotAllowed),
            ("The approval aab27959 has already been completed.", .alreadyDecided)
        ]
        XCTAssertEqual(AzureDevOpsCodeHostProvider.approvalError(hostMessage: "You can't approve your own run.") as? CodeDeploymentApprovalError,
                       .selfApprovalNotAllowed)
        for (message, expected) in cases {
            transport = StubCodeHostTransport()
            transport.on(approvalsPath, method: "PATCH", status: 400, body: #"{"message":"\#(message)"}"#)

            let outcome = await makeHandler().handle(request())

            XCTAssertEqual(outcome, expected, message)
        }
    }

    func testAzureIsUnreachable() async {
        transport.on(approvalsPath, method: "PATCH", status: 503, body: "")

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .unreachable)
    }

    func testAnAccountOfAnotherHostIsUnavailable() async throws {
        let gitHub = CodeHostFixtures.account(.github, id: "az.1")
        try await storage.save(gitHub, id: gitHub.id)

        let outcome = await makeHandler().handle(request())

        XCTAssertEqual(outcome, .unavailable)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    // MARK: - Live Activity

    func testLiveActivityApprovalUsesTheStoredProjectId() async throws {
        await CIPushSubscriptionStore(storage: storage).save(CIPushSubscription(
            accountId: account.id, host: .azureDevOps, repositoryId: repositoryId, repositoryName: "fabrikam/Fabrikam/app",
            scope: .mine, hookId: "hook-1", hookURL: "https://relay.test/ci/azure/hook-1",
            enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: "repo-guid", externalProjectId: "project-guid"
        ))
        transport.on(approvalsPath, method: "PATCH", body: #"{"count":1,"value":[]}"#)
        let request = try XCTUnwrap(CIRunApprovalPerformer.request(for: CIRunApprovalAction(
            runKey: "az.1|\(repositoryId)|2710088", approvalJobId: "aab27959", verdict: .approve)))

        let outcome = await makeHandler().handle(request)

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(try patchBody().first?["approvalId"] as? String, "aab27959", "approvalJobId carries the Azure approval id")
    }

    func testLiveActivityApprovalFallsBackToTheProjectName() async throws {
        let byName = "/fabrikam/Fabrikam/_apis/pipelines/approvals"
        transport.on(byName, method: "PATCH", body: #"{"count":1,"value":[]}"#)
        let request = try XCTUnwrap(CIRunApprovalPerformer.request(for: CIRunApprovalAction(
            runKey: "az.1|\(repositoryId)|2710088", approvalJobId: "aab27959", verdict: .reject)))

        let outcome = await makeHandler().handle(request)

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(try patchBody(at: byName).first?["status"] as? String, "rejected")
    }

    func testProjectNameFromTheRepositoryId() {
        XCTAssertEqual(DeploymentApprovalHandler.azureProjectName(repositoryId: "azureDevOps:org/My Project/repo"), "My Project")
        XCTAssertNil(DeploymentApprovalHandler.azureProjectName(repositoryId: "azureDevOps:org/repo"))
        XCTAssertNil(DeploymentApprovalHandler.azureProjectName(repositoryId: "broken"))
    }

    // MARK: - Deep links

    func testAnAzureRepositoryResolvesFromTheRepositoryTurnedOnInPush() async throws {
        XCTAssertNil(CodeHostDeepLinkResolver.repository(fromId: repositoryId), "Its calls need the GUID: not from the id alone")
        await CIPushSubscriptionStore(storage: storage).save(CIPushSubscription(
            accountId: account.id, host: .azureDevOps, repositoryId: repositoryId, repositoryName: "fabrikam/Fabrikam/app",
            scope: .mine, hookId: "hook-1", hookURL: "https://relay.test/ci/azure/hook-1",
            enabledAt: Date(timeIntervalSince1970: 1_800_000_000), externalId: "repo-guid", externalProjectId: "project-guid"
        ))

        let route = await CodeHostDeepLinkResolver(storage: storage, featureFlags: .testing([:]))
            .route(for: .repository(accountId: account.id, repositoryId: repositoryId))

        guard case .codeRepositoryDetail(let repository, let resolvedAccount)? = route else { return XCTFail("Expected the repository, got \(String(describing: route))") }
        XCTAssertEqual(repository.externalId, "repo-guid")
        XCTAssertEqual(repository.fullPath, "fabrikam/Fabrikam/app")
        XCTAssertEqual(resolvedAccount.id, account.id)
    }

    // MARK: - Notices

    func testEveryFailureHasAnAzureNotice() {
        let failures: [DeploymentReviewOutcome] = [.notAllowed, .alreadyDecided, .unreachable, .unavailable, .selfApprovalNotAllowed]
        for outcome in failures {
            for state in [CodeDeploymentReviewState.approved, .rejected] {
                let text = LocalDeploymentReviewNotifier.text(for: outcome, state: state, host: .azureDevOps)
                XCTAssertNotNil(text, "\(outcome)")
                XCTAssertFalse(text?.body.contains("GitHub") ?? true, "\(outcome)")
                XCTAssertFalse(text?.body.contains("GitLab") ?? true, "\(outcome)")
            }
        }
        XCTAssertNil(LocalDeploymentReviewNotifier.text(for: .reviewed(count: 1), state: .approved, host: .azureDevOps))
        XCTAssertTrue(LocalDeploymentReviewNotifier.text(for: .notAllowed, state: .approved, host: .azureDevOps)?.body
            .contains("Build (Read & execute)") ?? false)
    }
}
