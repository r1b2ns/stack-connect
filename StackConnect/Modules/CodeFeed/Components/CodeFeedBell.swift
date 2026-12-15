import Combine
import SwiftUI

// MARK: - View model

/// The unread count on the repository list's bell (plan
/// `code-repositories-and-feed.md`, phase 6): unread notifications (GitHub),
/// pending To-Dos (GitLab), every pending item (Azure DevOps). Read in the
/// foreground only: when the list appears (at most every
/// `minimumInterval`), and from the Feed as it changes
/// (`codeInboxDidChange`). A fine-grained GitHub token shows no count.
@MainActor
final class CodeFeedBellViewModel: ObservableObject {

    static let defaultMinimumInterval: TimeInterval = 30

    /// `nil` while unknown or unavailable: no badge.
    @Published private(set) var unreadCount: Int?

    let account: AccountModel

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let providers: any CodeHostProviderMaking
    private let minimumInterval: TimeInterval
    private let now: () -> Date
    private var lastRefresh: Date?
    private var isRefreshing = false
    private var cancellable: AnyCancellable?

    init(
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        providers: (any CodeHostProviderMaking)? = nil,
        notificationCenter: NotificationCenter = .default,
        minimumInterval: TimeInterval = CodeFeedBellViewModel.defaultMinimumInterval,
        now: @escaping () -> Date = Date.init
    ) {
        self.account = account
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.providers = providers ?? BackendEnvironment.codeHostProviders
        self.minimumInterval = minimumInterval
        self.now = now
        let accountId = account.id
        cancellable = notificationCenter.publisher(for: .codeInboxDidChange)
            .filter { ($0.object as? String) == accountId }
            .compactMap { $0.userInfo?["unread"] as? Int }
            .receive(on: RunLoop.main)
            .sink { [weak self] count in
                MainActor.assumeIsolated {
                    self?.unreadCount = count
                    self?.lastRefresh = self?.now()
                }
            }
    }

    /// Reads the count again unless it was read less than
    /// `minimumInterval` ago.
    func refresh() async {
        if let lastRefresh, now().timeIntervalSince(lastRefresh) < minimumInterval { return }
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        guard let credentials = CodeHostCredentials.load(accountId: account.id, keychain: keychain) else { return }
        if credentials.isGitHubFineGrainedToken {
            unreadCount = nil
            lastRefresh = now()
            return
        }
        guard let reader = providers.makeCapability((any CodeInboxReading).self, credentials: credentials) else { return }
        let host = credentials.host
        var repositories: [CodeRepository] = []
        var viewer: CodeHostUser?
        if host == .azureDevOps {
            // Pending reads the projects of the account's repositories.
            repositories = await CodeRepositoryListCache.stored(accountId: account.id, storage: storage)?.repositories ?? []
            viewer = await CodeHostTokenUser.load(account: account, storage: storage, keychain: keychain, providers: providers)
        }
        do {
            let items = try await reader.inbox(filter: host.inboxHasReadState ? .unread : .all, viewer: viewer, repositories: repositories)
            unreadCount = host.inboxHasReadState ? items.filter(\.isUnread).count : items.count
            lastRefresh = now()
        } catch {
            Log.print.notice("[CodeFeed] Bell count failed: \(CodeHostError.from(error).category, privacy: .public)")
            unreadCount = nil
        }
    }
}

// MARK: - Views

/// The bell of the account repository list's toolbar (Repositories board),
/// only while `codeFeed` is ON (read live).
struct CodeFeedToolbarBell: View {

    let account: AccountModel
    var featureFlags: FeatureFlags = .shared

    /// Redraws when a flag changes.
    @ObservedObject private var featureFlagsStore = FeatureFlagsStore.shared

    var body: some View {
        if featureFlags.allowsCodeFeed, account.providerType.codeHost?.supports(.inbox) == true {
            CodeFeedBellButton(account: account)
        }
    }
}

/// The bell with its unread badge: opens the Feed.
private struct CodeFeedBellButton: View {

    @StateObject private var viewModel: CodeFeedBellViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    init(account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeFeedBellViewModel(account: account))
    }

    var body: some View {
        StackTrackedButton(.codeFeedBell, on: .codeRepositoryList) {
            coordinator.push(.codeFeed(viewModel.account))
        } label: {
            Image(systemName: "bell")
                .overlay(alignment: .topTrailing) {
                    if let count = viewModel.unreadCount, count > 0 {
                        Text(verbatim: CodeFeedCopy.badge(count))
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(.red))
                            .offset(x: 9, y: -8)
                            .accessibilityIdentifier("codeRepositoryList.feedBadge")
                    }
                }
        }
        .accessibilityLabel(CodeFeedCopy.bellLabel)
        .accessibilityValue(viewModel.unreadCount.map { $0 > 0 ? CodeFeedCopy.bellValue(unread: $0) : "" } ?? "")
        .accessibilityIdentifier("codeRepositoryList.feedBell")
        .onAppear {
            Task { await viewModel.refresh() }
        }
    }
}
