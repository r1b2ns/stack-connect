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
        .pushSubscriptionGate(coordinator)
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
            buildAccountsSection()
            buildFeaturesSection()
            buildSecurityAndPrivacySection()
            if viewModel.uiState.showsBackup {
                buildBackupSection()
            }
            buildSystemSection()
            buildAboutSection()
            // Always shown: a factory reset, also for someone with only
            // Authenticator codes or other app data and no account.
            buildDataSection()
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
        .task {
            viewModel.loadBackupSummary()
            await viewModel.loadAccountsSummary()
        }
        // Attached to the List, presenting a value: SwiftUI resets the
        // binding before the button's action runs (`StackConfirmationDialog`).
        .stackConfirmationAlert(
            Self.deleteAllConfirmation(message: viewModel.uiState.deleteAllConfirmationMessage),
            isPresented: $viewModel.uiState.showDeleteAllConfirmation
        ) {
            Task { await viewModel.deleteAllAccounts() }
        }
        // "Share usage analytics" switched OFF: explained first, confirmed
        // in the sheet. Any other way out keeps analytics ON; the Audit
        // opens once the sheet is gone.
        .sheet(isPresented: $viewModel.uiState.showAnalyticsOptOut, onDismiss: {
            viewModel.cancelAnalyticsOptOut()
            if viewModel.takePendingNetworkAudit() {
                // "Open Audit" from the sheet: straight to what analytics send.
                homeCoordinator.navigateToNetworkAudit(initialFilter: .telemetry)
            }
        }) {
            AnalyticsOptOutSheet(
                showsNetworkAudit: viewModel.uiState.showsNetworkAudit,
                onOpenAudit: { viewModel.openNetworkAuditFromAnalyticsOptOut() },
                onKeepOn: { viewModel.keepAnalyticsOn() },
                onTurnOff: { viewModel.confirmAnalyticsOptOut() }
            )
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
    /// attention (orange) and one chip per store. No header.
    private func buildAccountsSection() -> some View {
        Section {
            StackTrackedButton(.accounts, on: .settings) {
                homeCoordinator.navigateToAccountsList()
            } label: {
                StackAccountsSummaryView(summary: viewModel.uiState.accountsSummary)
            }
            .foregroundStyle(.primary)
            // UI tests: opens Settings › Accounts.
            .accessibilityIdentifier("settings.accounts")
        }
    }

    /// Settings › Features: the pre-review checklist, Push and the
    /// Authenticator's settings.
    private func buildFeaturesSection() -> some View {
        Section {
            buildPreReviewChecklistRow()
            buildPushRow()
            buildAuthenticatorRow()
        } header: {
            Text(String(localized: "Features", comment: "Settings: header of the Features section (pre-review checklist, Push, Authenticator)."))
        }
    }

    /// Settings › Security & Privacy: the app lock, usage analytics and the
    /// network Audit (when available).
    private func buildSecurityAndPrivacySection() -> some View {
        Section {
            // The app lock rows, with their own ViewModel.
            AppLockSettingsRowsFactory.build()
            buildAnalyticsRow()
            if viewModel.uiState.showsNetworkAudit {
                buildNetworkAuditRow()
            }
        } header: {
            Text(String(localized: "Security & Privacy", comment: "Settings: header of the Security & Privacy section (app lock, usage analytics, network audit)."))
        } footer: {
            if viewModel.uiState.showsNetworkAudit {
                Text(String(localized: "Only screens visited and buttons tapped are collected. Account names, keys, bundle IDs and your app data are never sent. Check it in the Audit.", comment: "Settings › Privacy footer when the network audit is available."))
            } else {
                Text(String(localized: "Only screens visited and buttons tapped are collected. Account names, keys, bundle IDs and your app data are never sent."))
            }
        }
    }

    /// Settings › Backup (flag `fullBackup`): export everything to one
    /// encrypted file to move to a new iPhone, and import it there.
    private func buildBackupSection() -> some View {
        Section {
            StackTrackedButton(.exportBackup, on: .settings) {
                homeCoordinator.navigateToBackupExport()
            } label: {
                StackListRow(
                    icon: "externaldrive.fill.badge.icloud",
                    iconColor: .blue,
                    title: String(localized: "backup.export.title", defaultValue: "Export Backup", comment: "Backup export: screen title, and the Settings › Backup row that opens it."),
                    subtitle: String(localized: "settings.backup.export.subtitle", defaultValue: "Accounts, projects and settings in an encrypted file", comment: "Settings › Backup: subtitle of the Export Backup row.")
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("settings.backup.export")
            StackTrackedButton(.importBackup, on: .settings) {
                homeCoordinator.navigateToBackupImport()
            } label: {
                StackListRow(
                    icon: "square.and.arrow.down.fill",
                    iconColor: .green,
                    title: String(localized: "backup.import.title", defaultValue: "Import Backup", comment: "Backup import: screen title, and the Settings › Backup row that opens it."),
                    subtitle: String(localized: "settings.backup.import.subtitle", defaultValue: "Bring everything from another iPhone", comment: "Settings › Backup: subtitle of the Import Backup row.")
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("settings.backup.import")
        } header: {
            Text(String(localized: "settings.backup.header", defaultValue: "Backup", comment: "Settings: header of the Backup section (export and import a full backup)."))
        } footer: {
            buildBackupFooter()
        }
    }

    private func buildBackupFooter() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(localized: "settings.backup.footer", defaultValue: "To change iPhone: export here, open the file on the new device and import.", comment: "Settings › Backup: footer explaining how to move to a new iPhone."))
            if let lastBackupAt = viewModel.uiState.lastBackupAt {
                Text(String(localized: "settings.backup.lastBackup", defaultValue: "Last backup: \(lastBackupAt.formatted(date: .abbreviated, time: .shortened))",
                            comment: "Settings › Backup: footer line with when the last backup was saved; the argument is a date and time."))
                    .accessibilityIdentifier("settings.backup.lastBackup")
            }
        }
    }

    /// Settings › System: the iOS Settings page and, when shown, iCloud Sync.
    private func buildSystemSection() -> some View {
        Section {
            buildSystemSettingsRow()
            if viewModel.uiState.showsICloudSync {
                buildICloudSyncRow()
            }
        } header: {
            Text(String(localized: "System", comment: "Settings: header of the System section (Open iOS Settings, iCloud Sync)."))
        } footer: {
            if viewModel.uiState.showsICloudSync {
                Text(String(localized: "Sync your accounts and settings across your devices with iCloud. Coming soon.", comment: "Settings: footer of the disabled iCloud Sync toggle."))
            }
        }
    }

    // MARK: - Rows

    private func buildPreReviewChecklistRow() -> some View {
        StackToggleRow(
            icon: "checklist",
            iconColor: .blue,
            title: String(localized: "Check list pre review"),
            subtitle: String(localized: "Shows a checklist before submitting for Apple review"),
            isOn: Binding(
                get: { viewModel.uiState.preReviewChecklistEnabled },
                set: { viewModel.setPreReviewChecklistEnabled($0) }
            )
        )
    }

    /// Settings › Push: live CI runs on the Lock
    /// Screen, per repository.
    private func buildPushRow() -> some View {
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

    /// Settings › Authenticator Settings: the only way
    /// to the Authenticator's settings.
    private func buildAuthenticatorRow() -> some View {
        Button {
            homeCoordinator.navigateToAuthenticator(.settings)
        } label: {
            StackListRow(
                icon: "lock.shield.fill",
                iconColor: .indigo,
                title: String(localized: "Authenticator Settings", comment: "Settings: row that opens the Authenticator settings, and that screen's title."),
                subtitle: String(localized: "Hidden codes and grouping", comment: "Settings: subtitle of the Authenticator Settings row.")
            )
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("settings.authenticator")
    }

    /// Switching it OFF presents the opt-out sheet first (the switch stays
    /// ON until confirmed); switching it ON applies right away.
    private func buildAnalyticsRow() -> some View {
        StackToggleRow(
            icon: "chart.bar.fill",
            iconColor: .orange,
            title: String(localized: "Share usage analytics"),
            subtitle: String(localized: "Sends anonymous usage data to help improve StackConnect"),
            isOn: Binding(
                get: { viewModel.uiState.analyticsEnabled },
                set: { viewModel.requestAnalyticsChange($0) }
            )
        )
        .accessibilityIdentifier("settings.analytics")
    }

    private func buildNetworkAuditRow() -> some View {
        StackTrackedButton(.networkAudit, on: .settings) {
            homeCoordinator.navigateToNetworkAudit()
        } label: {
            StackListRow(
                icon: "checklist.checked",
                iconColor: .green,
                title: String(localized: "Audit", comment: "Settings › Privacy: row that opens the network audit."),
                subtitle: String(localized: "See everything the app sends and receives", comment: "Settings › Privacy: subtitle of the Audit row."),
                titleBadge: String(localized: "NEW", comment: "Badge of a new feature.")
            )
        }
        .foregroundStyle(.primary)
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
    /// Its footer is the System section's footer.
    private func buildICloudSyncRow() -> some View {
        StackToggleRow(
            icon: "icloud.fill",
            iconColor: .cyan,
            title: String(localized: "iCloud Sync", comment: "Settings: app-wide iCloud sync toggle (coming soon, disabled)."),
            isOn: .constant(viewModel.uiState.iCloudSyncEnabled)
        )
        .disabled(true)
        .accessibilityIdentifier("settings.iCloudSync")
    }

    // MARK: - About, Data, Developer Tools

    /// Settings › About: Support the Project, GitHub and License.
    private func buildAboutSection() -> some View {
        Section {
            StackTrackedButton(.supportProject, on: .settings) {
                homeCoordinator.navigateToTipJar()
            } label: {
                StackListRow(icon: "heart.fill", iconColor: .pink, title: String(localized: "Support the Project"))
            }
            .foregroundStyle(.primary)

            Link(destination: URL(string: "https://github.com/r1b2ns/stack-connect")!) {
                StackListRow(
                    icon: "chevron.left.forwardslash.chevron.right",
                    iconColor: .purple,
                    title: String(localized: "GitHub"),
                    opensExternally: true
                )
            }
            // The title in the primary color, not the Link's tint.
            .foregroundStyle(.primary)
            .trackOpenURL(.github, on: .settings)

            StackTrackedButton(.license, on: .settings) {
                homeCoordinator.navigateToLicense()
            } label: {
                StackListRow(icon: "doc.text.fill", iconColor: .gray, title: String(localized: "License"))
            }
            .foregroundStyle(.primary)
        } header: {
            Text(String(localized: "About", comment: "Settings: header of the About section (Support the Project, GitHub, License)."))
        }
    }

    /// Settings › Data: "Delete All Accounts" (always shown, even without
    /// accounts: it is a factory reset), confirmation first.
    private func buildDataSection() -> some View {
        Section {
            Button(role: .destructive) {
                viewModel.requestDeleteAllAccounts()
            } label: {
                StackListRow(
                    icon: "trash.fill",
                    iconColor: .red,
                    title: String(localized: "Delete All Accounts"),
                    titleColor: .red,
                    accessory: StackListRow.Accessory.none
                )
            }
            .accessibilityIdentifier("settings.deleteAllAccounts")
        } header: {
            Text(String(localized: "Data", comment: "Settings: header of the Data section (Delete All Accounts, a full reset)."))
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
                StackListRow(
                    icon: "ladybug.fill",
                    iconColor: .orange,
                    title: String(localized: "Open StackAudit", comment: "Settings › Developer Tools (debug builds only): row that opens the StackAudit debug inspector. StackAudit is a product name."),
                    subtitle: String(localized: "Requests, analytics and feature flags of this debug build. Shaking the device opens it too.", comment: "Settings › Developer Tools (debug builds only): subtitle of the Open StackAudit row."),
                    accessory: .presents
                )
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
