import Combine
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
    @StateObject private var viewModel = PushSettingsHubViewModelFactory.make(screen: .pushSettings)

    var body: some View {
        PushSettingsView(viewModel: viewModel)
    }
}

/// Builds Settings › Push's view model for `screen` (Settings › Push, or the
/// subscription flow's "Choose what sends alerts"): the app's notification
/// prompt and StoreKit, or the fake data mode's scripted answers (no system
/// prompt, `-StackFakePushPermission`; an active Yearly free trial in the
/// "Subscription" section).
@MainActor
enum PushSettingsHubViewModelFactory {
    static func make(screen: AnalyticsScreen) -> PushSettingsHubViewModel {
        #if DEBUG
        if let scenario = FakePushOnboardingScenario.current {
            return PushSettingsHubViewModel(permission: FakePushNotificationPermission(allows: scenario.allowsNotifications),
                                            subscriptionStatus: scenario.settingsSubscriptionStatusReader(),
                                            purchaseRestorer: scenario.settingsRestorer(),
                                            analyticsScreen: screen)
        }
        #endif
        return PushSettingsHubViewModel(analyticsScreen: screen)
    }
}

// MARK: - View

/// Settings › Push: App Store Connect (Settings ›
/// Push › App Store Connect, `HomeRoute.pushSettingsAppStoreConnect`), then
/// one shortcut per code host to its push settings: Settings › Push ›
/// GitHub / GitLab / Azure DevOps (`HomeRoute.pushSettingsGitHub` /
/// `.pushSettingsGitLab` / `.pushSettingsAzureDevOps`, through
/// `HomeCoordinator`). Every code host row shows, with or without an
/// account ("Not connected": its screen offers to connect one). Pushed on
/// the Settings stack (`HomeRoute.pushSettings`). Its content
/// (`PushSettingsHubList`) is also the subscription flow's "Choose what
/// sends alerts", which leaves out the "Subscription" section
/// (`showsSubscription`): the user just subscribed there.
struct PushSettingsView<ViewModel: PushSettingsHubViewModelProtocol>: View {

    /// Settings › Push shows the plan, its renewal and Manage Subscription.
    static var showsSubscription: Bool { true }

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    /// The billing push's manage subscriptions sheet waits here
    /// (`DeepLink.pushSubscriptionManage`).
    var manageRouter: PushSubscriptionManageRouter = .shared
    /// Only the screen on display presents the billing push's sheet (a
    /// copy left in a tab that isn't selected never does).
    @State private var isOnScreen = false

    var body: some View {
        PushSettingsHubList(viewModel: viewModel, navigator: homeCoordinator, showsSubscription: Self.showsSubscription)
            .navigationTitle(String(localized: "Push", comment: "Settings: row that opens Settings › Push (live CI runs on the Lock Screen), and that screen's title."))
            .navigationBarTitleDisplayMode(.inline)
            // After a lapse (opened past the gate with no subscription): the
            // provider screens' one-time prompt and webhook removal screen.
            .pushSettingsLapsePrompt(viewModel.uiState.lapsePrompt) { removeWebhooks in
                Task { await viewModel.answerLapsePrompt(removeWebhooks: removeWebhooks) }
            }
            .pushWebhookRemovalCover(viewModel.uiState.webhookRemoval) {
                Task { await viewModel.webhookRemovalClosed() }
            }
            // The "renewal failed" billing push: Apple's sheet once on
            // screen (opened by the link), or right away when already here.
            .onAppear {
                isOnScreen = true
                presentManageSubscriptionIfRequested()
            }
            .onDisappear { isOnScreen = false }
            .onReceive(manageRouter.$isPending.filter { $0 }) { _ in
                presentManageSubscriptionIfRequested()
            }
            .trackScreen(.pushSettings)
    }
}

private extension PushSettingsView {
    func presentManageSubscriptionIfRequested() {
        guard isOnScreen, manageRouter.consume() else { return }
        viewModel.presentManageSubscriptionFromLink()
    }
}

// MARK: - Scoped destination view

/// The screen of a `ScopedPushSettingsDestination`: the provider's push
/// settings limited to the destination's items, on the grouped gray in
/// every state (like the hub's destinations). Shared by the Home stack
/// (`HomeRoute.scopedPushSettings`) and the project editor's own stack.
struct ScopedPushSettingsView: View {

    let destination: ScopedPushSettingsDestination

    var body: some View {
        buildScreen()
            .stackGroupedBackground()
    }

    @ViewBuilder
    private func buildScreen() -> some View {
        switch destination.provider {
        case .codeHost(let host):
            GitHubPushSettingsViewFactory.build(host: host, itemScope: destination.scope)
        case .appStoreConnect:
            AppStorePushSettingsViewFactory.build(itemScope: destination.scope)
        case .googlePlay:
            GooglePlayPushSettingsViewFactory.build(itemScope: destination.scope)
        }
    }
}

// MARK: - Navigation

extension HomeCoordinator: ScopedPushSettingsNavigating {
    /// A project's push settings row, or an item's "Push": through the push
    /// settings gate, on the Home stack.
    @MainActor
    @discardableResult
    func openScopedPushSettings(_ destination: ScopedPushSettingsDestination) -> Task<Void, Never>? {
        navigateToScopedPushSettings(destination)
    }
}

extension HomeCoordinator: PushSettingsHubNavigating {
    /// Settings › Push's rows: through the push settings gate, on the Home
    /// stack.
    @MainActor
    @discardableResult
    func openPushSettingsDestination(_ destination: PushSettingsHubDestination) -> Task<Void, Never>? {
        openPushDestination(destination.homeRoute)
    }
}
