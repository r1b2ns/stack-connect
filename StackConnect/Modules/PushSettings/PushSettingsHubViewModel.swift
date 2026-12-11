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

struct PushSettingsHubUiState: Equatable {
    var gitHub: PushSettingsGitHubSummary = .loading
    /// The code hosts not supported yet, in `CodeHostKind` order ("Coming
    /// soon"), shown whether or not the user has an account on them.
    var comingSoonHosts: [CodeHostKind] = CodeHostKind.allCases.filter { $0 != .github }
}

// MARK: - Implementation

/// Settings › Push: one row per code host. Only GitHub opens its settings
/// (`HomeRoute.pushSettingsGitHub`); the others are coming soon.
@MainActor
final class PushSettingsHubViewModel: PushSettingsHubViewModelProtocol {

    @Published var uiState = PushSettingsHubUiState()

    private let storage: PersistentStorable
    private let service: CIPushSubscriptionManaging

    init(storage: PersistentStorable? = nil, service: CIPushSubscriptionManaging? = nil) {
        self.storage = storage ?? SwiftDataStorable.shared
        self.service = service ?? CIPushSubscriptionService.shared
    }

    func load() async {
        let accounts: [AccountModel]
        do {
            accounts = try await storage.fetchAll(AccountModel.self)
        } catch {
            Log.print.error("[PushSettings] Accounts not read: \(error.localizedDescription, privacy: .public)")
            uiState.gitHub = .noAccount
            return
        }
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
}
