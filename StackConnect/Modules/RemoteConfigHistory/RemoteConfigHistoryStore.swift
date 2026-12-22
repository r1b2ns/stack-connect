import Combine
import Foundation
import StackProtocols

/// The version list and the versions read, shared by every screen of one
/// history (list, detail, comparison, contents): opening a version or going
/// to the one before never reads the list again.
@MainActor
final class RemoteConfigHistoryStore: ObservableObject {

    let project: FirebaseProjectModel
    let account: AccountModel

    /// Newest first: the first one is the active template.
    @Published private(set) var versions: [RemoteConfigVersionInfo] = []
    /// There are older versions to read.
    @Published private(set) var hasMore = false

    private let service: (any RemoteConfigHistoryFetching)?
    private let keychain: KeyStorable
    private let googleAuth: any GoogleAuthServicing
    private let googleAccess: GoogleAccessRecovery
    private var nextPageToken: String? {
        didSet { hasMore = nextPageToken != nil }
    }
    /// The page being read: a second request for it waits for the same one.
    private var pageTask: Task<Void, Error>?
    /// Changes with each reload, so a page of the previous list is dropped.
    private var generation = 0

    init(
        project: FirebaseProjectModel,
        account: AccountModel,
        service: (any RemoteConfigHistoryFetching)? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        self.project = project
        self.account = account
        self.keychain = keychain
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        self.googleAuth = googleAuth
        googleAccess = GoogleAccessRecovery(account: account, keychain: keychain, auth: googleAuth,
                                            sensitiveScopes: GoogleSensitiveScopePolicy(featureFlags: featureFlags),
                                            analytics: analytics, screen: .remoteConfigVersions)
        self.service = service ?? Self.makeService(project: project, account: account, keychain: keychain, googleAuth: googleAuth)
    }

    private static func makeService(project: FirebaseProjectModel, account: AccountModel, keychain: KeyStorable,
                                    googleAuth: any GoogleAuthServicing) -> (any RemoteConfigHistoryFetching)? {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)"),
              let provider = BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth) else { return nil }
        return RemoteConfigHistoryService(provider: provider, projectId: project.projectId)
    }

    // MARK: - List

    var current: RemoteConfigVersionInfo? { versions.first }

    func isCurrent(_ version: RemoteConfigVersionInfo) -> Bool { version.number == current?.number }

    /// The first page, replacing what was read.
    func reload() async throws {
        let service = try requireService()
        let page = try await service.versions(pageToken: nil)
        generation += 1
        pageTask = nil
        versions = page.versions
        nextPageToken = page.nextPageToken
        Log.print.info("[RemoteConfigHistory] Loaded \(page.versions.count) versions, more: \(self.hasMore)")
    }

    /// The next page, if there is one.
    func loadMore() async throws {
        if let pageTask { return try await pageTask.value }
        guard let token = nextPageToken else { return }
        let service = try requireService()
        let generation = generation
        let task = Task {
            let page = try await service.versions(pageToken: token)
            guard generation == self.generation else { return }
            // A version published meanwhile shifts the pages: no repeats.
            let known = Set(versions.map(\.number))
            versions += page.versions.filter { !known.contains($0.number) }
            nextPageToken = page.nextPageToken == token ? nil : page.nextPageToken
        }
        pageTask = task
        defer { if generation == self.generation { pageTask = nil } }
        try await task.value
    }

    // MARK: - Versions

    /// The version published right before `version`: the next one of the list,
    /// not `N − 1` (numbers can have gaps). Reads the next page when
    /// `version` is the last one read; `nil` when none is kept.
    func previous(of version: RemoteConfigVersionInfo) async throws -> RemoteConfigVersionInfo? {
        while true {
            if let previous = versions.first(where: { $0.isOlder(than: version) }) { return previous }
            guard hasMore else { return nil }
            try await loadMore()
        }
    }

    /// The version published right after `version`.
    func next(of version: RemoteConfigVersionInfo) -> RemoteConfigVersionInfo? {
        versions.last { version.isOlder(than: $0) }
    }

    func version(number: String) -> RemoteConfigVersionInfo? {
        versions.first { $0.number == number }
    }

    /// A version Firebase no longer keeps leaves the list.
    func snapshot(of version: RemoteConfigVersionInfo) async throws -> RemoteConfigSnapshot {
        do {
            return try await requireService().snapshot(of: version)
        } catch RemoteConfigHistoryError.versionExpired(let number) {
            versions.removeAll { $0.number == number }
            Log.print.notice("[RemoteConfigHistory] A version is no longer kept by Firebase")
            throw RemoteConfigHistoryError.versionExpired(number)
        }
    }

    private func requireService() throws -> any RemoteConfigHistoryFetching {
        guard let service else { throw RemoteConfigHistoryError.noCredentials }
        return service
    }

    // MARK: - Problems

    /// A problem to show instead of the content.
    enum Problem {
        /// The Google login needs something first.
        case access(GoogleAccessPrompt)
        case failure(RemoteConfigLoadFailure)
    }

    /// Google sign-in without Remote Config's scope: ask first, never call
    /// the API for a certain 403.
    func promptBeforeLoading() -> GoogleAccessPrompt? {
        googleAccess.promptBeforeLoading(.remoteConfig)
    }

    func problem(for error: Error) -> Problem {
        if let prompt = googleAccess.prompt(for: error, feature: .remoteConfig) { return .access(prompt) }
        let failure = RemoteConfigLoadFailure.make(error, projectId: project.projectId, account: account, keychain: keychain,
                                                   googleAuth: googleAuth, googleAccess: googleAccess)
        // The category only: an error's text can hold the template.
        Log.print.error("[RemoteConfigHistory] Load failed: \(failure.category?.rawValue ?? "expired", privacy: .public) \(failure.details.first ?? "", privacy: .public)")
        return .failure(failure)
    }

    /// The prompt's primary action. `true` once resolved: load again.
    func resolve(_ prompt: GoogleAccessPrompt, update: (GoogleAccessPrompt) -> Void) async -> Bool {
        guard !prompt.isWorking else { return false }
        return await googleAccess.resolve(prompt, update: update)
    }

    // MARK: - Links

    /// The project's Remote Config in the Firebase console.
    var consoleURL: URL? {
        project.projectId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            .flatMap { URL(string: "https://console.firebase.google.com/project/\($0)/config") }
    }
}
