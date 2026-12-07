import SwiftUI

// MARK: - Factory

@MainActor
struct AuthenticatorSettingsViewFactory {
    static func build() -> some View {
        AuthenticatorSettingsEntry()
    }
}

// MARK: - Entry

private struct AuthenticatorSettingsEntry: View {
    @StateObject private var viewModel = AuthenticatorSettingsViewModel()

    var body: some View {
        AuthenticatorSettingsView(viewModel: viewModel)
    }
}

// MARK: - View

/// Settings › Authenticator Settings: lock, privacy and list options. The
/// only place the Authenticator's settings live (the codes list has no
/// settings button).
struct AuthenticatorSettingsView<ViewModel: AuthenticatorSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        Form {
            buildSecuritySection()
            buildListSection()
        }
        .navigationTitle(String(localized: "Authenticator Settings", comment: "Settings: row that opens the Authenticator settings, and that screen's title."))
        .trackScreen(.authenticatorSettings)
    }

    private func buildSecuritySection() -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { viewModel.uiState.requireFaceID },
                set: { value in Task { await viewModel.setRequireFaceID(value) } }
            )) {
                buildToggleLabel(
                    title: String(localized: "Require Face ID", comment: "Settings › Authenticator: lock the codes behind Face ID."),
                    subtitle: String(localized: "Unlock with Face ID or your passcode to see codes", comment: "Settings › Authenticator: subtitle of Require Face ID.")
                )
            }
            .accessibilityIdentifier("authenticator.settings.requireFaceID")

            if viewModel.uiState.requireFaceID {
                Picker(
                    String(localized: "Lock After", comment: "Settings › Authenticator: how long in the background before locking again."),
                    selection: Binding(
                        get: { viewModel.uiState.lockInterval },
                        set: { viewModel.setLockInterval($0) }
                    )
                ) {
                    ForEach(AuthenticatorLockInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
            }

            Toggle(isOn: Binding(
                get: { viewModel.uiState.hideCodes },
                set: { viewModel.setHideCodes($0) }
            )) {
                buildToggleLabel(
                    title: String(localized: "Hide Codes Until Tapped", comment: "Settings › Authenticator: mask codes in the list."),
                    subtitle: String(localized: "Codes show as dots until you tap them", comment: "Settings › Authenticator: subtitle of Hide codes until tapped.")
                )
            }
        } header: {
            Text(String(localized: "Security", comment: "Settings › Authenticator: section header."))
        }
    }

    private func buildListSection() -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { viewModel.uiState.groupByLinkedAccount },
                set: { viewModel.setGroupByLinkedAccount($0) }
            )) {
                Text(String(localized: "Group by Linked Account", comment: "Settings › Authenticator: split the list into linked / other codes."))
            }
        } header: {
            Text(String(localized: "List", comment: "Settings › Authenticator: section header of the list options."))
        }
    }

    private func buildToggleLabel(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
