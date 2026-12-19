import SwiftUI

// MARK: - Factory

@MainActor
struct GooglePlayPushSettingsViewFactory {
    /// - Parameter accountScope: the only account to show (opened from the
    ///   account's settings); `nil` for every Google Play account.
    /// - Parameter itemScope: the apps it was opened from (an app or a
    ///   project): their accounts show; `nil` for every Google Play account.
    static func build(accountScope: String? = nil, itemScope: PushSettingsItemScope? = nil) -> some View {
        GooglePlayPushSettingsEntry(accountScope: accountScope, itemScope: itemScope)
    }
}

// MARK: - Entry

private struct GooglePlayPushSettingsEntry: View {
    @StateObject private var coordinator = PushSettingsCoordinator()
    @StateObject private var viewModel: GooglePlayPushSettingsViewModel

    init(accountScope: String?, itemScope: PushSettingsItemScope?) {
        _viewModel = StateObject(wrappedValue: GooglePlayPushSettingsViewModel(accountScope: accountScope, itemScope: itemScope))
    }

    var body: some View {
        GooglePlayPushSettingsView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// Settings › Push › Google Play: the revenue
/// switches shared with the App Store and, per Google Play account added on
/// this device, its "Release and rollout alerts" (local, background sync)
/// and its "Revenue alerts" (a Pub/Sub push subscription in the
/// account's project), their categories and the Play Console step. Pushed
/// on the Settings stack (`HomeRoute.pushSettingsGooglePlay`) from Settings
/// › Push, or for one account only (`HomeRoute.accountPushSettings`, titled
/// with its name) from the account's settings.
struct GooglePlayPushSettingsView<ViewModel: GooglePlayPushSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: PushSettingsCoordinator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            // No account: the empty state alone (overlay), nothing to set up.
            if !viewModel.uiState.showsEmptyState {
                buildHeaderSection()
                PushSettingsStatusSection(status: viewModel.uiState.status, showsOwnerId: viewModel.uiState.showsOwnerId,
                                          onCopyOwnerId: { coordinator.copyToPasteboard($0) },
                                          onRetryActivation: { Task { await viewModel.retryActivation() } },
                                          onSubscribe: { Task { coordinator.presentSubscriptionFlow(await viewModel.subscriptionFlowRequest()) } },
                                          onRetry: { Task { await viewModel.load() } })
                buildNotificationsSection()
                buildAccountSections()
            }
        }
        // A toggle that went through moves its account between the groups.
        .animation(.default, value: viewModel.uiState.receivingAccounts.map(\.id))
        .navigationTitle(viewModel.uiState.title)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.pushSettingsGooglePlay)
        .overlay {
            if viewModel.uiState.isLoading && viewModel.uiState.accounts.isEmpty {
                ProgressView()
            } else if viewModel.uiState.showsEmptyState {
                PushSettingsNoAccountState(provider: viewModel.uiState.provider, message: Self.noAccountMessage,
                                           canConnect: viewModel.uiState.canConnectAccount) {
                    coordinator.presentWizard(viewModel.connectAccount())
                }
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
            Task { await viewModel.refreshNotificationAuthorization() }
        }
        .sheet(item: Binding(get: { viewModel.uiState.setup }, set: { if $0 == nil { viewModel.dismissSetup() } })) { setup in
            GooglePlayRevenueSetupSheet(
                setup: setup,
                onCopy: {
                    coordinator.copyToPasteboard(setup.topicName)
                    viewModel.didCopyTopic()
                },
                onWait: { await viewModel.waitForTestNotification() },
                onDone: { viewModel.dismissSetup() }
            )
        }
    }

    private static var noAccountMessage: String {
        String(localized: "Connect a Google Play account to get its revenue alerts here.",
               comment: "Settings › Push › Google Play: no Google Play account connected.")
    }

    // MARK: - Sections

    private func buildHeaderSection() -> some View {
        Section {
            StackNoticeRow(text: String(localized: "Get a notification for Google Play purchases, subscriptions, refunds and billing problems. StackConnect sets up Real-time developer notifications in the Google Cloud project of the account's key.",
                                        comment: "Settings › Push › Google Play: what the screen does. 'Real-time developer notifications' is Google's feature name."))
            if viewModel.uiState.itemScope != nil {
                StackNoteBox(text: String(localized: "Google Play alerts are set per account: they cover every app of the account below, this one included.",
                                          comment: "Push settings opened from a Google Play app or a project: the toggles below apply to the whole account, not only to this app."))
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .accessibilityIdentifier("pushSettings.googlePlay.perAccountNote")
            }
        }
    }

    /// Once the device is on the relay: whether notifications are allowed,
    /// then the owner's revenue switches (shared with the App Store).
    @ViewBuilder
    private func buildNotificationsSection() -> some View {
        if viewModel.uiState.showsNotifications {
            Section {
                if viewModel.uiState.areNotificationsDenied {
                    StackNotificationsDeniedNotice(buttonIdentifier: "pushSettings.googlePlay.openSystemSettings") {
                        coordinator.openSystemSettings()
                    }
                }
                if let message = viewModel.uiState.alertPreferencesError {
                    PushSettingsWarningLabel(message: message)
                }
                if viewModel.uiState.alertPreferences != nil {
                    ForEach(GooglePlayPushSettingsUiState.alertCategories) { category in
                        PushAlertCategoryToggle(category: category, isOn: viewModel.uiState.isAlertCategoryOn(category),
                                                isUpdating: viewModel.uiState.updatingAlertCategories.contains(category)) { isOn in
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
        if viewModel.uiState.hasLoaded && !viewModel.uiState.isLoading && !viewModel.uiState.hasAccounts {
            // One account's screen whose account is gone.
            Section {
                StackNoticeRow(text: Self.noAccountMessage)
            }
        }
        let receiving = viewModel.uiState.receivingAccounts
        // The accounts receiving revenue alerts first, each led by its name
        // (none on one account's screen: the title names it).
        if !receiving.isEmpty {
            StackReceivingAlertsSection {
                ForEach(receiving) { section in
                    if viewModel.uiState.accountScope == nil {
                        StackReceivingAlertsOwnerLabel(name: section.account.name)
                    }
                    buildAccountRows(section)
                }
            }
        }
        ForEach(viewModel.uiState.otherAccounts) { section in
            Section {
                buildAccountRows(section)
            } header: {
                // Scoped: the title already names the account.
                if viewModel.uiState.accountScope == nil {
                    Text(section.account.name)
                }
            }
        }
    }

    @ViewBuilder
    private func buildAccountRows(_ section: GooglePlayPushAccountSection) -> some View {
        GooglePlayReleaseAlertsRow(section: section) { isOn in
            Task { await viewModel.setReleaseAlerts(isOn, accountId: section.id) }
        }
        GooglePlayRevenueAccountRow(
            section: section,
            onToggle: { isOn in Task { await viewModel.setRevenueAlerts(isOn, accountId: section.id) } },
            onRetry: { Task { await viewModel.retry(accountId: section.id) } },
            onSetUp: { viewModel.showSetup(accountId: section.id) },
            onCategory: { category, isOn in Task { await viewModel.setCategory(category, isOn: isOn, accountId: section.id) } }
        )
    }
}

// MARK: - Release alerts row

/// "Release and rollout alerts": local notifications of the background
/// sync, so the caption says they can come late.
private struct GooglePlayReleaseAlertsRow: View {

    let section: GooglePlayPushAccountSection
    let onToggle: (Bool) -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { section.releaseAlertsOn }, set: { onToggle($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "Release and rollout alerts",
                            comment: "Settings › Push › Google Play: per-account toggle for notifications about new releases, review results and staged rollout changes."))
                Text(String(localized: "New releases, review results and staged rollout changes on this account's tracks. Checked in the background, so alerts can arrive late.",
                            comment: "Settings › Push › Google Play: caption of the per-account 'Release and rollout alerts' toggle. Google Play has no real-time notification for releases, so the app checks in the background."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(section.isUpdatingReleaseAlerts)
        .accessibilityIdentifier("pushSettings.play.releases.\(section.id)")

        if let message = section.releaseAlertsError {
            PushSettingsWarningLabel(message: message)
        }
    }
}

// MARK: - Account row

/// One account: "Revenue alerts" with its caption; once on, the Play
/// Console step's state and the categories; after a failure, the reason
/// with Retry.
private struct GooglePlayRevenueAccountRow: View {

    let section: GooglePlayPushAccountSection
    let onToggle: (Bool) -> Void
    let onRetry: () -> Void
    let onSetUp: () -> Void
    let onCategory: (GooglePlayRevenueCategory, Bool) -> Void

    var body: some View {
        if let reason = section.unavailableReason {
            StackNoteBox(text: reason)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        } else if section.apps.isEmpty && !section.isOn {
            StackNoticeRow(text: String(localized: "No apps yet. They show here after the next sync.",
                                        comment: "Settings › Push › App Store Connect: an account with no stored app."))
        }
        Toggle(isOn: Binding(get: { section.inFlight.map { $0 == .enable } ?? section.isOn }, set: { onToggle($0) })) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Revenue alerts", comment: "Settings › Push › App Store Connect: per-app toggle that sends the app's App Store Server Notifications (purchases, subscriptions, refunds) to StackConnect."))
                    Text(String(localized: "Sends the Real-time developer notifications of this account's apps to StackConnect through Pub/Sub.",
                                comment: "Settings › Push › Google Play: caption of the per-account 'Revenue alerts' toggle. 'Real-time developer notifications' and 'Pub/Sub' are Google's names."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if section.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        // An ineligible account can still be turned off.
        .disabled(section.isBusy || (!section.isOn && (!section.isEligible || section.apps.isEmpty)))
        .accessibilityIdentifier("pushSettings.play.revenue.\(section.id)")

        if let message = section.errorMessage {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                PushSettingsWarningLabel(message: message)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // A Google Cloud fix only an admin can make: "Ask an Admin".
                if let request = section.permissionRequest {
                    StackPermissionRequestShareLink(request: request, style: .icon)
                        .font(.footnote)
                }
                if section.failedAction != nil {
                    Button(String(localized: "Retry"), action: onRetry)
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
            }
        }

        if let entry = section.entry {
            buildSetupRow(entry)
            ForEach(GooglePlayRevenueCategory.allCases) { category in
                Toggle(category.title, isOn: Binding(get: { section.isCategoryOn(category) }, set: { onCategory(category, $0) }))
                    .disabled(section.updatingCategories.contains(category) || section.isBusy)
                    .accessibilityIdentifier("pushSettings.play.category.\(category.rawValue)")
            }
            if let message = section.categoryError {
                PushSettingsWarningLabel(message: message)
            }
        }
    }

    /// Whether Play Console's test notification arrived; opens the step.
    private func buildSetupRow(_ entry: GooglePlayRevenueHookEntry) -> some View {
        Button(action: onSetUp) {
            HStack(spacing: 8) {
                if entry.testReceived {
                    Label(String(localized: "Test notification received", comment: "Settings › Push › Google Play: Play Console's test notification reached StackConnect, so the setup works."),
                          systemImage: "checkmark.circle")
                        .foregroundStyle(.green)
                } else {
                    Label(String(localized: "Finish in Play Console", comment: "Settings › Push › Google Play: the setup still needs the topic pasted in Play Console and a test notification. Also the title of that step's sheet."),
                          systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .font(.subheadline)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pushSettings.play.setup.\(section.id)")
    }
}

// MARK: - Setup sheet

/// The Play Console step: the topic to copy, what to do with it, and
/// whether the test notification arrived (polled while visible).
private struct GooglePlayRevenueSetupSheet: View {

    let setup: GooglePlayRevenueSetup
    let onCopy: () -> Void
    let onWait: () async -> Void
    let onDone: () -> Void

    /// Bumped by Retry: restarts the wait.
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            List {
                Section {
                    StackNoticeRow(text: String(localized: "In Play Console, open Monetization setup, turn on Real-time developer notifications, paste this topic name and save. Turn on notifications for one-time products too. Then tap Send test notification.",
                                                comment: "Settings › Push › Google Play: what to do in Play Console. 'Monetization setup', 'Real-time developer notifications' and 'Send test notification' are Play Console's names."))
                    StackCopyableRow(label: String(localized: "Topic"), value: setup.topicName, isMonospaced: true, isStacked: true,
                                     onCopy: onCopy)
                    if setup.didCopy {
                        Label(String(localized: "Copied"), systemImage: "checkmark")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let url = URL(string: PermissionRequestMessage.playConsoleLink) {
                        Link(String(localized: "Open Play Console"), destination: url)
                            .accessibilityIdentifier("pushSettings.play.setup.openPlayConsole")
                    }
                    // Often done by someone else with Play Console access.
                    StackPermissionRequestShareLink(request: setup.shareRequest, style: .button)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                } header: {
                    Text(setup.accountName)
                }
                Section {
                    buildState()
                }
            }
            .navigationTitle(String(localized: "Finish in Play Console", comment: "Settings › Push › Google Play: the setup still needs the topic pasted in Play Console and a test notification. Also the title of that step's sheet."))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done"), action: onDone)
                }
            }
            .task(id: attempt) { await onWait() }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func buildState() -> some View {
        switch setup.state {
        case .waiting:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(String(localized: "Waiting for the test notification…", comment: "Settings › Push › Google Play: polling the push service until Play Console's test notification arrives (up to 3 minutes)."))
                    .foregroundStyle(.secondary)
            }
        case .received:
            Label(String(localized: "Test notification received", comment: "Settings › Push › Google Play: Play Console's test notification reached StackConnect, so the setup works."),
                  systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .timedOut:
            buildRetry(String(localized: "No test notification yet. Check the topic in Play Console, send the test again, then tap Retry.",
                              comment: "Settings › Push › Google Play: Play Console's test notification didn't arrive within 3 minutes."))
        case .failed(let message):
            buildRetry(message)
        }
    }

    private func buildRetry(_ message: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            PushSettingsWarningLabel(message: message)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "Retry")) { attempt += 1 }
                .font(.footnote)
                .buttonStyle(.borderless)
        }
    }
}

// MARK: - Category titles

extension GooglePlayRevenueCategory {
    var title: String {
        switch self {
        case .purchase:
            return String(localized: "Purchases")
        case .subscription:
            return String(localized: "New subscriptions", comment: "Settings › Push › Google Play: category toggle for alerts when a customer subscribes.")
        case .renewal:
            return String(localized: "Subscription renewals", comment: "Settings › Push › App Store Connect: toggle for pushes on every auto-renewable subscription renewal.")
        case .refund:
            return String(localized: "Refunds", comment: "Settings › Push › Google Play: category toggle for alerts when a purchase is refunded or voided.")
        case .cancellation:
            return String(localized: "Cancellations", comment: "Settings › Push › Google Play: category toggle for alerts when a customer cancels a subscription.")
        case .billingProblem:
            return String(localized: "Billing problems", comment: "Settings › Push › Google Play: category toggle for alerts when a subscription enters its grace period or goes on hold.")
        }
    }
}
