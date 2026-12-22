import SwiftUI
import UIKit

// MARK: - Factory

@MainActor
struct RemoteConfigValueViewFactory {
    static func build(route: RemoteConfigValueRoute) -> some View {
        RemoteConfigValueEntry(route: route)
    }
}

// MARK: - Entry

private struct RemoteConfigValueEntry: View {
    @StateObject private var viewModel: RemoteConfigValueViewModel

    init(route: RemoteConfigValueRoute) {
        _viewModel = StateObject(wrappedValue: RemoteConfigValueViewModel(route: route))
    }

    var body: some View {
        RemoteConfigValueView(viewModel: viewModel)
    }
}

// MARK: - View

/// A long value whole: its change line by line, both texts when there is
/// nothing to compare by line, or the only one there is.
struct RemoteConfigValueView<ViewModel: RemoteConfigValueViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @State private var hasCopied = false

    private var state: RemoteConfigValueUiState { viewModel.uiState }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            buildHeader()
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)
            buildLines()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if state.hasSortedKeys {
                Text(RemoteConfigChangeCopy.sortedKeysNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(state.route.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: copy) {
                    Image(systemName: hasCopied ? "checkmark" : "doc.on.doc")
                }
                .accessibilityLabel(copyTitle)
                .accessibilityIdentifier("remoteConfigValue.copy")
            }
        }
        .trackScreen(.remoteConfigValueDiff)
        .task { await viewModel.load() }
    }

    // MARK: - Header

    private func buildHeader() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                if let parameter = state.route.parameter {
                    Text(verbatim: parameter)
                        .font(.system(.headline, design: .monospaced, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                }
                HStack(spacing: 6) {
                    Text(RemoteConfigHistoryCopy.joined([state.route.versions, state.route.isJSON ? "JSON" : nil]))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let diff = state.diff {
                        StackLineCounts(additions: diff.additions, deletions: diff.deletions, font: .footnote.weight(.semibold))
                    }
                }
            }
            if state.showsSides {
                Picker(state.route.title, selection: Binding(get: { state.side }, set: { viewModel.setSide($0) })) {
                    Text(RemoteConfigChangeCopy.before).tag(RemoteConfigValueUiState.Side.before)
                    Text(RemoteConfigChangeCopy.after).tag(RemoteConfigValueUiState.Side.after)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buildControls() }
                VStack(alignment: .leading, spacing: 8) { buildControls() }
            }
            .toggleStyle(.button)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(.subheadline.weight(.semibold))
        }
    }

    @ViewBuilder
    private func buildControls() -> some View {
        Toggle(CodeBrowsingCopy.wrapLines, isOn: Binding(get: { state.wrapsLines }, set: { viewModel.setWrapsLines($0) }))
            .accessibilityIdentifier("remoteConfigValue.wrapLines")
        if state.diff != nil {
            Toggle(CodeBrowsingCopy.onlyChanges, isOn: Binding(get: { state.showsOnlyChanges }, set: { viewModel.setShowsOnlyChanges($0) }))
                .accessibilityIdentifier("remoteConfigValue.onlyChanges")
        }
    }

    private var copyTitle: String {
        if hasCopied { return String(localized: "Copied") }
        return state.diff == nil ? RemoteConfigChangeCopy.copyValue : RemoteConfigChangeCopy.copyNewValue
    }

    private func copy() {
        UIPasteboard.general.string = state.copyText
        viewModel.valueCopied()
        hasCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            hasCopied = false
        }
    }

    // MARK: - Lines

    @ViewBuilder
    private func buildLines() -> some View {
        if let rows = state.rows, let layout = state.layout {
            StackDiffLinesView(rows: rows, metrics: CodeDiffMetrics(numberDigits: layout.numberDigits),
                               widestColumns: layout.widestColumns, wrapsLines: state.wrapsLines, identifier: "remoteConfigValue.lines")
                .padding(.horizontal, 16)
                .padding(.bottom, state.hasSortedKeys ? 0 : 16)
        } else {
            ProgressView()
        }
    }
}
