import SwiftUI

// MARK: - Factory

@MainActor
struct PushSettingsViewFactory {
    static func build() -> some View {
        PushSettingsEntry()
    }
}

// MARK: - Entry

private struct PushSettingsEntry: View {
    @StateObject private var viewModel = PushSettingsHubViewModel()

    var body: some View {
        PushSettingsView(viewModel: viewModel)
    }
}

// MARK: - View

/// Settings › Push (flag `ciLiveActivity`): App Store Connect (Settings ›
/// Push › App Store Connect, `HomeRoute.pushSettingsAppStoreConnect`), then
/// one shortcut per code host to its push settings: Settings › Push ›
/// GitHub / GitLab / Azure DevOps (`HomeRoute.pushSettingsGitHub` /
/// `.pushSettingsGitLab` / `.pushSettingsAzureDevOps`, through
/// `HomeCoordinator`). The Azure DevOps row shows only once an Azure DevOps
/// account is connected. Pushed on the Settings stack
/// (`HomeRoute.pushSettings`).
struct PushSettingsView<ViewModel: PushSettingsHubViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        List {
            buildHeaderSection()
            buildStoresSection()
            buildHostsSection()
            buildBackgroundSyncSection()
        }
        .navigationTitle(String(localized: "Push", comment: "Settings: row that opens Settings › Push (live CI runs on the Lock Screen), and that screen's title."))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.pushSettings)
        // Runs again when back from the GitHub screen: the count follows.
        .task { await viewModel.load() }
    }

    // MARK: - Sections

    private func buildHeaderSection() -> some View {
        Section {
            StackNoticeRow(text: String(localized: "Follow GitHub and GitLab CI runs and App Review live on the Lock Screen, and get alerts from your code hosts, App Store Connect and your revenue. Background checks keep your data up to date.",
                                        comment: "Settings › Push: what the screen does (CI runs, App Review Live Activity, code host, App Store Connect and revenue alerts, background checks)."))
            if !viewModel.uiState.isRelayConfigured {
                StackNoteBox(text: PushRelayError.notConfiguredMessage)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .accessibilityIdentifier("pushSettings.notConfigured")
            }
        }
    }

    /// App Store Connect, then Google Play (its revenue alerts).
    private func buildStoresSection() -> some View {
        Section {
            buildStoreRow(.pushSettingsAppStoreConnect, title: String(localized: "App Store Connect"), icon: "app.badge.fill", color: .blue,
                          summary: viewModel.uiState.appStoreConnect, identifier: "pushSettings.appStoreConnect") {
                homeCoordinator.navigateToPushSettingsAppStoreConnect()
            }
            buildStoreRow(.pushSettingsGooglePlay, title: String(localized: "Google Play"), icon: "play.fill", color: .green,
                          summary: viewModel.uiState.googlePlay, identifier: "pushSettings.googlePlay") {
                homeCoordinator.navigateToPushSettingsGooglePlay()
            }
        }
    }

    private func buildStoreRow(_ button: AnalyticsButton, title: String, icon: String, color: Color,
                               summary: PushSettingsAppStoreSummary, identifier: String,
                               action: @escaping () -> Void) -> some View {
        StackTrackedButton(button, on: .pushSettings, action: action) {
            HStack(spacing: 12) {
                StackIconTile(systemName: icon, color: color, size: 28, font: .subheadline)
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                if let text = buildStoreSummary(summary) {
                    Text(text)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier(identifier)
    }

    private func buildStoreSummary(_ summary: PushSettingsAppStoreSummary) -> String? {
        switch summary {
        case .loading:
            return nil
        case .noAccount:
            return String(localized: "Not connected", comment: "Settings › Push: GitHub row, no GitHub account connected.")
        case .appsOn(0):
            return String(localized: "Off", comment: "Settings › Push: GitHub row, no repository turned on.")
        case .appsOn(let count):
            return String(localized: "\(count) apps on", comment: "Settings › Push: App Store Connect row, how many apps send App Store Connect alerts.")
        }
    }

    private func buildHostsSection() -> some View {
        Section {
            buildHostRow(.github)
            buildHostRow(.gitlab)
            if viewModel.uiState.showsAzureDevOps {
                buildHostRow(.azureDevOps)
            }
            ForEach(viewModel.uiState.comingSoonHosts, id: \.self) { host in
                buildComingSoonRow(host)
            }
        }
    }

    /// GitHub, GitLab or Azure DevOps: opens the host's push settings.
    private func buildHostRow(_ host: CodeHostKind) -> some View {
        StackTrackedButton(host.pushSettingsButton, on: .pushSettings) {
            switch host {
            case .github:      homeCoordinator.navigateToPushSettingsGitHub()
            case .gitlab:      homeCoordinator.navigateToPushSettingsGitLab()
            case .azureDevOps: homeCoordinator.navigateToPushSettingsAzureDevOps()
            }
        } label: {
            HStack(spacing: 12) {
                CodeHostBadge(host: host, size: 28)
                Text(host.displayName)
                    .foregroundStyle(.primary)
                Spacer()
                if let summary = buildHostSummary(viewModel.uiState.summary(of: host)) {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("pushSettings.\(host.rawValue)")
    }

    private func buildHostSummary(_ summary: PushSettingsGitHubSummary) -> String? {
        switch summary {
        case .loading:
            return nil
        case .noAccount:
            return String(localized: "Not connected", comment: "Settings › Push: GitHub row, no GitHub account connected.")
        case .repositoriesOn(0):
            return String(localized: "Off", comment: "Settings › Push: GitHub row, no repository turned on.")
        case .repositoriesOn(let count):
            return String(localized: "\(count) repositories on", comment: "Settings › Push: GitHub row, how many repositories follow their CI runs live.")
        }
    }

    /// "Background checks" (`background_sync`), once the device is on the
    /// relay.
    @ViewBuilder
    private func buildBackgroundSyncSection() -> some View {
        if viewModel.uiState.showsBackgroundSync {
            Section {
                PushAlertCategoryToggle(category: .backgroundSync, isOn: viewModel.uiState.backgroundSync ?? true,
                                        isUpdating: viewModel.uiState.isUpdatingBackgroundSync) { isOn in
                    Task { await viewModel.setBackgroundSync(isOn) }
                }
                if let message = viewModel.uiState.backgroundSyncError {
                    PushSettingsWarningLabel(message: message)
                }
            } footer: {
                Text(String(localized: "Wakes StackConnect now and then to check for new App Store reviews and for changes in sources without real-time alerts, like Google Play and Firebase. iOS decides when each check runs.",
                            comment: "Settings › Push: footer of the 'Background checks' toggle."))
            }
        }
    }

    private func buildComingSoonRow(_ host: CodeHostKind) -> some View {
        HStack(spacing: 12) {
            CodeHostBadge(host: host, size: 28)
            Text(host.displayName)
                .foregroundStyle(.secondary)
            Spacer()
            StackCapsuleBadge(title: String(localized: "Coming soon", comment: "Settings › Push: a code host whose live CI runs aren't supported yet."),
                              color: .gray)
        }
    }
}
