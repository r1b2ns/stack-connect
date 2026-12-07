import SwiftUI

/// The chrome every Stores section screen shares: spinner while nothing is
/// cached, empty and error states (Retry), the inline error above cached
/// records, pull to refresh, the sync toast and screen tracking. The screen
/// only provides its rows.
struct StoreSectionScreen<ViewModel: StoreSectionViewModelProtocol, Rows: View>: View {

    @ObservedObject var viewModel: ViewModel
    let screen: AnalyticsScreen
    let title: String
    let emptyTitle: String
    let emptyIcon: String
    let emptyMessage: String
    /// Shown under the list, e.g. that a Google Play refresh opens an edit.
    var footer: String?
    @ViewBuilder let rows: () -> Rows

    var body: some View {
        buildContent()
            .navigationTitle(title)
            .task { await viewModel.loadIfNeeded() }
            .refreshable { await viewModel.refresh() }
            .toast(isPresented: $viewModel.uiState.showSyncToast, message: String(localized: "Syncing..."))
            .trackScreen(screen)
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.records.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.uiState.records.isEmpty {
            buildEmptyState()
        } else {
            List {
                if let error = viewModel.uiState.error {
                    Section {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                rows()
                if let footer {
                    Section {
                    } footer: {
                        Text(footer)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func buildEmptyState() -> some View {
        if let error = viewModel.uiState.error {
            ContentUnavailableView {
                Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: screen) {
                    Task { await viewModel.refresh() }
                }
            }
        } else {
            ContentUnavailableView {
                Label(emptyTitle, systemImage: emptyIcon)
            } description: {
                Text(emptyMessage)
            }
        }
    }
}

/// "Refreshing opens a Play edit" note of the Google Play per-app sections.
enum StoreSectionFooter {
    static func playEditNote(for provider: ProviderType) -> String? {
        guard provider == .googlePlay else { return nil }
        return String(localized: "Pulling to refresh briefly opens a Play edit, which cancels an edit the same account has open elsewhere (for example a CI upload).",
                      comment: "Stores section footer on Google Play: why a refresh is never automatic.")
    }
}

/// A `Label`-style key/value row of the Stores detail screens.
struct StoreDetailRow: View {
    let title: String
    let value: String?

    var body: some View {
        if let value, !value.isEmpty {
            LabeledContent(title) {
                Text(value)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
        }
    }
}
