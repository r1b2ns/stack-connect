import XCTest
@testable import StackConnect

@MainActor
private final class RecordingApprovalHandler: DeploymentApprovalHandling {
    private(set) var requests: [DeploymentReviewRequest] = []
    var outcome: DeploymentReviewOutcome = .reviewed(count: 1)
    /// Runs while the review is "sent" (a relay push arriving meanwhile).
    var onHandle: (() -> Void)?

    func handle(_ request: DeploymentReviewRequest) async -> DeploymentReviewOutcome {
        requests.append(request)
        onHandle?()
        return outcome
    }
}

/// The run's Live Activities, in memory (`CIRunActivityUpdating`).
@MainActor
private final class FakeCIRunActivityUpdater: CIRunActivityUpdating {
    var states: [String: CIRunActivityAttributes.ContentState] = [:]
    private(set) var updates: [CIRunActivityAttributes.ContentState] = []

    func state(runKey: String) -> CIRunActivityAttributes.ContentState? { states[runKey] }

    func update(runKey: String, to state: CIRunActivityAttributes.ContentState) async {
        guard states[runKey] != nil else { return }
        states[runKey] = state
        updates.append(state)
    }
}

/// The CI run Live Activity's Approve / Reject: the content state's
/// `approvalJobId` (relay contract), when the buttons show, the run key
/// parsing, the intents' parameters, and the request a tap hands to
/// `DeploymentApprovalHandler` (GitHub: the run; GitLab: the pipeline and
/// its waiting job), with analytics source `live_activity`.
@MainActor
final class CIRunLiveActivityApprovalTests: XCTestCase {

    private let gitHubKey = "7C4F2B9E-3A1D-4E8B-9F6A-2D5C8E1B0A47|github:octo/hello|123"
    private let gitLabKey = "gl.1|gitlab:group/sub/app|4567"
    private let azureKey = "az.1|azureDevOps:fabrikam/Fabrikam/app|2710088"

    // MARK: - Content state

    private func state(_ json: String) throws -> CIRunActivityAttributes.ContentState {
        try JSONDecoder().decode(CIRunActivityAttributes.ContentState.self, from: Data(json.utf8))
    }

    func testContentStateDecodesTheApprovalJobId() throws {
        let decoded = try state(#"{"phase":"waitingForApproval","updatedAt":818690975,"approvalJobId":"380"}"#)

        XCTAssertEqual(decoded.phase, .waitingForApproval)
        XCTAssertEqual(decoded.approvalJobId, "380")
    }

    func testContentStateWithoutTheApprovalJobIdStillDecodes() throws {
        // Written by a relay before the field existed.
        let decoded = try state(#"{"phase":"waitingForApproval","updatedAt":818690975}"#)

        XCTAssertNil(decoded.approvalJobId)
        XCTAssertEqual(decoded.phase, .waitingForApproval)
    }

    func testContentStateRoundTripsTheApprovalJobId() throws {
        var original = try state(#"{"phase":"running","updatedAt":818690975}"#)
        original.approvalJobId = "42"

        let decoded = try JSONDecoder().decode(CIRunActivityAttributes.ContentState.self, from: JSONEncoder().encode(original))

        XCTAssertEqual(decoded, original)
    }

    // MARK: - When the buttons show

    func testApprovalActionsShowOnlyWhileWaitingForApprovalAndCurrent() throws {
        let waiting = try state(#"{"phase":"waitingForApproval","updatedAt":0}"#)
        XCTAssertTrue(waiting.showsApprovalActions(isStale: false))
        XCTAssertFalse(waiting.showsApprovalActions(isStale: true), "A stale state may show a decision already taken")

        for phase in ["queued", "running", "succeeded", "failed", "cancelled", "finished"] {
            let other = try state(#"{"phase":""# + phase + #"","updatedAt":0}"#)
            XCTAssertFalse(other.showsApprovalActions(isStale: false), phase)
        }
    }

    // MARK: - Run key

    func testRunKeySplitsIntoAccountRepositoryAndRun() throws {
        let run = try XCTUnwrap(CIRunApprovalAction(runKey: gitLabKey, approvalJobId: nil, verdict: .approve).run)

        XCTAssertEqual(run.accountId, "gl.1")
        XCTAssertEqual(run.repositoryId, "gitlab:group/sub/app")
        XCTAssertEqual(run.runId, "4567")
    }

    func testMalformedRunKeysAreRefused() {
        for key in ["", "a|b", "|github:o/r|1", "a|github:o/r|", "a||1", "plain"] {
            XCTAssertNil(CIRunApprovalAction(runKey: key, approvalJobId: nil, verdict: .approve).run, key)
        }
    }

    func testRunKeyMatchesTheAttributesKey() throws {
        let key = CIRunActivityAttributes.runKey(accountId: "a", repositoryId: "github:o/r", runId: "9")
        let run = try XCTUnwrap(CIRunApprovalAction(runKey: key, approvalJobId: nil, verdict: .reject).run)

        XCTAssertEqual([run.accountId, run.repositoryId, run.runId], ["a", "github:o/r", "9"])
    }

    // MARK: - Intents

    func testIntentsCarryTheRunAndTheWaitingJob() {
        let approve = ApproveCIRunDeploymentIntent(runKey: gitLabKey, approvalJobId: "380")
        let reject = RejectCIRunDeploymentIntent(runKey: gitHubKey, approvalJobId: nil)

        XCTAssertEqual(approve.runKey, gitLabKey)
        XCTAssertEqual(approve.approvalJobId, "380")
        XCTAssertEqual(reject.runKey, gitHubKey)
        XCTAssertNil(reject.approvalJobId)
    }

    func testIntentsNeedTheIPhoneUnlockedAndStayOutOfShortcuts() {
        XCTAssertEqual(ApproveCIRunDeploymentIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(RejectCIRunDeploymentIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertFalse(ApproveCIRunDeploymentIntent.isDiscoverable)
        XCTAssertFalse(RejectCIRunDeploymentIntent.isDiscoverable)
        XCTAssertFalse(ApproveCIRunDeploymentIntent.openAppWhenRun)
        XCTAssertFalse(RejectCIRunDeploymentIntent.openAppWhenRun)
    }

    // MARK: - Request

    func testGitHubApproveReviewsTheRunInEveryEnvironmentTheUserMayApprove() async throws {
        let handler = RecordingApprovalHandler()
        let performer = CIRunApprovalPerformer(handler: handler, activities: FakeCIRunActivityUpdater())

        let outcome = await performer.perform(CIRunApprovalAction(runKey: gitHubKey, approvalJobId: "999", verdict: .approve))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        let request = try XCTUnwrap(handler.requests.first)
        XCTAssertEqual(request.accountId, "7C4F2B9E-3A1D-4E8B-9F6A-2D5C8E1B0A47")
        XCTAssertEqual(request.repositoryId, "github:octo/hello")
        XCTAssertEqual(request.runId, "123")
        XCTAssertNil(request.environment, "The handler picks every environment the user may approve")
        XCTAssertEqual(request.state, .approved)
        XCTAssertNil(request.gitLab)
        XCTAssertNil(request.approvalJobId, "GitHub reviews the run, not a job")
        XCTAssertEqual(request.source, .liveActivity)
    }

    func testGitLabRejectNamesThePipelineAndItsWaitingJob() async throws {
        let handler = RecordingApprovalHandler()
        handler.outcome = .manualActionOnly
        let performer = CIRunApprovalPerformer(handler: handler, activities: FakeCIRunActivityUpdater())

        let outcome = await performer.perform(CIRunApprovalAction(runKey: gitLabKey, approvalJobId: "380", verdict: .reject))

        XCTAssertEqual(outcome, .manualActionOnly, "The handler's outcome is returned")
        let request = try XCTUnwrap(handler.requests.first)
        XCTAssertEqual(request.accountId, "gl.1")
        XCTAssertEqual(request.repositoryId, "gitlab:group/sub/app")
        XCTAssertEqual(request.runId, "4567")
        XCTAssertEqual(request.host, .gitlab)
        XCTAssertEqual(request.approvalJobId, "380")
        XCTAssertNil(request.gitLab, "The handler looks the deployment up")
        XCTAssertEqual(request.state, .rejected)
        XCTAssertEqual(request.source, .liveActivity)
    }

    func testGitLabWithoutAJobLooksUpThePipeline() throws {
        let request = try XCTUnwrap(CIRunApprovalPerformer.request(for: CIRunApprovalAction(runKey: gitLabKey, approvalJobId: "", verdict: .approve)))

        XCTAssertNil(request.approvalJobId)
        XCTAssertEqual(request.runId, "4567")
    }

    func testAzureDevOpsApproveSendsTheApprovalIdOfTheRun() async throws {
        let handler = RecordingApprovalHandler()
        let performer = CIRunApprovalPerformer(handler: handler, activities: FakeCIRunActivityUpdater())

        let outcome = await performer.perform(CIRunApprovalAction(runKey: azureKey, approvalJobId: "aab27959", verdict: .approve))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        let request = try XCTUnwrap(handler.requests.first)
        XCTAssertEqual(request.accountId, "az.1")
        XCTAssertEqual(request.repositoryId, "azureDevOps:fabrikam/Fabrikam/app")
        XCTAssertEqual(request.runId, "2710088")
        XCTAssertEqual(request.host, .azureDevOps)
        XCTAssertEqual(request.approvalJobId, "aab27959", "The relay's approvalJobId carries the Azure approval id")
        XCTAssertNil(request.azure, "The handler finds the project")
        XCTAssertEqual(request.state, .approved)
        XCTAssertEqual(request.source, .liveActivity)
    }

    func testAzureDevOpsTapShowsSubmittingAndPutsTheButtonsBackOnFailure() async throws {
        let handler = RecordingApprovalHandler()
        let activities = FakeCIRunActivityUpdater()
        let waiting = try waitingState()
        activities.states[azureKey] = waiting
        var stateWhileSending: CIRunActivityAttributes.ContentState?
        handler.onHandle = { stateWhileSending = activities.states[self.azureKey] }
        let performer = CIRunApprovalPerformer(handler: handler, activities: activities)

        let rejected = await performer.perform(CIRunApprovalAction(runKey: azureKey, approvalJobId: "aab27959", verdict: .reject))

        XCTAssertEqual(rejected, .reviewed(count: 1))
        XCTAssertEqual(stateWhileSending?.submittingVerdict, .reject, "Rejecting… shows before the call")
        XCTAssertEqual(activities.states[azureKey], waiting.submitting(.reject), "Left for the relay's next push")

        activities.states[azureKey] = waiting
        handler.outcome = .notAllowed
        let failed = await performer.perform(CIRunApprovalAction(runKey: azureKey, approvalJobId: "aab27959", verdict: .approve))

        XCTAssertEqual(failed, .notAllowed)
        XCTAssertEqual(activities.states[azureKey], waiting, "Approve / Reject shown again")
    }

    func testAzureDevOpsWithoutAnApprovalIdAndMalformedKeysAreNotSent() async {
        let handler = RecordingApprovalHandler()
        let performer = CIRunApprovalPerformer(handler: handler, activities: FakeCIRunActivityUpdater())

        let azure = await performer.perform(CIRunApprovalAction(runKey: "a|azureDevOps:org/project/repo|1", approvalJobId: nil, verdict: .approve))
        let malformed = await performer.perform(CIRunApprovalAction(runKey: "broken", approvalJobId: nil, verdict: .approve))

        XCTAssertEqual(azure, .unavailable)
        XCTAssertEqual(malformed, .unavailable)
        XCTAssertTrue(handler.requests.isEmpty)
    }

    func testNotificationRequestsKeepTheNotificationSource() {
        let request = DeploymentReviewRequest(accountId: "a", repositoryId: "github:o/r", runId: "1", environment: nil, state: .approved)

        XCTAssertEqual(request.source, .notification)
        XCTAssertNil(request.approvalJobId)
    }

    // MARK: - Submitting state

    private func waitingState() throws -> CIRunActivityAttributes.ContentState {
        try state(#"{"phase":"waitingForApproval","updatedAt":818690975,"approvalJobId":"380"}"#)
    }

    func testSubmittingStateIsNeverSentByTheRelayAndDecodesAsNil() throws {
        // The relay's content-state has no such key: its next push replaces
        // the local "submitting" state.
        let decoded = try waitingState()

        XCTAssertNil(decoded.submittingVerdict)
        XCTAssertTrue(decoded.showsApprovalActions(isStale: false))
        XCTAssertFalse(decoded.showsSubmission)
    }

    func testSubmittingStateHidesTheButtonsAndRoundTrips() throws {
        let submitting = try waitingState().submitting(.reject)

        XCTAssertFalse(submitting.showsApprovalActions(isStale: false))
        XCTAssertTrue(submitting.showsSubmission)
        XCTAssertEqual(submitting.submittingVerdict, .reject)
        let decoded = try JSONDecoder().decode(CIRunActivityAttributes.ContentState.self, from: JSONEncoder().encode(submitting))
        XCTAssertEqual(decoded, submitting)
    }

    func testTapShowsSubmittingBeforeTheReviewIsSentAndLeavesItOnSuccess() async throws {
        let handler = RecordingApprovalHandler()
        let activities = FakeCIRunActivityUpdater()
        let waiting = try waitingState()
        activities.states[gitLabKey] = waiting
        var stateWhileSending: CIRunActivityAttributes.ContentState?
        handler.onHandle = { stateWhileSending = activities.states[self.gitLabKey] }
        let performer = CIRunApprovalPerformer(handler: handler, activities: activities)

        let outcome = await performer.perform(CIRunApprovalAction(runKey: gitLabKey, approvalJobId: "380", verdict: .approve))

        XCTAssertEqual(outcome, .reviewed(count: 1))
        XCTAssertEqual(stateWhileSending?.submittingVerdict, .approve, "Shown before the handler runs")
        XCTAssertEqual(activities.states[gitLabKey], waiting.submitting(.approve), "Left for the relay's next push")
        XCTAssertEqual(activities.updates.count, 1)
    }

    func testFailedReviewPutsTheButtonsBack() async throws {
        for failure: DeploymentReviewOutcome in [.unreachable, .notAllowed, .unavailable, .alreadyDecided, .manualActionOnly] {
            let handler = RecordingApprovalHandler()
            handler.outcome = failure
            let activities = FakeCIRunActivityUpdater()
            let waiting = try waitingState()
            activities.states[gitHubKey] = waiting
            let performer = CIRunApprovalPerformer(handler: handler, activities: activities)

            let outcome = await performer.perform(CIRunApprovalAction(runKey: gitHubKey, approvalJobId: nil, verdict: .reject))

            XCTAssertEqual(outcome, failure)
            XCTAssertEqual(activities.updates, [waiting.submitting(.reject), waiting], "\(failure)")
            XCTAssertEqual(activities.states[gitHubKey], waiting)
            XCTAssertTrue(activities.states[gitHubKey]?.showsApprovalActions(isStale: false) ?? false)
        }
    }

    func testFailureDoesNotOverwriteARelayPushThatArrivedMeanwhile() async throws {
        let handler = RecordingApprovalHandler()
        handler.outcome = .unreachable
        let activities = FakeCIRunActivityUpdater()
        activities.states[gitHubKey] = try waitingState()
        let fromRelay = try state(#"{"phase":"running","updatedAt":818691000}"#)
        handler.onHandle = { activities.states[self.gitHubKey] = fromRelay }
        let performer = CIRunApprovalPerformer(handler: handler, activities: activities)

        _ = await performer.perform(CIRunApprovalAction(runKey: gitHubKey, approvalJobId: nil, verdict: .approve))

        XCTAssertEqual(activities.states[gitHubKey], fromRelay)
    }

    func testNoActivityOrNotWaitingIsLeftAlone() async throws {
        let handler = RecordingApprovalHandler()
        handler.outcome = .unreachable
        let activities = FakeCIRunActivityUpdater()
        activities.states[gitLabKey] = try state(#"{"phase":"running","updatedAt":0}"#)
        let performer = CIRunApprovalPerformer(handler: handler, activities: activities)

        _ = await performer.perform(CIRunApprovalAction(runKey: gitLabKey, approvalJobId: nil, verdict: .approve))
        _ = await performer.perform(CIRunApprovalAction(runKey: gitHubKey, approvalJobId: nil, verdict: .approve))

        XCTAssertTrue(activities.updates.isEmpty)
        XCTAssertEqual(handler.requests.count, 2, "The review is still sent")
    }
}
