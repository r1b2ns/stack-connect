import SwiftUI

// MARK: - Factory

@MainActor
struct AppLockSettingsRowsFactory {
    /// The app lock rows of Settings › Security & Privacy. Only the rows: the
    /// caller places them inside its own `Section` (next to the privacy rows).
    static func build() -> some View {
        AppLockSettingsRowsEntry()
    }
}

// MARK: - Entry

private struct AppLockSettingsRowsEntry: View {
    @StateObject private var viewModel = AppLockSettingsViewModel()

    var body: some View {
        AppLockSettingsRows(viewModel: viewModel)
    }
}

// MARK: - View

/// "Require Face ID" (titled after the device's biometry) and, while it is
/// on, "Lock After". Rows only, no `Section`: inside a `List` section they
/// render as that section's rows.
struct AppLockSettingsRows<ViewModel: AppLockSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        StackToggleRow(
            icon: viewModel.uiState.toggleSymbol,
            iconColor: .green,
            title: viewModel.uiState.toggleTitle,
            subtitle: String(localized: "Lock StackConnect when you leave it", comment: "Settings › Security: subtitle of Require Face ID (the app lock)."),
            isOn: Binding(
                get: { viewModel.uiState.isEnabled },
                set: { value in Task { await viewModel.setEnabled(value) } }
            )
        )
        .accessibilityIdentifier("settings.appLock")

        if viewModel.uiState.isEnabled {
            Picker(selection: Binding(
                get: { viewModel.uiState.interval },
                set: { viewModel.setInterval($0) }
            )) {
                ForEach(AppLockInterval.allCases) { interval in
                    Text(interval.title).tag(interval)
                }
            } label: {
                StackRowLabel(
                    icon: "timer",
                    iconColor: .green,
                    title: String(localized: "Lock After", comment: "Settings › Security: how long in the background before the app locks again.")
                )
            }
            .accessibilityIdentifier("settings.appLockInterval")
        }
    }
}
