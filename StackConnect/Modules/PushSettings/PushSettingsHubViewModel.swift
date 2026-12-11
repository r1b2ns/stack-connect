import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol PushSettingsHubViewModelProtocol: ObservableObject {
    var uiState: PushSettingsHubUiState { get set }
    /// The GitHub row's summary, from the device only (stored accounts and
    /// turned-on repositories): no network.
    func load() async
}

// MARK: - UiState

/// The GitHub row's secondary text.
enum PushSettingsGitHubSummary: Equatable {
    case loading
    /// No GitHub account connected (the GitHub screen says how to add one).
    case noAccount
    /// How many repositories of the GitHub accounts are turned on (0: off).
    case repositoriesOn(Int)
}

/// The App Store Connect row's secondary text.
enum PushSettingsAppStoreSummary: Equatable {
    case loading
    /// No App Store Connect account connected.
    case noAccount
    /// How many apps of the connected App Store Connect accounts are on
    /// (0: off).
    case appsOn(Int)
}

struct PushSettingsHubUiState: Equatable {
    var gitHub: PushSettingsGitHubSummary = .loading
    var appStoreConnect: PushSettingsAppStoreSummary = .loading
    /// The code hosts not supported yet, in `CodeHostKind` order ("Coming
    /// soon"), shown whether or not the user has an account on them.
    /// The build has a push relay (`PushRelayConfiguration`); without one
    /// the screen says push isn't configured.
    var isRelayConfigured = true
    var comingSoonHosts: [CodeHostKind] = CodeHostKind.allCases.filter { $0 != .github }
}

// MARK: - Implementation

/// Settings › Push: App Store Connect (`HomeRoute.pushSettingsAppStoreConnect`),
/// then one row per code host. Only GitHub opens its settings
/// (`HomeRoute.pushSettingsGitHub`); the others are coming soon.
@MainActor
final class PushSettingsHubViewModel: PushSettingsHubViewModelProtocol {

    @Published var uiState = PushSettingsHubUiState()

    private let storage: PersistentStorable
    private let service: CIPushSubscriptionManaging
    private let appStorePush: AppStorePushManaging

    private let relay: any PushRelayClienting

    init(storage: PersistentStorable? = nil, service: CIPushSubscriptionManaging? = nil, appStorePush: AppStorePushManaging? = nil,
         relay: (any PushRelayClienting)? = nil) {
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.storage = storage ?? SwiftDataStorable.shared
        self.service = service ?? CIPushSubscriptionService.shared
        self.appStorePush = appStorePush ?? AppStorePushService.shared
    }

    func load() async {
        uiState.isRelayConfigured = relay.isConfigured
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
        } catch {
            Log.print.error("[PushSettings] Accounts not read: \(error.localizedDescription, privacy: .public)")
            uiState.gitHub = .noAccount
            uiState.appStoreConnect = .noAccount
            return
        }
        await loadAppStoreConnect(accounts)
        let gitHubIds = Set(accounts.filter { $0.providerType.codeHost == .github }.map(\.id))
        guard !gitHubIds.isEmpty else {
            uiState.gitHub = .noAccount
            return
        }
        // Only the accounts still connected count (a deleted account's
        // repositories are turned off with it).
        let count = await service.subscriptions()
            .filter { $0.host == .github && gitHubIds.contains($0.accountId) }
            .count
        uiState.gitHub = .repositoriesOn(count)
    }

    /// Apps on of the App Store Connect accounts still connected.
    private func loadAppStoreConnect(_ accounts: [AccountModel]) async {
        let appleIds = Set(accounts.filter { $0.providerType == .apple }.map(\.id))
        guard !appleIds.isEmpty else {
            uiState.appStoreConnect = .noAccount
            return
        }
        let count = await appStorePush.entries().filter { appleIds.contains($0.accountId) }.count
        uiState.appStoreConnect = .appsOn(count)
    }
}
