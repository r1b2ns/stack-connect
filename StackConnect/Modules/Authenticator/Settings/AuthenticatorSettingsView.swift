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

/// Settings › Authenticator Settings: privacy and list options (the app
/// lock, in Settings › Security, protects the codes). The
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
                get: { viewModel.uiState.hideCodes },
                set: { viewModel.setHideCodes($0) }
            )) {
                buildToggleLabel(
                    title: String(localized: "Hide Codes Until Tapped", comment: "Settings › Authenticator: mask codes in the list."),
                    subtitle: String(localized: "Codes show as dots until you tap them", comment: "Settings › Authenticator: subtitle of Hide codes until tapped.")
                )
            }
            .accessibilityIdentifier("authenticator.settings.hideCodes")
        } header: {
            Text(String(localized: "Security", comment: "Settings: header of a Security section."))
        } footer: {
            // The Authenticator has no lock of its own any more.
            Text(String(localized: "Your codes are protected by the app lock in Settings › Security.", comment: "Settings › Authenticator: footer pointing to the app-wide lock."))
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
