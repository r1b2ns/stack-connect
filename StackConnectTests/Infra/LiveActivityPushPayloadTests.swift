import XCTest
@testable import StackConnect

/// The shared contract with the relay (plan `push-subscription.md` §2.4):
/// the `attributes` and `content-state` the relay sends in a push-to-start
/// or update must decode the way ActivityKit decodes them, a plain
/// `JSONDecoder()`: Dates with the default `.deferredToDate` strategy, i.e.
/// seconds since 2001-01-01 00:00:00 UTC (not 1970). The relay repository
/// encodes the same fixture (`test/fixtures/content-state-sample.json`):
/// change both together.
final class LiveActivityPushPayloadTests: XCTestCase {

    /// Identical to the relay's `test/fixtures/content-state-sample.json`.
    private let payload = #"""
    {
      "attributes-type": "CIRunActivityAttributes",
      "attributes": {
        "runKey": "7C4F2B9E-3A1D-4E8B-9F6A-2D5C8E1B0A47|github:trailhead-labs/trailhead-ios|13579246801",
        "accountId": "7C4F2B9E-3A1D-4E8B-9F6A-2D5C8E1B0A47",
        "repositoryId": "github:trailhead-labs/trailhead-ios",
        "runId": "13579246801",
        "host": "github",
        "repositoryName": "trailhead-labs/trailhead-ios",
        "workflowName": "Release",
        "ref": "release/3.2",
        "runNumber": "#808",
        "deepLink": "stackconnect://run/7C4F2B9E%252D3A1D%252D4E8B%252D9F6A%252D2D5C8E1B0A47/github%253Atrailhead%252Dlabs%252Ftrailhead%252Dios/13579246801?source=widget",
        "title": "Release #808",
        "triggerLine": "push by avery on release/3.2",
        "repositoryShortName": "trailhead-ios"
      },
      "content-state": {
        "phase": "running",
        "currentStep": "build",
        "stepIndex": 2,
        "stepCount": 4,
        "completedFraction": 0.25,
        "startedAt": 818690530,
        "expectedEndAt": 818691640,
        "updatedAt": 818690975,
        "stages": [
          { "title": "checkout", "tone": "done", "isHighlighted": false, "isActive": false },
          { "title": "build", "tone": "running", "isHighlighted": true, "isActive": true },
          { "title": "test", "tone": "pending", "isHighlighted": false, "isActive": false },
          { "title": "deploy", "tone": "pending", "isHighlighted": false, "isActive": false }
        ],
        "currentStage": "build",
        "currentJob": "build_app",
        "stagesLabel": "build, stage 2 of 4"
      }
    }
    """#

    private struct Envelope: Decodable {
        let attributesType: String
        let attributes: CIRunActivityAttributes
        let contentState: CIRunActivityAttributes.ContentState

        enum CodingKeys: String, CodingKey {
            case attributesType = "attributes-type"
            case attributes
            case contentState = "content-state"
        }
    }

    func test_pushPayload_decodesWithActivityKitDefaultDecoder() throws {
        // ActivityKit decodes with a default-configured JSONDecoder.
        let decoder = JSONDecoder()
        let envelope = try decoder.decode(Envelope.self, from: Data(payload.utf8))

        XCTAssertEqual(envelope.attributesType, String(describing: CIRunActivityAttributes.self))

        let attributes = envelope.attributes
        XCTAssertEqual(attributes.runKey, CIRunActivityAttributes.runKey(
            accountId: "7C4F2B9E-3A1D-4E8B-9F6A-2D5C8E1B0A47",
            repositoryId: "github:trailhead-labs/trailhead-ios",
            runId: "13579246801"
        ))
        XCTAssertEqual(attributes.host, .github)
        XCTAssertEqual(attributes.workflowName, "Release")
        XCTAssertEqual(attributes.ref, "release/3.2")
        XCTAssertEqual(attributes.runNumber, "#808")
        XCTAssertEqual(attributes.displayTitle, "Release #808")
        XCTAssertEqual(attributes.footerLine, "GitHub · trailhead-ios")
        XCTAssertEqual(attributes.deepLink.scheme, "stackconnect")

        let state = envelope.contentState
        XCTAssertEqual(state.phase, .running)
        XCTAssertFalse(state.isFinal)
        XCTAssertEqual(state.currentStep, "build")
        XCTAssertEqual(state.stepIndex, 2)
        XCTAssertEqual(state.stepCount, 4)
        XCTAssertEqual(state.completedFraction, 0.25)
        XCTAssertNil(state.finishedAt)
        XCTAssertEqual(state.knownStages.map(\.title), ["checkout", "build", "test", "deploy"])
        XCTAssertEqual(state.knownStages.map(\.tone), [.done, .running, .pending, .pending])
        XCTAssertEqual(state.knownStages.filter(\.isHighlighted).map(\.title), ["build"])

        // Dates: seconds since 2001-01-01 (`.deferredToDate`).
        let iso = ISO8601DateFormatter()
        XCTAssertEqual(state.startedAt, iso.date(from: "2026-12-11T14:02:10Z"))
        XCTAssertEqual(state.updatedAt, iso.date(from: "2026-12-11T14:09:35Z"))
        XCTAssertEqual(state.expectedEndAt, iso.date(from: "2026-12-11T14:20:40Z"))
    }

    /// A GitLab pipeline as the relay starts it (`src/ci/gitlab.ts`): host
    /// "gitlab", the run number is the pipeline's `iid`, one stage per job
    /// and a blocking manual job waiting for approval. Same shape as
    /// GitHub's.
    func test_gitLabPushPayload_decodes() throws {
        let gitlab = #"""
        {
          "attributes-type": "CIRunActivityAttributes",
          "attributes": {
            "runKey": "acc|gitlab:gitlab-org/gitlab-test|31",
            "accountId": "acc",
            "repositoryId": "gitlab:gitlab-org/gitlab-test",
            "runId": "31",
            "host": "gitlab",
            "repositoryName": "gitlab-org/gitlab-test",
            "workflowName": "Pipeline for branch: master",
            "ref": "master",
            "runNumber": "#3",
            "deepLink": "stackconnect://run/acc/gitlab%253Agitlab%252Dorg%252Fgitlab%252Dtest/31",
            "title": "Pipeline for branch: master #3",
            "triggerLine": "push by root on master",
            "repositoryShortName": "gitlab-test"
          },
          "content-state": {
            "phase": "waitingForApproval",
            "currentStep": "production",
            "stepIndex": 3,
            "stepCount": 3,
            "completedFraction": 0.6666666666666666,
            "startedAt": 818690530,
            "updatedAt": 818690975,
            "stages": [
              { "title": "build-image", "tone": "done", "isHighlighted": false, "isActive": false },
              { "title": "test-image", "tone": "done", "isHighlighted": false, "isActive": false },
              { "title": "production", "tone": "attention", "isHighlighted": true, "isActive": false }
            ],
            "currentStage": "deploy",
            "currentJob": "production",
            "stagesLabel": "deploy, stage 3 of 3"
          }
        }
        """#
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(gitlab.utf8))

        XCTAssertEqual(envelope.attributes.host, .gitlab)
        XCTAssertEqual(envelope.attributes.runNumber, "#3")
        XCTAssertEqual(envelope.attributes.footerLine, "GitLab · gitlab-test")
        XCTAssertEqual(envelope.attributes.runKey, CIRunActivityAttributes.runKey(accountId: "acc", repositoryId: "gitlab:gitlab-org/gitlab-test",
                                                                                  runId: "31"))
        XCTAssertEqual(envelope.contentState.phase, .waitingForApproval)
        XCTAssertFalse(envelope.contentState.isFinal)
        XCTAssertNil(envelope.contentState.expectedEndAt)
        XCTAssertEqual(envelope.contentState.knownStages.map(\.tone), [.done, .done, .attention])
    }

    func test_contentState_roundTripsThroughDefaultCoders() throws {
        let state = try JSONDecoder().decode(Envelope.self, from: Data(payload.utf8)).contentState
        let data = try JSONEncoder().encode(state)
        XCTAssertEqual(try JSONDecoder().decode(CIRunActivityAttributes.ContentState.self, from: data), state)
    }
}
