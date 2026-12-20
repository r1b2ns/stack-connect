import SwiftUI

// MARK: - Factory

@MainActor
struct GitHubPushSettingsViewFactory {
    /// Settings › Push › GitHub, › GitLab or › Azure DevOps (the same screen
    /// for its host).
    /// - Parameter accountScope: the only account to show, with its
    ///   repositories (opened from the account's settings); `nil` for every
    ///   account of `host`.
    /// - Parameter itemScope: the only repositories to show (opened from a
    ///   repository or a project); `nil` for every repository.
    static func build(host: CodeHostKind = .github, accountScope: String? = nil,
                      itemScope: PushSettingsItemScope? = nil) -> some View {
        GitHubPushSettingsEntry(host: host, accountScope: accountScope, itemScope: itemScope)
    }
}

// MARK: - Entry

private struct GitHubPushSettingsEntry: View {
    @StateObject private var coordinator = PushSettingsCoordinator()
    @StateObject private var viewModel: PushSettingsViewModel

    init(host: CodeHostKind, accountScope: String?, itemScope: PushSettingsItemScope?) {
        _viewModel = StateObject(wrappedValue: PushSettingsViewModel(host: host, accountScope: accountScope, itemScope: itemScope))
    }

    var body: some View {
        GitHubPushSettingsView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Settings › Push › GitHub, GitLab or Azure DevOps: everything
/// about the host's pushes. The relay status, the code host alert
/// categories and the repositories whose CI runs follow live on the Lock
/// Screen and in the Dynamic Island, each with its scope (my runs / all
/// runs). Pushed on the Settings stack (`HomeRoute.pushSettingsGitHub` /
/// `.pushSettingsGitLab` / `.pushSettingsAzureDevOps`) from Settings › Push,
/// or for one account and its repositories only
/// (`HomeRoute.accountPushSettings`, titled with its name) from the
/// account's settings.
struct GitHubPushSettingsView<ViewModel: PushSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: PushSettingsCoordinator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            // No account: the empty state alone (overlay), nothing to set up.
            // While searching only the matching repositories show, like
            // Settings › Accounts hides its other sections.
            if !viewModel.uiState.showsEmptyState {
                if !viewModel.uiState.isSearching {
                    buildLiveActivitiesSection()
                    buildStatusSection()
                    buildNotificationsSections()
                }
                buildAccountSections()
            }
        }
        // A toggle that went through moves its row between the groups.
        .animation(.default, value: viewModel.uiState.receivingRepositoryIds)
        .navigationTitle(viewModel.uiState.title)
        .navigationBarTitleDisplayMode(.inline)
        .stackSearchable(
            text: $viewModel.uiState.searchQuery,
            prompt: String(localized: "Search repositories", comment: "Code host account: placeholder of the repository search."),
            resultCount: viewModel.uiState.visibleRepositoryCount,
            on: screen,
            isEnabled: viewModel.uiState.showsSearch
        )
        .trackScreen(screen)
        .overlay {
            if viewModel.uiState.isLoading && viewModel.uiState.accounts.isEmpty {
                ProgressView()
            } else if viewModel.uiState.showsEmptyState {
                // Code host accounts can always be added.
                PushSettingsNoAccountState(provider: viewModel.uiState.provider, message: buildNoAccountText(),
                                           canConnect: true) {
                    coordinator.presentWizard(viewModel.connectAccount())
                }
            } else if viewModel.uiState.showsNoResults {
                ContentUnavailableView.search(text: viewModel.uiState.searchQuery)
            }
        }
        // Back from the wizard: a new account shows at once.
        .pushSettingsAccountWizard(coordinator: coordinator) {
            Task { await viewModel.load() }
        }
        // Azure DevOps: the token lacks the push scopes ("Update Token").
        .codeReadOnlyTokenFlow(
            viewModel.uiState.tokenFlow, host: viewModel.uiState.host, purpose: .push, account: viewModel.uiState.tokenAccount,
            onCloseSheet: { viewModel.closeTokenSheet(updateToken: $0) },
            onSheetDismiss: { viewModel.tokenSheetDidDismiss() },
            onTokenUpdateFinished: { Task { await viewModel.tokenUpdateDidFinish() } }
        )
        // "See plans" (no subscription) and the one-time prompt after the
        // subscription lapsed; back from the flow, the status is read again.
        .pushSettingsAccess(coordinator: coordinator, lapsePrompt: viewModel.uiState.lapsePrompt,
                            onLapseAnswer: { remove in Task { await viewModel.answerLapsePrompt(removeWebhooks: remove) } },
                            webhookRemoval: viewModel.uiState.webhookRemoval,
                            onWebhookRemovalClosed: { Task { await viewModel.webhookRemovalClosed() } },
                            onFlowFinished: { Task { await viewModel.load() } })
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

    private var screen: AnalyticsScreen { viewModel.uiState.host.pushSettingsScreen }

    // MARK: - Sections

    /// Live Activities are off for the app: the runs can't show (Open
    /// Settings).
    private func buildLiveActivitiesSection() -> some View {
        PushSettingsLiveActivitiesSection(
            isEnabled: viewModel.uiState.areActivitiesEnabled,
            message: String(localized: "Live Activities are off for StackConnect. Turn them on in Settings to see your runs.",
                            comment: "Settings › Push: Live Activities are disabled for the app in iOS Settings."),
            onOpenSettings: { coordinator.openSystemSettings() }
        )
    }

    private func buildStatusSection() -> some View {
        PushSettingsStatusSection(status: viewModel.uiState.status, showsOwnerId: viewModel.uiState.showsOwnerId,
                                  onCopyOwnerId: { coordinator.copyToPasteboard($0) },
                                  onRetryActivation: { Task { await viewModel.retryActivation() } },
                                  onSubscribe: { Task { coordinator.presentSubscriptionFlow(await viewModel.subscriptionFlowRequest()) } },
                                  onRetry: { Task { await viewModel.load() } })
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
                    StackNotificationsDeniedNotice(buttonIdentifier: "pushSettings.notifications.openSystemSettings") {
                        coordinator.openSystemSettings()
                    }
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
                ForEach(viewModel.uiState.shownGroups) { group in
                    Section {
                        ForEach(viewModel.uiState.shownCategories(of: group)) { category in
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
        PushAlertCategoryToggle(category: category, isOn: viewModel.uiState.isAlertCategoryOn(category),
                                isUpdating: viewModel.uiState.updatingCategories.contains(category)) { isOn in
            Task { await viewModel.setAlertCategory(category, isOn: isOn) }
        }
    }

    @ViewBuilder
    private func buildAccountSections() -> some View {
        if viewModel.uiState.hasLoaded && !viewModel.uiState.isLoading && !viewModel.uiState.hasAccounts && !viewModel.uiState.isSearching {
            Section {
                StackNoticeRow(text: buildNoAccountText())
            }
        }
        let groups = viewModel.uiState.groupedRepositories
        // The repositories receiving alerts first, each with its account
        // (none on one account's screen: the title names it).
        if groups.showsReceiving {
            StackReceivingAlertsSection {
                ForEach(groups.receiving) { item in
                    buildRepositoryRow(item.row, accountId: item.section.id,
                                       ownerName: viewModel.uiState.isScoped ? nil : item.section.account.name)
                }
            }
        }
        ForEach(groups.others) { section in
            Section {
                if let message = section.errorMessage, !viewModel.uiState.isSearching {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if section.repositories.isEmpty && !viewModel.uiState.isSearching {
                    if viewModel.uiState.itemScope != nil {
                        StackNoticeRow(text: String(localized: "This repository isn't in the account's repository list right now.",
                                                    comment: "Push settings opened from a repository or a project: the repository wasn't found in its account's list."))
                    } else {
                        StackNoticeRow(text: String(localized: "No repositories in this account yet.",
                                                    comment: "Settings › Push › GitHub, GitLab or Azure DevOps: an account whose repository list is empty."))
                    }
                }
                ForEach(section.repositories) { row in
                    buildRepositoryRow(row, accountId: section.id, ownerName: nil)
                }
            } header: {
                // Scoped: the title already names the account, unless
                // "Receiving alerts" is above (then it sets the rest apart).
                if viewModel.uiState.accountScope == nil || groups.showsReceiving {
                    Text(section.account.name)
                }
            }
        }
    }

    private func buildRepositoryRow(_ row: PushSettingsRepositoryRow, accountId: String, ownerName: String?) -> some View {
        PushSettingsRepositoryRowView(
            row: row,
            ownerName: ownerName,
            onToggle: { isOn in Task { await viewModel.setEnabled(isOn, repositoryId: row.id, accountId: accountId) } },
            onScope: { scope in Task { await viewModel.setScope(scope, repositoryId: row.id, accountId: accountId) } },
            onRetry: { Task { await viewModel.retry(repositoryId: row.id, accountId: accountId) } }
        )
    }
}

private extension GitHubPushSettingsView {
    func buildNoAccountText() -> String {
        switch viewModel.uiState.host {
        case .gitlab:
            return String(localized: "Connect a GitLab account to follow its CI runs here.",
                          comment: "Settings › Push › GitLab: no GitLab account connected.")
        case .azureDevOps:
            return String(localized: "Connect an Azure DevOps account to follow its CI runs here.",
                          comment: "Settings › Push › Azure DevOps: no Azure DevOps account connected.")
        case .github:
            return String(localized: "Connect a GitHub account to follow its CI runs here.",
                          comment: "Settings › Push: no GitHub account connected.")
        }
    }
}

// MARK: - Repository row

/// One repository: its toggle, the scope picker, the Azure DevOps "can't
/// delete subscriptions" note and, after a failure, the reason with Retry.
private struct PushSettingsRepositoryRowView: View {

    let row: PushSettingsRepositoryRow
    /// "Receiving alerts" mixes the accounts: the repository's account,
    /// under its path.
    let ownerName: String?
    let onToggle: (Bool) -> Void
    let onScope: (CIPushScope) -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { row.inFlight.map { $0 != .disable } ?? row.isOn }, set: { onToggle($0) })) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        StackRepositoryName(row.repository, lineLimit: nil)
                            .foregroundStyle(.primary)
                        Text(row.repository.fullPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let ownerName {
                            StackReceivingAlertsOwnerLabel(name: ownerName)
                        }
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

            if row.showsDeletePermissionWarning {
                StackNoticeRow(text: PushSettingsCopy.missingDeletePermissionWarning)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("pushSettings.deletePermissionNote.\(row.repository.fullPath)")
            }

            if let message = row.errorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // A permission only an admin grants: "Ask an Admin".
                    if let request = row.permissionRequest {
                        StackPermissionRequestShareLink(request: request, style: .icon)
                            .font(.footnote)
                    }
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
