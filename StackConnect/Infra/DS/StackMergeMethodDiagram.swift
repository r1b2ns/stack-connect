import SwiftUI

// MARK: - Kind

/// What a merge method does to the history, as `StackMergeMethodDiagram`
/// draws it (in the manner of Azure DevOps' merge type diagrams).
enum StackMergeDiagramKind: String, CaseIterable, Hashable, Sendable {
    /// A merge commit joins the branch into the target.
    case mergeCommit
    /// The branch's commits become one commit on the target.
    case squash
    /// The commits are replayed on the target, no merge commit.
    case rebase
    /// Rebased onto the target's tip, then a merge commit.
    case semiLinear
    /// The target simply moves forward to the branch.
    case fastForward
}

// MARK: - Scene (pure model)

/// The diagram's graph: commits (nodes) and the lines between them (edges),
/// each with how it looks BEFORE the merge and AFTER it, and when it changes.
/// Pure data, so the mapping per method and the Reduce Motion choice are
/// unit tested without rendering.
struct StackMergeDiagramScene: Equatable {

    /// Which branch a point sits on: the target (top) or the source (bottom).
    enum Lane: Equatable {
        case target
        case source
    }

    /// The color family: target commits are gray, the branch's accent blue.
    enum Role: Equatable {
        case target
        case source
    }

    /// The animation's two ends.
    enum Phase: Equatable {
        case before
        case after
    }

    /// How a change runs, which picks its timing curve.
    enum Motion: Equatable {
        /// Never changes.
        case none
        /// A line drawn from its start (trim 0 → 1).
        case draw
        /// A commit popping in with a spring.
        case pop
        /// Fading to the "replaced" opacity.
        case fade
        /// Moving to another lane.
        case move
    }

    /// A place in the graph: `x` in the 340-point design width, and a lane.
    struct Point: Equatable {
        let x: Double
        let lane: Lane
    }

    struct NodeLook: Equatable {
        var point: Point
        var scale: Double
        var opacity: Double
    }

    struct Node: Identifiable, Equatable {
        let id: String
        let role: Role
        /// A hollow ring (a merge commit) rather than a solid dot.
        let isRing: Bool
        let before: NodeLook
        let after: NodeLook
        let motion: Motion
        /// Seconds after the AFTER phase starts.
        let delay: Double

        func look(in phase: Phase) -> NodeLook { phase == .before ? before : after }
    }

    struct EdgeLook: Equatable {
        /// How much of the line is drawn, 0...1.
        var trim: Double
        var opacity: Double
    }

    /// A line between two commits, following them when they move. Between
    /// lanes it is a cubic curve with horizontal tangents.
    struct Edge: Identifiable, Equatable {
        let from: String
        let to: String
        let role: Role
        let before: EdgeLook
        let after: EdgeLook
        let motion: Motion
        let delay: Double

        var id: String { "\(from)-\(to)" }

        func look(in phase: Phase) -> EdgeLook { phase == .before ? before : after }
    }

    /// The design width every `x` is measured in; the view scales it.
    static let designWidth: Double = 340
    /// The opacity of a branch the merge replaced (squash, rebase).
    static let replacedOpacity: Double = 0.22
    /// How long the BEFORE state shows before the animation starts.
    static let beforeHold: Double = 0.5

    let kind: StackMergeDiagramKind
    let nodes: [Node]
    let edges: [Edge]

    func node(_ id: String) -> Node? { nodes.first { $0.id == id } }

    /// The phase the diagram opens in: with Reduce Motion the final state
    /// straight away (nothing moves), else BEFORE, then animated to AFTER.
    static func initialPhase(reduceMotion: Bool) -> Phase {
        reduceMotion ? .after : .before
    }

    /// Whether the diagram plays the BEFORE → AFTER animation at all.
    static func animates(reduceMotion: Bool) -> Bool { !reduceMotion }

    /// When the last change finishes starting, in seconds after AFTER begins.
    var lastDelay: Double {
        (nodes.map(\.delay) + edges.map(\.delay)).max() ?? 0
    }
}

// MARK: - Scenes per method

extension StackMergeDiagramScene {

    static func scene(for kind: StackMergeDiagramKind) -> StackMergeDiagramScene {
        switch kind {
        case .mergeCommit: return mergeCommit
        case .squash:      return squash
        case .rebase:      return rebase
        case .semiLinear:  return semiLinear
        case .fastForward: return fastForward
        }
    }

    // MARK: Builders

    private static func point(_ x: Double, _ lane: Lane) -> Point { Point(x: x, lane: lane) }

    /// A commit there before and after.
    private static func still(_ id: String, _ role: Role, at point: Point) -> Node {
        let look = NodeLook(point: point, scale: 1, opacity: 1)
        return Node(id: id, role: role, isRing: false, before: look, after: look, motion: .none, delay: 0)
    }

    /// A commit of the replaced branch: there before, faded after.
    private static func faded(_ id: String, at point: Point, delay: Double) -> Node {
        Node(id: id, role: .source, isRing: false,
             before: NodeLook(point: point, scale: 1, opacity: 1),
             after: NodeLook(point: point, scale: 1, opacity: replacedOpacity),
             motion: .fade, delay: delay)
    }

    /// A commit the merge creates: absent before, popping in after.
    private static func popped(_ id: String, ring: Bool = false, at point: Point, delay: Double) -> Node {
        Node(id: id, role: .source, isRing: ring,
             before: NodeLook(point: point, scale: 0, opacity: 0),
             after: NodeLook(point: point, scale: 1, opacity: 1),
             motion: .pop, delay: delay)
    }

    private static func stillEdge(_ from: String, _ to: String, _ role: Role) -> Edge {
        let look = EdgeLook(trim: 1, opacity: 1)
        return Edge(from: from, to: to, role: role, before: look, after: look, motion: .none, delay: 0)
    }

    private static func fadedEdge(_ from: String, _ to: String, delay: Double) -> Edge {
        Edge(from: from, to: to, role: .source,
             before: EdgeLook(trim: 1, opacity: 1), after: EdgeLook(trim: 1, opacity: replacedOpacity),
             motion: .fade, delay: delay)
    }

    private static func drawnEdge(_ from: String, _ to: String, _ role: Role, delay: Double) -> Edge {
        Edge(from: from, to: to, role: role,
             before: EdgeLook(trim: 0, opacity: 1), after: EdgeLook(trim: 1, opacity: 1),
             motion: .draw, delay: delay)
    }

    // MARK: Merge commit

    /// Target A→B; branch from A with C, D. After: the target runs on to a
    /// hollow merge commit M, the branch curves up into it.
    static let mergeCommit = StackMergeDiagramScene(
        kind: .mergeCommit,
        nodes: [
            still("A", .target, at: point(96, .target)),
            still("B", .target, at: point(150, .target)),
            still("C", .source, at: point(176, .source)),
            still("D", .source, at: point(230, .source)),
            popped("M", ring: true, at: point(296, .target), delay: 1.0)
        ],
        edges: [
            stillEdge("A", "B", .target),
            stillEdge("A", "C", .source),
            stillEdge("C", "D", .source),
            drawnEdge("B", "M", .target, delay: 0.2),
            drawnEdge("D", "M", .source, delay: 0.5)
        ]
    )

    // MARK: Squash

    /// Same start. After: the branch fades and one commit S lands on the
    /// target.
    static let squash = StackMergeDiagramScene(
        kind: .squash,
        nodes: [
            still("A", .target, at: point(96, .target)),
            still("B", .target, at: point(150, .target)),
            faded("C", at: point(176, .source), delay: 0.1),
            faded("D", at: point(230, .source), delay: 0.1),
            popped("S", at: point(250, .target), delay: 0.7)
        ],
        edges: [
            stillEdge("A", "B", .target),
            fadedEdge("A", "C", delay: 0.1),
            fadedEdge("C", "D", delay: 0.1),
            drawnEdge("B", "S", .source, delay: 0.35)
        ]
    )

    // MARK: Rebase

    /// Same start. After: the branch fades and its commits C', D' are
    /// replayed one by one on the target; no merge commit.
    static let rebase = StackMergeDiagramScene(
        kind: .rebase,
        nodes: [
            still("A", .target, at: point(96, .target)),
            still("B", .target, at: point(150, .target)),
            faded("C", at: point(176, .source), delay: 0.1),
            faded("D", at: point(230, .source), delay: 0.1),
            popped("C'", at: point(214, .target), delay: 0.6),
            popped("D'", at: point(278, .target), delay: 1.0)
        ],
        edges: [
            stillEdge("A", "B", .target),
            fadedEdge("A", "C", delay: 0.1),
            fadedEdge("C", "D", delay: 0.1),
            drawnEdge("B", "C'", .source, delay: 0.3),
            drawnEdge("C'", "D'", .source, delay: 0.7)
        ]
    )

    // MARK: Semi-linear

    /// Target A, B, E; an old branch from A. After: the old branch fades, a
    /// new one leaves E with C', D', and a merge commit M joins it back.
    static let semiLinear = StackMergeDiagramScene(
        kind: .semiLinear,
        nodes: [
            still("A", .target, at: point(90, .target)),
            still("B", .target, at: point(130, .target)),
            still("E", .target, at: point(170, .target)),
            faded("C", at: point(140, .source), delay: 0.1),
            faded("D", at: point(190, .source), delay: 0.1),
            popped("C'", at: point(220, .source), delay: 0.7),
            popped("D'", at: point(262, .source), delay: 1.0),
            popped("M", ring: true, at: point(310, .target), delay: 1.5)
        ],
        edges: [
            stillEdge("A", "B", .target),
            stillEdge("B", "E", .target),
            fadedEdge("A", "C", delay: 0.1),
            fadedEdge("C", "D", delay: 0.1),
            drawnEdge("E", "C'", .source, delay: 0.4),
            drawnEdge("C'", "D'", .source, delay: 0.8),
            drawnEdge("E", "M", .target, delay: 0.6),
            drawnEdge("D'", "M", .source, delay: 1.2)
        ]
    )

    // MARK: Fast-forward

    /// Target A, B; branch from B with C, D. After: C and D rise onto the
    /// target lane (the target advances to D); no new commit.
    static let fastForward = StackMergeDiagramScene(
        kind: .fastForward,
        nodes: [
            still("A", .target, at: point(96, .target)),
            still("B", .target, at: point(150, .target)),
            Node(id: "C", role: .source, isRing: false,
                 before: NodeLook(point: point(210, .source), scale: 1, opacity: 1),
                 after: NodeLook(point: point(210, .target), scale: 1, opacity: 1),
                 motion: .move, delay: 0.2),
            Node(id: "D", role: .source, isRing: false,
                 before: NodeLook(point: point(270, .source), scale: 1, opacity: 1),
                 after: NodeLook(point: point(270, .target), scale: 1, opacity: 1),
                 motion: .move, delay: 0.2)
        ],
        edges: [
            stillEdge("A", "B", .target),
            // The lines follow the commits: same timing as their move.
            Edge(from: "B", to: "C", role: .source, before: EdgeLook(trim: 1, opacity: 1),
                 after: EdgeLook(trim: 1, opacity: 1), motion: .move, delay: 0.2),
            Edge(from: "C", to: "D", role: .source, before: EdgeLook(trim: 1, opacity: 1),
                 after: EdgeLook(trim: 1, opacity: 1), motion: .move, delay: 0.2)
        ]
    )
}

// MARK: - View

/// Design System: a small animated git graph showing what a merge method
/// does (merge commit, squash, rebase, semi-linear, fast-forward). Top lane
/// is the target branch (gray), bottom the source branch (accent). On appear
/// and on every `kind` change it shows the BEFORE state for a moment, then
/// animates the AFTER state; with Reduce Motion it shows AFTER directly.
///
/// Decorative for VoiceOver: the merge sheet's help text right under it
/// says the same in words. Draws no background of its own; place it in a
/// grouped row (or pass the row's color as `background`, which fills the
/// hollow merge commits).
struct StackMergeMethodDiagram: View {

    let kind: StackMergeDiagramKind
    let targetBranch: String
    let sourceBranch: String
    var background: Color = Color(.secondarySystemGroupedBackground)

    var body: some View {
        StackMergeDiagramCanvas(scene: .scene(for: kind), targetBranch: targetBranch,
                                sourceBranch: sourceBranch, background: background)
            // A new kind is a new canvas: its phase starts over at BEFORE.
            .id(kind)
            .transition(.opacity)
            .accessibilityHidden(true)
    }
}

/// One scene's rendering, with its own phase.
private struct StackMergeDiagramCanvas: View {

    let scene: StackMergeDiagramScene
    let targetBranch: String
    let sourceBranch: String
    let background: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: StackMergeDiagramScene.Phase?

    private enum Metrics {
        static let height: CGFloat = 92
        static let targetY: CGFloat = 30
        static let sourceY: CGFloat = 68
        static let radius: CGFloat = 7
        static let lineWidth: CGFloat = 3
        /// The lane labels' column, in design points.
        static let labelWidth: CGFloat = 70
    }

    private var currentPhase: StackMergeDiagramScene.Phase {
        phase ?? StackMergeDiagramScene.initialPhase(reduceMotion: reduceMotion)
    }

    var body: some View {
        GeometryReader { proxy in
            let scaleX = proxy.size.width / StackMergeDiagramScene.designWidth
            ZStack(alignment: .topLeading) {
                buildLabels(scaleX: scaleX)
                ForEach(scene.edges) { edge in
                    buildEdge(edge, scaleX: scaleX)
                }
                ForEach(scene.nodes) { node in
                    buildNode(node, scaleX: scaleX)
                }
            }
        }
        .frame(height: Metrics.height)
        .task {
            guard StackMergeDiagramScene.animates(reduceMotion: reduceMotion) else {
                phase = .after
                return
            }
            phase = .before
            try? await Task.sleep(for: .seconds(StackMergeDiagramScene.beforeHold))
            guard !Task.isCancelled else { return }
            phase = .after
        }
    }

    // MARK: Pieces

    private func buildLabels(scaleX: CGFloat) -> some View {
        let width = Metrics.labelWidth * scaleX
        return ZStack(alignment: .topLeading) {
            label(targetBranch, width: width, y: Metrics.targetY)
            label(sourceBranch, width: width, y: Metrics.sourceY)
        }
    }

    private func label(_ text: String, width: CGFloat, y: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(width: width, alignment: .leading)
            .position(x: width / 2, y: y)
    }

    private func buildEdge(_ edge: StackMergeDiagramScene.Edge, scaleX: CGFloat) -> some View {
        let look = edge.look(in: currentPhase)
        let from = position(of: edge.from, scaleX: scaleX)
        let to = position(of: edge.to, scaleX: scaleX)
        return StackMergeEdgeShape(from: from, to: to)
            .trim(from: 0, to: look.trim)
            .stroke(color(edge.role), style: StrokeStyle(lineWidth: Metrics.lineWidth, lineCap: .round))
            .opacity(look.opacity)
            .animation(animation(edge.motion, delay: edge.delay), value: currentPhase)
    }

    @ViewBuilder
    private func buildNode(_ node: StackMergeDiagramScene.Node, scaleX: CGFloat) -> some View {
        let look = node.look(in: currentPhase)
        let diameter = Metrics.radius * 2
        Group {
            if node.isRing {
                Circle()
                    .fill(background)
                    .overlay(Circle().strokeBorder(color(node.role), lineWidth: Metrics.lineWidth))
            } else {
                Circle()
                    .fill(color(node.role))
            }
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(look.scale)
        .opacity(look.opacity)
        .position(point(look.point, scaleX: scaleX))
        .animation(animation(node.motion, delay: node.delay), value: currentPhase)
    }

    // MARK: Helpers

    private func point(_ point: StackMergeDiagramScene.Point, scaleX: CGFloat) -> CGPoint {
        CGPoint(x: point.x * scaleX, y: point.lane == .target ? Metrics.targetY : Metrics.sourceY)
    }

    private func position(of id: String, scaleX: CGFloat) -> CGPoint {
        guard let node = scene.node(id) else { return .zero }
        return point(node.look(in: currentPhase).point, scaleX: scaleX)
    }

    private func color(_ role: StackMergeDiagramScene.Role) -> Color {
        role == .target ? Color(.systemGray) : .accentColor
    }

    /// Animates only into AFTER: going back to BEFORE is instant.
    private func animation(_ motion: StackMergeDiagramScene.Motion, delay: Double) -> Animation? {
        guard currentPhase == .after, phase != nil, !reduceMotion else { return nil }
        switch motion {
        case .none: return nil
        case .draw: return .easeInOut(duration: 0.4).delay(delay)
        case .pop:  return .spring(response: 0.35, dampingFraction: 0.55).delay(delay)
        case .fade: return .easeOut(duration: 0.35).delay(delay)
        case .move: return .easeInOut(duration: 0.5).delay(delay)
        }
    }
}

/// A line between two commits: straight on one lane, a cubic curve with
/// horizontal tangents between lanes. Its ends animate, so it follows
/// commits that move (fast-forward).
private struct StackMergeEdgeShape: Shape {
    var from: CGPoint
    var to: CGPoint

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(from.x, from.y), AnimatablePair(to.x, to.y)) }
        set {
            from = CGPoint(x: newValue.first.first, y: newValue.first.second)
            to = CGPoint(x: newValue.second.first, y: newValue.second.second)
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: from)
        if abs(from.y - to.y) < 0.5 {
            path.addLine(to: to)
        } else {
            let midX = (from.x + to.x) / 2
            path.addCurve(to: to, control1: CGPoint(x: midX, y: from.y), control2: CGPoint(x: midX, y: to.y))
        }
        return path
    }
}

// MARK: - Preview

#Preview("Merge methods") {
    struct Demo: View {
        @State private var kind: StackMergeDiagramKind = .mergeCommit
        var body: some View {
            Form {
                Section {
                    Picker("Method", selection: $kind) {
                        ForEach(StackMergeDiagramKind.allCases, id: \.self) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    StackMergeMethodDiagram(kind: kind, targetBranch: "master", sourceBranch: "feature/merge-diagram")
                }
            }
        }
    }
    return Demo()
}
