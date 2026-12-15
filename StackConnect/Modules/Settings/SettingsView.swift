import SwiftUI

// MARK: - Factory

@MainActor
struct SettingsViewFactory {
    static func build() -> some View {
        SettingsEntry()
    }

    /// Settings as the root of the compact Settings tab: its own
    /// `NavigationStack`, driven by `coordinator` (owned by `RootTabCoordinator`),
    /// so every screen reached from Settings pushes on this tab's stack.
    static func buildTabRoot(coordinator: HomeCoordinator) -> some View {
        SettingsTabRoot(coordinator: coordinator)
    }
}

// MARK: - Tab Root

private struct SettingsTabRoot: View {
    @ObservedObject var coordinator: HomeCoordinator

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            SettingsEntry()
                .homeNavigationDestinations()
        }
        .environmentObject(coordinator)
    }
}

// MARK: - Entry

private struct SettingsEntry: View {
    @StateObject private var viewModel = SettingsViewModel()

    var body: some View {
        SettingsView(viewModel: viewModel)
    }
}

// MARK: - View

struct SettingsView<ViewModel: SettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        List {
            buildGeneralSection()
            if viewModel.uiState.showsICloudSync {
                buildICloudSyncSection()
            }
            buildAppStoreConnectSection()
            if viewModel.uiState.showsPush {
                buildPushSection()
            }
            // Settings › Security: the app lock (every screen).
            AppLockSettingsSectionFactory.build()
            buildAuthenticatorSection()
            buildPrivacySection()
            buildAboutSection()
            // Always shown: a factory reset, also for someone with only
            // Authenticator codes or other app data and no account.
            buildDeleteAllAccountsSection()
            #if DEBUG
            if StackAuditBootstrap.isRunning {
                buildDeveloperToolsSection()
            }
            #endif
            buildFooterSection()
        }
        .navigationTitle(String(localized: "Settings"))
        .trackScreen(.settings)
        // `.task` runs again when coming back from Settings › Accounts.
        .task { await viewModel.loadAccountsSummary() }
        // Attached to the List, presenting a value: SwiftUI resets the
        // binding before the button's action runs (`StackConfirmationDialog`).
        .stackConfirmationAlert(
            Self.deleteAllConfirmation(message: viewModel.uiState.deleteAllConfirmationMessage),
            isPresented: $viewModel.uiState.showDeleteAllConfirmation
        ) {
            Task { await viewModel.deleteAllAccounts() }
        }
        .disabled(viewModel.uiState.isDeletingAll)
        .overlay {
            if viewModel.uiState.isDeletingAll {
                ProgressView()
                    .controlSize(.large)
                    .accessibilityIdentifier("settings.deletingAll")
            }
        }
    }

    /// The "Delete All Accounts" confirmation: a factory reset. The message
    /// comes from the ViewModel (it warns about Authenticator codes).
    static func deleteAllConfirmation(message: String) -> StackConfirmation {
        StackConfirmation(
            title: String(localized: "Delete All Accounts"),
            message: message,
            confirmTitle: String(localized: "Delete All"),
            isDestructive: true,
            confirmIdentifier: "settings.confirmDeleteAllAccounts"
        )
    }

    // MARK: - Sections

    /// The Accounts row in the Summary style: the total, how many need
    /// attention (orange) and one chip per store.
    private func buildGeneralSection() -> some View {
        Section {
            StackTrackedButton(.accounts, on: .settings) {
                homeCoordinator.navigateToAccountsList()
            } label: {
                StackAccountsSummaryView(summary: viewModel.uiState.accountsSummary)
            }
            .foregroundStyle(.primary)
            // UI tests: opens Settings › Accounts.
            .accessibilityIdentifier("settings.accounts")

            buildSystemSettingsRow()
        }
    }

    /// StackConnect's page in the iOS Settings app (language, notifications,
    /// permissions): leaves the app, hence the `↗` indicator.
    private func buildSystemSettingsRow() -> some View {
        Button {
            viewModel.openSystemSettings(via: homeCoordinator)
        } label: {
            StackListRow(
                icon: "gearshape.fill",
                iconColor: .gray,
                title: String(localized: "Open iOS Settings", comment: "Settings: row that opens StackConnect's page in the iOS Settings app."),
                subtitle: String(localized: "Language, notifications and permissions", comment: "Settings: subtitle of the Open iOS Settings row (what can be changed there)."),
                opensExternally: true
            )
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("settings.openSystemSettings")
    }

    /// App-wide iCloud Sync: a preview, OFF and disabled, with nothing behind
    /// it yet (hidden in every build for now, see `SettingsUiState.showsICloudSync`).
    private func buildICloudSyncSection() -> some View {
        Section {
            Toggle(isOn: .constant(viewModel.uiState.iCloudSyncEnabled)) {
                Text(String(localized: "iCloud Sync", comment: "Settings: app-wide iCloud sync toggle (coming soon, disabled)."))
            }
            .disabled(true)
            .accessibilityIdentifier("settings.iCloudSync")
        } footer: {
            Text(String(localized: "Sync your accounts and settings across your devices with iCloud. Coming soon.", comment: "Settings: footer of the disabled iCloud Sync toggle."))
        }
    }

    private func buildAppStoreConnectSection() -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { viewModel.uiState.preReviewChecklistEnabled },
                set: { viewModel.setPreReviewChecklistEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Check list pre review"))
                        .foregroundStyle(.primary)

                    Text(String(localized: "Shows a checklist before submitting for Apple review"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(String(localized: "App Store Connect"))
        }
    }

    /// Settings › Push (flag `ciLiveActivity`): live CI runs on the Lock
    /// Screen, per repository.
    private func buildPushSection() -> some View {
        Section {
            StackTrackedButton(.pushSettings, on: .settings) {
                homeCoordinator.navigateToPushSettings()
            } label: {
                StackListRow(
                    icon: "bell.badge.fill",
                    iconColor: .red,
                    title: String(localized: "Push", comment: "Settings: row that opens Settings › Push (live CI runs on the Lock Screen), and that screen's title."),
                    subtitle: String(localized: "Follow your CI runs live on the Lock Screen", comment: "Settings: subtitle of the Push row.")
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("settings.push")
        }
    }

    /// Settings › Authenticator Settings: the only way
    /// to the Authenticator's settings.
    private func buildAuthenticatorSection() -> some View {
        Section {
            Button {
                homeCoordinator.navigateToAuthenticator(.settings)
            } label: {
                HStack {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(.indigo)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Authenticator Settings", comment: "Settings: row that opens the Authenticator settings, and that screen's title."))
                            .foregroundStyle(.primary)
                        Text(String(localized: "Hidden codes and grouping", comment: "Settings: subtitle of the Authenticator Settings row."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("settings.authenticator")
        }
    }

    private func buildPrivacySection() -> some View {
        Section {
            Toggle(isOn: Binding(
                get: { viewModel.uiState.analyticsEnabled },
                set: { viewModel.setAnalyticsEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Share usage analytics"))
                        .foregroundStyle(.primary)

                    Text(String(localized: "Sends anonymous usage data to help improve StackConnect"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if viewModel.uiState.showsNetworkAudit {
                buildNetworkAuditRow()
            }
        } header: {
            Text(String(localized: "Privacy"))
        } footer: {
            if viewModel.uiState.showsNetworkAudit {
                Text(String(localized: "Only screens visited and buttons tapped are collected. Account names, keys, bundle IDs and your app data are never sent. Check it in the Audit.", comment: "Settings › Privacy footer when the network audit is available."))
            } else {
                Text(String(localized: "Only screens visited and buttons tapped are collected. Account names, keys, bundle IDs and your app data are never sent."))
            }
        }
    }

    private func buildNetworkAuditRow() -> some View {
        StackTrackedButton(.networkAudit, on: .settings) {
            homeCoordinator.navigateToNetworkAudit()
        } label: {
            HStack {
                Image(systemName: "checklist.checked")
                    .foregroundStyle(.green)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(String(localized: "Audit", comment: "Settings › Privacy: row that opens the network audit."))
                            .foregroundStyle(.primary)
                        StackCapsuleBadge(title: String(localized: "NEW", comment: "Badge of a new feature."), color: .blue)
                    }
                    Text(String(localized: "See everything the app sends and receives", comment: "Settings › Privacy: subtitle of the Audit row."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.primary)
    }

    private func buildAboutSection() -> some View {
        Section {
            StackTrackedButton(.supportProject, on: .settings) {
                homeCoordinator.navigateToTipJar()
            } label: {
                HStack {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.pink)
                        .frame(width: 28)

                    Text(String(localized: "Support the Project"))
                        .foregroundStyle(.primary)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.primary)

            Link(destination: URL(string: "https://github.com/r1b2ns/stack-connect")!) {
                HStack {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .foregroundStyle(.purple)
                        .frame(width: 28)

                    Text(String(localized: "GitHub"))
                        .foregroundStyle(.primary)

                    Spacer()

                    Image(systemName: "arrow.up.right.square")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .trackOpenURL(.github, on: .settings)

            StackTrackedButton(.license, on: .settings) {
                homeCoordinator.navigateToLicense()
            } label: {
                HStack {
                    Image(systemName: "doc.text.fill")
                        .foregroundStyle(.gray)
                        .frame(width: 28)

                    Text(String(localized: "License"))
                        .foregroundStyle(.primary)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.primary)
        }
    }

    /// "Delete All Accounts" (always shown, even without accounts: it is a
    /// factory reset): confirmation first.
    private func buildDeleteAllAccountsSection() -> some View {
        Section {
            Button(role: .destructive) {
                viewModel.requestDeleteAllAccounts()
            } label: {
                Label(String(localized: "Delete All Accounts"), systemImage: "trash.fill")
            }
            .accessibilityIdentifier("settings.deleteAllAccounts")
        } footer: {
            Text("Removes every account, its credentials and all app data from this device, so the app starts over as if freshly installed.",
                 comment: "Settings: footer of Delete All Accounts (a full reset: accounts and every other app data).")
        }
    }

    #if DEBUG
    /// DEBUG builds only, while StackAudit runs (not in fake data mode): opens
    /// the StackAudit inspector without shaking the device.
    private func buildDeveloperToolsSection() -> some View {
        Section {
            Button {
                StackAuditBootstrap.show()
            } label: {
                HStack {
                    Image(systemName: "ladybug.fill")
                        .foregroundStyle(.orange)
                        .frame(width: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Open StackAudit", comment: "Settings › Developer Tools (debug builds only): row that opens the StackAudit debug inspector. StackAudit is a product name."))
                            .foregroundStyle(.primary)
                        Text(String(localized: "Requests, analytics and feature flags of this debug build. Shaking the device opens it too.", comment: "Settings › Developer Tools (debug builds only): subtitle of the Open StackAudit row."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Image(systemName: "arrow.up.forward.app")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("settings.stackAudit")
        } header: {
            Text(String(localized: "Developer Tools"))
        }
    }
    #endif

    private func buildFooterSection() -> some View {
        Section {
        } footer: {
            HStack {
                Spacer()
                Text("StackConnect v\(viewModel.uiState.appVersion) (\(viewModel.uiState.buildNumber))")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        }
    }
}
