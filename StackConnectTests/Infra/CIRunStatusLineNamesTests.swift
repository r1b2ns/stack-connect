import XCTest
@testable import StackConnect

/// The CI run Live Activity's status line (`CIRunStatusLine`) under the stage
/// strip must not repeat the stage the strip already names (seen on a device
/// with an Azure DevOps run: "✈️ Preflight App Store C…" on the strip and
/// again in "✈️ Preflight App Store C… · 0:22").
final class CIRunStatusLineNamesTests: XCTestCase {

    private typealias State = CIRunActivityAttributes.ContentState

    private func makeState(phase: CIRunActivityAttributes.Phase = .running,
                           currentStep: String? = nil,
                           stages: [StackStageStrip.Stage]? = nil,
                           currentStage: String? = nil,
                           currentJob: String? = nil) -> State {
        State(phase: phase, currentStep: currentStep, updatedAt: .now,
              stages: stages, currentStage: currentStage, currentJob: currentJob)
    }

    private let azureStage = "✈️ Preflight App Store Connect"
    private var azureStages: [StackStageStrip.Stage] {
        [.init(title: "🔨 Build", tone: .done),
         .init(title: azureStage, tone: .running, isHighlighted: true, isActive: true),
         .init(title: "…", tone: .pending)]
    }

    // MARK: - With the stage strip

    func test_withStrip_stageAlone_showsNoName() {
        let state = makeState(currentStep: azureStage, stages: azureStages, currentStage: azureStage)

        XCTAssertTrue(state.showsStageStrip)
        XCTAssertEqual(state.statusLineNames(showsStageStrip: true), [])
    }

    func test_withStrip_jobDifferentFromStage_showsJobOnly() {
        let state = makeState(stages: azureStages, currentStage: "build", currentJob: "build_app")

        XCTAssertEqual(state.statusLineNames(showsStageStrip: true), ["build_app"])
    }

    func test_withStrip_jobEqualToStage_isDropped() {
        let state = makeState(currentStep: azureStage, stages: azureStages,
                              currentStage: azureStage, currentJob: azureStage)

        XCTAssertEqual(state.statusLineNames(showsStageStrip: true), [])
    }

    func test_withStrip_jobEqualToHighlightedStage_isDropped_whenCurrentStageUnknown() {
        let state = makeState(stages: azureStages, currentJob: azureStage)

        XCTAssertEqual(state.statusLineNames(showsStageStrip: true), [])
    }

    func test_withStrip_currentStepOnly_isNotRepeated() {
        let state = makeState(currentStep: azureStage, stages: azureStages)

        XCTAssertEqual(state.statusLineNames(showsStageStrip: true), [])
    }

    // MARK: - Without the stage strip

    func test_withoutStrip_keepsStageAndJob() {
        let state = makeState(currentStage: "build", currentJob: "build_app")

        XCTAssertFalse(state.showsStageStrip)
        XCTAssertEqual(state.statusLineNames(showsStageStrip: false), ["build", "build_app"])
    }

    func test_withoutStrip_jobEqualToStage_isDropped() {
        let state = makeState(currentStage: azureStage, currentJob: azureStage)

        XCTAssertEqual(state.statusLineNames(showsStageStrip: false), [azureStage])
    }

    func test_withoutStrip_fallsBackToCurrentStep() {
        let state = makeState(currentStep: "Run UI tests")

        XCTAssertEqual(state.statusLineNames(showsStageStrip: false), ["Run UI tests"])
    }

    func test_layoutWithoutStrip_keepsStageName_evenWhenStagesAreKnown() {
        let state = makeState(stages: azureStages, currentStage: azureStage, currentJob: azureStage)

        XCTAssertEqual(state.statusLineNames(showsStageStrip: false), [azureStage])
    }

    func test_emptyNames_areIgnored() {
        let state = makeState(currentStep: "  ", currentStage: "", currentJob: " ")

        XCTAssertEqual(state.statusLineNames(showsStageStrip: false), [])
    }

    // MARK: - Final

    func test_final_showsNoName() {
        let state = makeState(phase: .succeeded, stages: azureStages, currentStage: "build", currentJob: "build_app")

        XCTAssertEqual(state.statusLineNames(showsStageStrip: true), [])
        XCTAssertEqual(state.statusLineNames(showsStageStrip: false), [])
    }

    // MARK: - Azure DevOps "…" stage

    /// The relay closes a running Azure DevOps run's strip with a "…" stage
    /// (more to come) and sends no `stepCount`.
    func test_azurePayload_withPlaceholderStage_andNoStepCount_decodes() throws {
        let json = #"""
        {
          "phase": "running",
          "currentStep": "✈️ Preflight App Store Connect",
          "startedAt": 818690530,
          "updatedAt": 818690552,
          "stages": [
            { "title": "🔨 Build", "tone": "done", "isHighlighted": false, "isActive": false },
            { "title": "✈️ Preflight App Store Connect", "tone": "running", "isHighlighted": true, "isActive": true },
            { "title": "…", "tone": "pending", "isHighlighted": false, "isActive": false }
          ],
          "currentStage": "✈️ Preflight App Store Connect",
          "currentJob": "✈️ Preflight App Store Connect",
          "stagesLabel": "✈️ Preflight App Store Connect, stage 2"
        }
        """#
        let state = try JSONDecoder().decode(State.self, from: Data(json.utf8))

        XCTAssertNil(state.stepCount)
        XCTAssertNil(state.stepIndex)
        XCTAssertEqual(state.knownStages.count, 3)
        let segments = StackStageStrip.segments(state.knownStages)
        XCTAssertEqual(segments.map(\.title), ["🔨 Build", azureStage, "…"])
        XCTAssertEqual(segments.map(\.id), ["0", "1", "2"])
        XCTAssertEqual(segments.last?.isHighlighted, false)
        XCTAssertEqual(state.statusLineNames(showsStageStrip: state.showsStageStrip), [])
    }
}
