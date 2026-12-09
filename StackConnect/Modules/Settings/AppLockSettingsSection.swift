import SwiftUI

// MARK: - Factory

@MainActor
struct AppLockSettingsSectionFactory {
    /// Settings › Security, a section of the Settings list.
    static func build() -> some View {
        AppLockSettingsSectionEntry()
    }
}

// MARK: - Entry

private struct AppLockSettingsSectionEntry: View {
    @StateObject private var viewModel = AppLockSettingsViewModel()

    var body: some View {
        AppLockSettingsSection(viewModel: viewModel)
    }
}

// MARK: - View

/// "Require Face ID" (titled after the device's biometry) and, while it is
/// on, "Lock After".
struct AppLockSettingsSection<ViewModel: AppLockSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { viewModel.uiState.isEnabled },
                set: { value in Task { await viewModel.setEnabled(value) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.uiState.toggleTitle)
                        .foregroundStyle(.primary)
                    Text(String(localized: "Lock StackConnect when you leave it", comment: "Settings › Security: subtitle of Require Face ID (the app lock)."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("settings.appLock")

            if viewModel.uiState.isEnabled {
                Picker(
                    String(localized: "Lock After", comment: "Settings › Security: how long in the background before the app locks again."),
                    selection: Binding(
                        get: { viewModel.uiState.interval },
                        set: { viewModel.setInterval($0) }
                    )
                ) {
                    ForEach(AppLockInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                .accessibilityIdentifier("settings.appLockInterval")
            }
        } header: {
            Text(String(localized: "Security", comment: "Settings: header of a Security section."))
        }
    }
}
