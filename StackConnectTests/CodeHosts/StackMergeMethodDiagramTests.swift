import XCTest
@testable import StackConnect

/// The merge sheet's method diagram: each method's scene (what appears,
/// fades or moves), the method → diagram mapping, Reduce Motion, and the
/// picker's short "Merge" label.
final class StackMergeMethodDiagramTests: XCTestCase {

    private typealias Scene = StackMergeDiagramScene

    // MARK: Mapping

    func testEveryMergeMethodMapsToItsDiagram() {
        XCTAssertEqual(CodeMergeMethod.merge.diagramKind, .mergeCommit)
        XCTAssertEqual(CodeMergeMethod.squash.diagramKind, .squash)
        XCTAssertEqual(CodeMergeMethod.rebase.diagramKind, .rebase)
        XCTAssertEqual(CodeMergeMethod.rebaseMerge.diagramKind, .semiLinear)
        XCTAssertEqual(CodeMergeMethod.fastForward.diagramKind, .fastForward)
    }

    func testEveryKindBuildsItsOwnConsistentScene() {
        for kind in StackMergeDiagramKind.allCases {
            let scene = Scene.scene(for: kind)
            XCTAssertEqual(scene.kind, kind)
            XCTAssertEqual(Set(scene.nodes.map(\.id)).count, scene.nodes.count, "\(kind): duplicate node")
            for edge in scene.edges {
                XCTAssertNotNil(scene.node(edge.from), "\(kind): edge \(edge.id) starts nowhere")
                XCTAssertNotNil(scene.node(edge.to), "\(kind): edge \(edge.id) ends nowhere")
            }
        }
    }

    // MARK: Scenes

    func testMergeCommitAddsAHollowMergeCommitLast() throws {
        let scene = Scene.scene(for: .mergeCommit)
        let merge = try XCTUnwrap(scene.node("M"))
        XCTAssertTrue(merge.isRing)
        XCTAssertEqual(merge.before.opacity, 0)
        XCTAssertEqual(merge.after.opacity, 1)
        XCTAssertEqual(merge.after.point.lane, .target)
        XCTAssertEqual(merge.delay, scene.lastDelay)
        // The branch stays, and curves up into M.
        XCTAssertEqual(scene.node("D")?.after.opacity, 1)
        let join = try XCTUnwrap(scene.edges.first { $0.from == "D" && $0.to == "M" })
        XCTAssertEqual(join.before.trim, 0)
        XCTAssertEqual(join.after.trim, 1)
    }

    func testSquashFadesTheBranchAndAddsOneSolidCommit() {
        let scene = Scene.scene(for: .squash)
        XCTAssertEqual(scene.node("C")?.after.opacity, Scene.replacedOpacity)
        XCTAssertEqual(scene.node("D")?.after.opacity, Scene.replacedOpacity)
        let added = scene.nodes.filter { $0.motion == .pop }
        XCTAssertEqual(added.map(\.id), ["S"])
        XCTAssertEqual(added.first?.isRing, false)
        XCTAssertEqual(added.first?.after.point.lane, .target)
    }

    func testRebaseReplaysTheCommitsOnTheTargetWithoutAMergeCommit() {
        let scene = Scene.scene(for: .rebase)
        let added = scene.nodes.filter { $0.motion == .pop }
        XCTAssertEqual(added.map(\.id), ["C'", "D'"])
        XCTAssertTrue(added.allSatisfy { !$0.isRing && $0.after.point.lane == .target })
        XCTAssertLessThan(added[0].delay, added[1].delay, "C' pops before D'")
        XCTAssertEqual(scene.node("C")?.after.opacity, Scene.replacedOpacity)
    }

    func testSemiLinearRebasesOntoTheTipThenAddsAMergeCommitLast() throws {
        let scene = Scene.scene(for: .semiLinear)
        XCTAssertEqual(scene.node("C")?.after.opacity, Scene.replacedOpacity)
        let tip = try XCTUnwrap(scene.node("E"))
        XCTAssertTrue(scene.edges.contains { $0.from == "E" && $0.to == "C'" && $0.motion == .draw })
        XCTAssertEqual(scene.node("C'")?.after.point.lane, .source)
        XCTAssertGreaterThan(scene.node("C'")?.after.point.x ?? 0, tip.after.point.x)
        let merge = try XCTUnwrap(scene.node("M"))
        XCTAssertTrue(merge.isRing)
        XCTAssertEqual(merge.delay, scene.lastDelay)
    }

    func testFastForwardMovesTheCommitsOntoTheTargetWithoutANewCommit() {
        let scene = Scene.scene(for: .fastForward)
        XCTAssertFalse(scene.nodes.contains { $0.motion == .pop || $0.isRing })
        for id in ["C", "D"] {
            XCTAssertEqual(scene.node(id)?.before.point.lane, .source)
            XCTAssertEqual(scene.node(id)?.after.point.lane, .target)
        }
    }

    // MARK: Reduce Motion

    func testReduceMotionOpensOnTheFinalStateWithoutAnimating() {
        XCTAssertEqual(Scene.initialPhase(reduceMotion: true), .after)
        XCTAssertFalse(Scene.animates(reduceMotion: true))
        XCTAssertEqual(Scene.initialPhase(reduceMotion: false), .before)
        XCTAssertTrue(Scene.animates(reduceMotion: false))
    }

    // MARK: Label

    func testThePickersMergeSegmentIsTheShortName() {
        XCTAssertEqual(CodeMergeCopy.methodTitle(.merge, host: .azureDevOps), "Merge")
        XCTAssertEqual(CodeMergeCopy.methodTitle(.merge, host: .gitlab), "Merge")
    }
}
