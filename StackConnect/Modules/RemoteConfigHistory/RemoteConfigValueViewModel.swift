import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RemoteConfigValueViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigValueUiState { get }
    func load() async
    func setWrapsLines(_ wraps: Bool)
    func setShowsOnlyChanges(_ onlyChanges: Bool)
    func setSide(_ side: RemoteConfigValueUiState.Side)
    func valueCopied()
}

// MARK: - UiState

struct RemoteConfigValueUiState {

    enum Side: Hashable, CaseIterable {
        case before
        case after
    }

    let route: RemoteConfigValueRoute
    /// Both texts apart, when there are no lines to compare.
    let showsSides: Bool
    var wrapsLines = true
    var showsOnlyChanges = false
    var side: Side = .after
    fileprivate(set) var diff: CodeDiffRows?
    fileprivate(set) var texts: [Side: CodeDiffRows] = [:]
    /// The lines on screen, `nil` while they are prepared.
    fileprivate(set) var rows: [CodeDiffRow]?

    /// What sizes the columns.
    var layout: CodeDiffRows? { diff ?? texts[side] }

    /// JSON shown with its keys sorted, not as it was written.
    var hasSortedKeys: Bool {
        switch route.content {
        case .change(_, _, .lines(_, let isJSON)): return isJSON
        case .change: return false
        case .single(let text): return route.isJSON && JSONTextFormatter.canonical(text) != nil
        }
    }

    /// The value "Copy" copies, as it was published.
    var copyText: String {
        switch route.content {
        case .single(let text): return text
        case .change(let old, let new, _): return showsSides && side == .before ? old : new
        }
    }

    fileprivate mutating func updateRows() {
        if let diff {
            let rows = showsOnlyChanges ? diff.changes : diff.all
            // The whole text in one block needs no "@@ … @@".
            let hasOneHunk = diff.all.lazy.filter { $0.kind == .hunk }.count == 1
            self.rows = hasOneHunk ? rows.filter { $0.kind != .hunk } : rows
        } else {
            rows = texts[side]?.all
        }
    }
}

// MARK: - Implementation

@MainActor
final class RemoteConfigValueViewModel: RemoteConfigValueViewModelProtocol {

    @Published private(set) var uiState: RemoteConfigValueUiState
    private let analytics: AnalyticsTracking

    init(route: RemoteConfigValueRoute, analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.analytics = analytics
        var showsSides = false
        if case .change(_, _, let text) = route.content {
            if case .lines = text {} else { showsSides = true }
        }
        uiState = RemoteConfigValueUiState(route: route, showsSides: showsSides)
    }

    func load() async {
        guard uiState.rows == nil else { return }
        let route = uiState.route
        let (diff, texts) = await Task.detached(priority: .userInitiated) { () -> (CodeDiffRows?, [RemoteConfigValueUiState.Side: CodeDiffRows]) in
            switch route.content {
            case .change(_, _, .lines(let diff, _)):
                return (CodeDiffRows(diff), [:])
            case .change(let old, let new, _):
                return (nil, [.before: CodeDiffRows(text: old), .after: CodeDiffRows(text: new)])
            case .single(let text):
                let shown = route.isJSON ? JSONTextFormatter.canonical(text) ?? text : text
                return (nil, [.after: CodeDiffRows(text: shown)])
            }
        }.value
        uiState.diff = diff
        uiState.texts = texts
        uiState.updateRows()
    }

    func setWrapsLines(_ wraps: Bool) {
        guard wraps != uiState.wrapsLines else { return }
        uiState.wrapsLines = wraps
        analytics.track(.buttonTap(.wrapLines, on: .remoteConfigValueDiff, parameters: [AnalyticsParameterKey.enabled: .bool(wraps)]))
    }

    func setShowsOnlyChanges(_ onlyChanges: Bool) {
        guard onlyChanges != uiState.showsOnlyChanges else { return }
        uiState.showsOnlyChanges = onlyChanges
        uiState.updateRows()
        analytics.track(.buttonTap(.onlyChanges, on: .remoteConfigValueDiff, parameters: [AnalyticsParameterKey.enabled: .bool(onlyChanges)]))
    }

    func setSide(_ side: RemoteConfigValueUiState.Side) {
        uiState.side = side
        uiState.updateRows()
    }

    func valueCopied() {
        analytics.track(.buttonTap(.copy, on: .remoteConfigValueDiff))
    }
}

extension CodeDiffRows {

    /// A whole text as unchanged lines. A very long line goes on in the next
    /// rows, so nothing of it is cut.
    init(text: String) {
        var rows: [CodeDiffRow] = []
        let lines = CodeLineDiff.lines(of: text)
        for (index, line) in lines.enumerated() {
            var rest = Substring(line)
            var isFirst = true
            repeat {
                let chunk = rest.prefix(Self.maxColumns / 2)
                rest = rest.dropFirst(chunk.count)
                rows.append(CodeDiffRow(id: rows.count, kind: .context, oldNumber: nil, newNumber: isFirst ? index + 1 : nil,
                                        text: Self.displayText(String(chunk))))
                isFirst = false
            } while !rest.isEmpty
        }
        self.init(unchanged: rows, lineCount: lines.count)
    }
}
