import SwiftUI

// MARK: - Factory

@MainActor
struct AppStorePushSettingsViewFactory {
    /// - Parameter accountScope: the only account to show (opened from the
    ///   account's settings); `nil` for every App Store Connect account.
    /// - Parameter itemScope: the only apps to show (opened from an app or
    ///   a project); `nil` for every app.
    static func build(accountScope: String? = nil, itemScope: PushSettingsItemScope? = nil) -> some View {
        AppStorePushSettingsEntry(accountScope: accountScope, itemScope: itemScope)
    }
}

// MARK: - Entry

private struct AppStorePushSettingsEntry: View {
    @StateObject private var coordinator = PushSettingsCoordinator()
    @StateObject private var viewModel: AppStorePushSettingsViewModel

    init(accountScope: String?, itemScope: PushSettingsItemScope?) {
        _viewModel = StateObject(wrappedValue: AppStorePushSettingsViewModel(accountScope: accountScope, itemScope: itemScope))
    }

    var body: some View {
        AppStorePushSettingsView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Settings › Push › App Store Connect: the App
/// Store Connect alert categories and, per App Store Connect account added on
/// this device, its apps: each one's webhook on or off, "Send test" and the
/// last delivery. Imported accounts say why they can't (D7). Pushed on the
/// Settings stack (`HomeRoute.pushSettingsAppStoreConnect`) from Settings ›
/// Push, or for one account only (`HomeRoute.accountPushSettings`, titled
/// with its name) from the account's settings.
struct AppStorePushSettingsView<ViewModel: AppStorePushSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: PushSettingsCoordinator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            // No account: the empty state alone (overlay), nothing to set up.
            if !viewModel.uiState.showsEmptyState {
                if !viewModel.uiState.isSearching {
                    buildHeaderSection()
                    buildLiveActivitiesSection()
                    buildStatusSection()
                    buildNotificationsSections()
                }
                buildAccountSections()
            }
        }
        // A toggle that went through moves its row between the groups.
        .animation(.default, value: viewModel.uiState.receivingAppIds)
        .navigationTitle(viewModel.uiState.title)
        .navigationBarTitleDisplayMode(.inline)
        .stackSearchable(
            text: $viewModel.uiState.searchQuery,
            prompt: String(localized: "Search apps"),
            resultCount: viewModel.uiState.visibleAppCount,
            on: .pushSettingsAppStoreConnect,
            isEnabled: viewModel.uiState.showsSearch
        )
        .trackScreen(.pushSettingsAppStoreConnect)
        .overlay {
            if viewModel.uiState.isLoading && viewModel.uiState.accounts.isEmpty {
                ProgressView()
            } else if viewModel.uiState.showsEmptyState {
                PushSettingsNoAccountState(provider: viewModel.uiState.provider, message: Self.noAccountMessage,
                                           canConnect: viewModel.uiState.canConnectAccount) {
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
        // "See plans" (no subscription) and the one-time prompt after the
        // subscription lapsed; back from the flow, the status is read again.
        .pushSettingsAccess(coordinator: coordinator, lapsePrompt: viewModel.uiState.lapsePrompt,
                            onLapseAnswer: { remove in Task { await viewModel.answerLapsePrompt(removeWebhooks: remove) } },
                            webhookRemoval: viewModel.uiState.webhookRemoval,
                            onWebhookRemovalClosed: { Task { await viewModel.webhookRemovalClosed() } },
                            onFlowFinished: { Task { await viewModel.load() } })
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            viewModel.refreshActivitiesAuthorization()
            Task { await viewModel.refreshNotificationAuthorization() }
        }
    }

    private static var noAccountMessage: String {
        String(localized: "Connect an App Store Connect account to get its alerts here.",
               comment: "Settings › Push › App Store Connect: no App Store Connect account connected.")
    }

    // MARK: - Sections

    private func buildHeaderSection() -> some View {
        Section {
            StackNoticeRow(text: String(localized: "Get a notification the moment App Store Connect reports a change, and follow App Review live on the Lock Screen. Turn on the apps to follow.",
                                        comment: "Settings › Push › App Store Connect: what the screen does."))
        }
    }

    private func buildLiveActivitiesSection() -> some View {
        PushSettingsLiveActivitiesSection(
            isEnabled: viewModel.uiState.areActivitiesEnabled,
            message: String(localized: "Live Activities are off for StackConnect. Turn them on in Settings to follow App Review on the Lock Screen.",
                            comment: "Settings › Push › App Store Connect: Live Activities are disabled for the app in iOS Settings."),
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

    /// Once the device is on the relay: whether notifications are allowed,
    /// then the App Store Connect categories.
    @ViewBuilder
    private func buildNotificationsSections() -> some View {
        if viewModel.uiState.showsNotifications {
            Section {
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
                    PushSettingsWarningLabel(message: message)
                }
                if viewModel.uiState.alertPreferences != nil {
                    ForEach(PushAlertCategory.appStoreConnect) { category in
                        PushAlertCategoryToggle(category: category, isOn: viewModel.uiState.isAlertCategoryOn(category),
                                                isUpdating: viewModel.uiState.updatingCategories.contains(category)) { isOn in
                            Task { await viewModel.setAlertCategory(category, isOn: isOn) }
                        }
                    }
                }
            } header: {
                Text(String(localized: "Notifications", comment: "Settings › Push: header of the code host alert toggles."))
            }
        }
    }

    @ViewBuilder
    private func buildAccountSections() -> some View {
        if viewModel.uiState.hasLoaded && !viewModel.uiState.isLoading && !viewModel.uiState.hasAccounts && !viewModel.uiState.isSearching {
            // One account's screen whose account is gone.
            Section {
                StackNoticeRow(text: Self.noAccountMessage)
            }
        }
        let groups = viewModel.uiState.groupedApps
        // The apps receiving alerts first, each with its account (none on
        // one account's screen: the title names it).
        if groups.showsReceiving {
            StackReceivingAlertsSection {
                ForEach(groups.receiving) { item in
                    buildAppRow(item.row, section: item.section,
                                ownerName: viewModel.uiState.isScoped ? nil : item.section.account.name)
                }
            }
        }
        ForEach(groups.others) { section in
            Section {
                if let reason = section.unavailableReason, !viewModel.uiState.isSearching {
                    StackNoteBox(text: reason)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
                if section.apps.isEmpty && !viewModel.uiState.isSearching {
                    if viewModel.uiState.itemScope != nil {
                        StackNoticeRow(text: String(localized: "This app isn't in the account's app list right now.",
                                                    comment: "Push settings opened from an app or a project: the app wasn't found in its account's list."))
                    } else {
                        StackNoticeRow(text: String(localized: "No apps yet. They show here after the next sync.",
                                                    comment: "Settings › Push › App Store Connect: an account with no stored app."))
                    }
                }
                ForEach(section.apps) { row in
                    buildAppRow(row, section: section, ownerName: nil)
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

    private func buildAppRow(_ row: AppStorePushAppRow, section: AppStorePushAccountSection, ownerName: String?) -> some View {
        AppStorePushAppRowView(
            row: row,
            isEligible: section.isEligible,
            ownerName: ownerName,
            onToggle: { isOn in Task { await viewModel.setEnabled(isOn, appId: row.id, accountId: section.id) } },
            onSendTest: { Task { await viewModel.sendTest(appId: row.id, accountId: section.id) } },
            onRecreate: { Task { await viewModel.recreate(appId: row.id, accountId: section.id) } },
            onRetry: { Task { await viewModel.retry(appId: row.id, accountId: section.id) } },
            onRevenueToggle: { isOn in Task { await viewModel.setRevenueAlerts(isOn, appId: row.id, accountId: section.id) } },
            onRevenueRetry: { Task { await viewModel.retryRevenueAlerts(appId: row.id, accountId: section.id) } }
        )
    }
}

// MARK: - App row

/// One app: its icon, name and bundle id with the toggle; once on, "Send
/// test" and the last delivery ("Recreate" when the webhook was deleted in
/// App Store Connect); after a failure, the reason with Retry.
/// Under it, "Revenue alerts" (its App Store Server Notifications).
private struct AppStorePushAppRowView: View {

    let row: AppStorePushAppRow
    let isEligible: Bool
    /// "Receiving alerts" mixes the accounts: the app's account, under its
    /// bundle id.
    let ownerName: String?
    let onToggle: (Bool) -> Void
    let onSendTest: () -> Void
    let onRecreate: () -> Void
    let onRetry: () -> Void
    let onRevenueToggle: (Bool) -> Void
    let onRevenueRetry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { row.showsOn }, set: { onToggle($0) })) {
                HStack(spacing: 10) {
                    StackAppIcon(url: row.app.iconUrl.flatMap(URL.init(string:)), size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.app.name)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(row.app.bundleId)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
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
            // An imported account's app can still be turned off.
            .disabled(row.isBusy || (!isEligible && !row.isOn))
            .accessibilityIdentifier("pushSettings.asc.toggle.\(row.app.bundleId)")

            if row.isOn {
                buildDeliveryLine()
            }

            if let message = row.errorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    PushSettingsWarningLabel(message: message)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // A key role only the Account Holder or an Admin fixes.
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

            if isEligible || row.isRevenueOn {
                buildRevenueSection()
            }
        }
        .padding(.vertical, 2)
    }

    /// "Revenue alerts": the toggle, then why it's off or what failed.
    @ViewBuilder
    private func buildRevenueSection() -> some View {
        Divider()
        Toggle(isOn: Binding(get: { row.revenueInFlight.map { $0 == .enable } ?? row.isRevenueOn }, set: { onRevenueToggle($0) })) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Revenue alerts", comment: "Settings › Push › App Store Connect: per-app toggle that sends the app's App Store Server Notifications (purchases, subscriptions, refunds) to StackConnect."))
                        .font(.subheadline)
                    Text(String(localized: "Uses the app's App Store Server Notifications URL, only when it has none.",
                                comment: "Settings › Push › App Store Connect: caption of the per-app 'Revenue alerts' toggle. 'App Store Server Notifications' is Apple's feature name."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if row.isRevenueBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        // An imported account's app can still be turned off.
        .disabled(row.isRevenueBusy || (!isEligible && !row.isRevenueOn))
        .accessibilityIdentifier("pushSettings.asc.revenue.\(row.app.id)")

        if let notice = row.revenueNotice {
            StackNoteBox(text: notice.message)
        }
        if let message = row.revenueErrorMessage {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PushSettingsWarningLabel(message: message)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let request = row.revenuePermissionRequest {
                    StackPermissionRequestShareLink(request: request, style: .icon)
                        .font(.footnote)
                }
                if row.revenueFailedAction != nil {
                    Button(String(localized: "Retry"), action: onRevenueRetry)
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
            }
        }
    }

    /// The last delivery, and "Send test" (enabled webhooks only, D14), or
    /// "Recreate" for a webhook deleted in App Store Connect.
    private func buildDeliveryLine() -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let text = deliveryText {
                Label(text.title, systemImage: text.symbol)
                    .font(.caption)
                    .foregroundStyle(text.color)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            if row.isWebhookRemoved {
                Button(String(localized: "Recreate", comment: "Settings › Push › App Store Connect: creates a new webhook for an app whose webhook was deleted in App Store Connect.")) {
                    onRecreate()
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                .disabled(!row.canRecreate)
                .accessibilityIdentifier("pushSettings.asc.recreate.\(row.app.bundleId)")
            } else if row.entry?.isEnabled == true {
                Button(String(localized: "Send Test", comment: "Settings › Push › App Store Connect: sends a test event to the app's webhook.")) {
                    onSendTest()
                }
                .font(.footnote)
                .buttonStyle(.borderless)
                .disabled(!row.canSendTest)
                .accessibilityIdentifier("pushSettings.asc.test.\(row.app.bundleId)")
            }
        }
    }

    private var deliveryText: (title: String, symbol: String, color: Color)? {
        if row.isWebhookRemoved, let title = AppStorePushDeliveryLine.title(for: .removed) {
            return (title, "exclamationmark.triangle", .orange)
        }
        if row.isWebhookDisabled {
            return (String(localized: "Webhook turned off in App Store Connect", comment: "Settings › Push › App Store Connect: the app's webhook is disabled (D14), so nothing is delivered."),
                    "pause.circle", .orange)
        }
        if row.didSendTest {
            return (String(localized: "Test sent", comment: "Settings › Push › App Store Connect: App Store Connect accepted the test event."),
                    "paperplane", .secondary)
        }
        guard let status = row.lastDelivery,
              let title = AppStorePushDeliveryLine.title(for: status) else { return nil }
        switch status {
        case .unavailable:
            return nil
        case .none:
            return (title, "tray", .secondary)
        case .pending:
            return (title, "clock", .secondary)
        case .succeeded:
            return (title, "checkmark.circle", .green)
        case .failed:
            return (title, "exclamationmark.circle", .orange)
        case .removed:
            return (title, "exclamationmark.triangle", .orange)
        }
    }
}
