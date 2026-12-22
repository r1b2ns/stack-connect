import SwiftUI

/// A version to choose: `○ {version}`. Its whole row is the button.
struct RemoteConfigVersionChoiceRow<Content: View>: View {
    let isSelected: Bool
    let onTap: () -> Void
    @ViewBuilder let label: () -> Content

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                label()
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .stackDataRow(isSelected: isSelected)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A sheet to choose the version to compare with.
struct RemoteConfigVersionPicker: View {

    @ObservedObject var store: RemoteConfigHistoryStore
    /// The other side of the comparison.
    let excluded: RemoteConfigVersionInfo
    let onSelect: (RemoteConfigVersionInfo) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var pageFailed = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.versions.filter { $0.number != excluded.number }) { version in
                    StackTrackedButton(.chooseVersion, on: .remoteConfigVersionPicker) {
                        dismiss()
                        onSelect(version)
                    } label: {
                        RemoteConfigVersionLabel(version: version, isCurrent: store.isCurrent(version),
                                                 detail: RemoteConfigHistoryCopy.headerDetail(version))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .stackDataRow()
                    }
                    .accessibilityIdentifier("remoteConfigHistory.pick.\(version.number)")
                }
                if store.hasMore { buildNextPage() }
            }
            .navigationTitle(RemoteConfigHistoryCopy.chooseVersion)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                }
            }
            .trackScreen(.remoteConfigVersionPicker)
        }
    }

    @ViewBuilder
    private func buildNextPage() -> some View {
        if pageFailed {
            Section {
                Label(RemoteConfigHistoryCopy.pageFailed, systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                StackTrackedButton(String(localized: "Retry"), button: .loadMore, on: .remoteConfigVersionPicker) { pageFailed = false }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
                // Again for each page, while its end stays on screen.
                .task(id: store.versions.count) {
                    do {
                        try await store.loadMore()
                    } catch {
                        if !Task.isCancelled { pageFailed = true }
                    }
                }
        }
    }
}
