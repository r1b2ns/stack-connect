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
    @StateObject private var coordinator = PushSettingsCoordinator()
    @StateObject private var viewModel = PushSettingsViewModel()

    var body: some View {
        PushSettingsView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Settings › Push (flag `ciLiveActivity`): the repositories whose CI runs
/// follow live on the Lock Screen and in the Dynamic Island, each with its
/// scope (my runs / all runs). Pushed on the Settings stack
/// (`HomeRoute.pushSettings`).
struct PushSettingsView<ViewModel: PushSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: PushSettingsCoordinator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            buildHeaderSection()
            buildStatusSection()
            buildNotificationsSections()
            buildAccountSections()
            buildComingSoonSection()
        }
        .navigationTitle(String(localized: "Push", comment: "Settings: row that opens Settings › Push (live CI runs on the Lock Screen), and that screen's title."))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.pushSettings)
        .overlay {
            if viewModel.uiState.isLoading && viewModel.uiState.accounts.isEmpty {
                ProgressView()
            }
        }
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        // Back from iOS Settings: Live Activities or notifications may be
        // allowed now.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            viewModel.refreshActivitiesAuthorization()
            Task { await viewModel.refreshNotificationAuthorization() }
        }
    }

    // MARK: - Sections

    private func buildHeaderSection() -> some View {
        Section {
            StackNoticeRow(text: String(localized: "Follow your CI runs live on the Lock Screen and in the Dynamic Island, from the moment they start. Turn on the repositories to follow.",
                                        comment: "Settings › Push: what the screen does."))
            if !viewModel.uiState.areActivitiesEnabled {
                StackNoteBox(text: String(localized: "Live Activities are off for StackConnect. Turn them on in Settings to see your runs.",
                                          comment: "Settings › Push: Live Activities are disabled for the app in iOS Settings."))
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                Button(String(localized: "Open Settings", comment: "Settings › Push: opens the app's page in iOS Settings to allow Live Activities.")) {
                    coordinator.openSystemSettings()
                }
                .accessibilityIdentifier("pushSettings.openSystemSettings")
            }
        }
    }

    @ViewBuilder
    private func buildStatusSection() -> some View {
        switch viewModel.uiState.status {
        case .loading, .notRegistered, .ready:
            EmptyView()
        case .notEnabled(let ownerId):
            Section {
                StackNoticeRow(text: String(localized: "Not enabled for this device yet.",
                                            comment: "Settings › Push: the push service doesn't deliver to this device yet."))
                if viewModel.uiState.showsOwnerId {
                    StackCopyableRow(label: String(localized: "Owner ID", comment: "Settings › Push (debug builds only): this device's owner id on the push service."),
                                     value: ownerId, isMonospaced: true, isStacked: true) {
                        coordinator.copyToPasteboard(ownerId)
                    }
                }
            }
        case .unavailable(let message):
            Section {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// The code host alerts (once the device is on the relay): whether
    /// notifications are allowed, then one toggle per category, grouped.
    @ViewBuilder
    private func buildNotificationsSections() -> some View {
        if viewModel.uiState.showsNotifications {
            Section {
                StackNoticeRow(text: String(localized: "Get a notification when something happens in the repositories turned on below.",
                                            comment: "Settings › Push › Notifications: what the alert toggles do."))
                if viewModel.uiState.areNotificationsDenied {
                    StackNoteBox(text: String(localized: "Notifications are off for StackConnect. Turn them on in Settings to get these alerts.",
                                              comment: "Settings › Push › Notifications: notifications are denied for the app in iOS Settings."))
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    Button(String(localized: "Open Settings", comment: "Opens the app's page in the Settings app.")) {
                        coordinator.openSystemSettings()
                    }
                    .accessibilityIdentifier("pushSettings.notifications.openSystemSettings")
                }
                if let message = viewModel.uiState.alertPreferencesError {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text(String(localized: "Notifications", comment: "Settings › Push: header of the code host alert toggles."))
            }
            if viewModel.uiState.alertPreferences != nil {
                ForEach(PushAlertCategoryGroup.allCases) { group in
                    Section {
                        ForEach(group.categories) { category in
                            buildAlertCategoryToggle(category)
                        }
                    } header: {
                        Text(group.title)
                    }
                }
            }
        }
    }

    private func buildAlertCategoryToggle(_ category: PushAlertCategory) -> some View {
        let isUpdating = viewModel.uiState.updatingCategories.contains(category)
        return Toggle(isOn: Binding(get: { viewModel.uiState.isAlertCategoryOn(category) },
                                    set: { isOn in Task { await viewModel.setAlertCategory(category, isOn: isOn) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(category.title)
                Text(category.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(isUpdating)
        .accessibilityIdentifier("pushSettings.alert.\(category.rawValue)")
    }

    @ViewBuilder
    private func buildAccountSections() -> some View {
        if !viewModel.uiState.isLoading && !viewModel.uiState.hasGitHubAccounts {
            Section {
                StackNoticeRow(text: String(localized: "Connect a GitHub account to follow its CI runs here.",
                                            comment: "Settings › Push: no GitHub account connected."))
            }
        }
        ForEach(viewModel.uiState.accounts) { section in
            Section {
                if let message = section.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                ForEach(section.repositories) { row in
                    PushSettingsRepositoryRowView(
                        row: row,
                        onToggle: { isOn in Task { await viewModel.setEnabled(isOn, repositoryId: row.id, accountId: section.id) } },
                        onScope: { scope in Task { await viewModel.setScope(scope, repositoryId: row.id, accountId: section.id) } },
                        onRetry: { Task { await viewModel.retry(repositoryId: row.id, accountId: section.id) } }
                    )
                }
            } header: {
                Text(section.account.name)
            }
        }
    }

    @ViewBuilder
    private func buildComingSoonSection() -> some View {
        let hosts = viewModel.uiState.comingSoonHosts
        if !hosts.isEmpty {
            Section {
                ForEach(hosts, id: \.self) { host in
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
        }
    }
}

// MARK: - Repository row

/// One repository: its toggle, the scope picker and, after a failure, the
/// reason with Retry.
private struct PushSettingsRepositoryRowView: View {

    let row: PushSettingsRepositoryRow
    let onToggle: (Bool) -> Void
    let onScope: (CIPushScope) -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { row.inFlight.map { $0 != .disable } ?? row.isOn }, set: { onToggle($0) })) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.repository.name)
                            .foregroundStyle(.primary)
                        Text(row.repository.fullPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if row.isBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
            }
            .disabled(row.isBusy)
            .accessibilityIdentifier("pushSettings.toggle.\(row.repository.fullPath)")

            Picker(String(localized: "Runs", comment: "Settings › Push: picker of which runs of a repository show live (mine or all)."),
                   selection: Binding(get: { row.scope }, set: { onScope($0) })) {
                Text(String(localized: "My runs", comment: "Settings › Push: scope, only the runs the user started.")).tag(CIPushScope.mine)
                Text(String(localized: "All runs", comment: "Settings › Push: scope, every run of the repository.")).tag(CIPushScope.all)
            }
            .pickerStyle(.segmented)
            .disabled(row.isBusy)

            if let message = row.errorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if row.failedAction != nil {
                        Button(String(localized: "Retry"), action: onRetry)
                            .font(.footnote)
                            .buttonStyle(.borderless)
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
