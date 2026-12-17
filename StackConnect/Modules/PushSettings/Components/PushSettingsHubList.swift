import SwiftUI

// MARK: - Destination

/// Where a Settings › Push row leads: App Store Connect, Google Play or a
/// code host's push settings.
enum PushSettingsHubDestination: Hashable {
    case appStoreConnect
    case googlePlay
    case codeHost(CodeHostKind)

    /// The Home stack's route of the destination (Settings › Push).
    var homeRoute: HomeRoute {
        switch self {
        case .appStoreConnect:        return .pushSettingsAppStoreConnect
        case .googlePlay:             return .pushSettingsGooglePlay
        case .codeHost(.github):      return .pushSettingsGitHub
        case .codeHost(.gitlab):      return .pushSettingsGitLab
        case .codeHost(.azureDevOps): return .pushSettingsAzureDevOps
        }
    }
}

// MARK: - Navigation

/// Opens what Settings › Push's rows lead to. `HomeCoordinator` conforms for
/// Settings › Push (through the push settings gate, on the Home stack);
/// `PushOnboardingConfigureCoordinator` for "Choose what sends alerts" in the
/// subscription flow (its own stack inside the cover, no gate: the user is
/// subscribed there).
@MainActor
protocol PushSettingsHubNavigating: SystemSettingsOpening {
    /// Opens `destination`. Returns the push settings gate's check when
    /// there is one (awaited by the unit tests); `nil` when it opened at once.
    @discardableResult
    func openPushSettingsDestination(_ destination: PushSettingsHubDestination) -> Task<Void, Never>?
}

// MARK: - List

/// Settings › Push's content: the notifications-off notice, what push does,
/// App Store Connect and Google Play, one row per code host and "Background
/// checks". Shared by Settings › Push (`PushSettingsView`) and the
/// subscription flow's "Choose what sends alerts" step
/// (`PushOnboardingConfigureView`), so both show the same rows and open the
/// same screens. Taps are reported on the view model's `analyticsScreen`.
/// Settings › Push alone adds the "Subscription" section on top
/// (`showsSubscription`): the flow's step comes right after subscribing.
struct PushSettingsHubList<ViewModel: PushSettingsHubViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let navigator: any PushSettingsHubNavigating
    /// The plan, its renewal status and Manage Subscription, read from
    /// StoreKit. Settings › Push only.
    var showsSubscription = false
    @Environment(\.scenePhase) private var scenePhase

    private var screen: AnalyticsScreen { viewModel.analyticsScreen }

    var body: some View {
        List {
            if showsSubscription {
                PushSettingsSubscriptionSection(
                    summary: viewModel.uiState.subscription,
                    message: viewModel.uiState.subscriptionMessage,
                    isRestoring: viewModel.uiState.isRestoringPurchases,
                    onManage: { viewModel.manageSubscription() },
                    onRestore: { Task { await viewModel.restorePurchases() } })
            }
            buildHeaderSection()
            buildStoresSection()
            buildHostsSection()
            buildBackgroundSyncSection()
        }
        // Runs again when back from a row's screen: the counts follow.
        .task { await viewModel.load() }
        // Each appearance (only reachable subscribed: the push settings
        // gate, `HomeCoordinator.openPushDestination`, or past the flow's
        // paywall): the notification prompt when never answered, else
        // whether notifications are off.
        .task { await viewModel.checkNotificationPermission() }
        .task {
            guard showsSubscription else { return }
            await viewModel.loadSubscription()
        }
        // Back from iOS Settings: notifications may be allowed now (and the
        // subscription changed in the App Store).
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await viewModel.refreshNotificationAuthorization() }
            guard showsSubscription else { return }
            Task { await viewModel.loadSubscription() }
        }
        // Only "Manage Subscription" raises the flag (never in the flow).
        .manageSubscriptionsSheet(isPresented: $viewModel.uiState.isManageSubscriptionPresented)
        .onChange(of: viewModel.uiState.isManageSubscriptionPresented) { wasPresented, isPresented in
            guard wasPresented, !isPresented else { return }
            Task { await viewModel.manageSubscriptionDismissed() }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func buildHeaderSection() -> some View {
        if viewModel.uiState.areNotificationsDenied {
            Section {
                StackNotificationsDeniedNotice(noteIdentifier: "pushSettings.notificationsDenied",
                                               buttonIdentifier: "pushSettings.openNotificationSettings") {
                    viewModel.openNotificationSettings(via: navigator)
                }
            }
        }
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

    /// App Store Connect, then Google Play (its revenue alerts) only while
    /// `uiState.showsGooglePlay` (flag ON or a Google Play account stored).
    private func buildStoresSection() -> some View {
        Section {
            buildStoreRow(.pushSettingsAppStoreConnect, title: String(localized: "App Store Connect"), icon: "app.badge.fill", color: .blue,
                          summary: viewModel.uiState.appStoreConnect, identifier: "pushSettings.appStoreConnect") {
                navigator.openPushSettingsDestination(.appStoreConnect)
            }
            if viewModel.uiState.showsGooglePlay {
                buildStoreRow(.pushSettingsGooglePlay, title: String(localized: "Google Play"), icon: "play.fill", color: .green,
                              summary: viewModel.uiState.googlePlay, identifier: "pushSettings.googlePlay") {
                    navigator.openPushSettingsDestination(.googlePlay)
                }
            }
        }
    }

    private func buildStoreRow(_ button: AnalyticsButton, title: String, icon: String, color: Color,
                               summary: PushSettingsAppStoreSummary, identifier: String,
                               action: @escaping () -> Void) -> some View {
        StackTrackedButton(button, on: screen, action: action) {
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
            ForEach(viewModel.uiState.hostRows, id: \.self) { host in
                buildHostRow(host)
            }
            ForEach(viewModel.uiState.comingSoonHosts, id: \.self) { host in
                buildComingSoonRow(host)
            }
        }
    }

    /// GitHub, GitLab or Azure DevOps: opens the host's push settings.
    private func buildHostRow(_ host: CodeHostKind) -> some View {
        StackTrackedButton(host.pushSettingsButton, on: screen) {
            navigator.openPushSettingsDestination(.codeHost(host))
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
                Text(String(localized: "Wakes StackConnect now and then to check for new reviews of your mobile apps and for changes in sources without real-time alerts, like Firebase. iOS decides when each check runs.",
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

// MARK: - Destination view

/// The screen of a `PushSettingsHubDestination`: the same factories as the
/// Home stack's routes (`HomeRouteView`), for stacks that push the hub's
/// destinations themselves. Every state of every destination (content,
/// loading, error, the no-account empty state over an empty list) sits on
/// the grouped gray, in Settings and in the subscription flow alike.
struct PushSettingsHubDestinationView: View {

    let destination: PushSettingsHubDestination

    var body: some View {
        buildScreen()
            .stackGroupedBackground()
    }

    @ViewBuilder
    private func buildScreen() -> some View {
        switch destination {
        case .appStoreConnect:
            AppStorePushSettingsViewFactory.build()
        case .googlePlay:
            GooglePlayPushSettingsViewFactory.build()
        case .codeHost(let host):
            GitHubPushSettingsViewFactory.build(host: host)
        }
    }
}
