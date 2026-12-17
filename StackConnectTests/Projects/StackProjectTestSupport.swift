import Foundation
import XCTest
import StackCore
@testable import StackConnect

/// Accounts, cached items and stand-ins shared by the Projects tests.
enum StackProjectFixtures {

    static let appStore = AccountModel(id: "asc", name: "Contoso Apple", providerType: .apple)
    static let googlePlay = AccountModel(id: "play", name: "Contoso Play", providerType: .googlePlay)
    static let firebase = AccountModel(id: "fb", name: "Contoso Firebase", providerType: .firebase)
    static let github = AccountModel(id: "gh", name: "Octo", providerType: .github, authMethod: .accessToken)
    static let azure = AccountModel(id: "az", name: "Contoso Azure", providerType: .azureDevOps, authMethod: .accessToken)

    static let iosApp = AppModel(id: "1001", name: "Contoso", bundleId: "com.contoso.app", accountId: "asc",
                                 iconUrl: "https://example.com/icon.png")
    static let hiddenIosApp = AppModel(id: "1002", name: "Old Contoso", bundleId: "com.contoso.old", accountId: "asc", isArchived: true)
    static let androidApp = GooglePlayAppItem(id: "com.contoso.android", packageName: "com.contoso.android", title: "Contoso Android",
                                              isManuallyAdded: false)
    static let azureRepository = CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "contoso/Mobile/contoso-ios",
                                                name: "contoso-ios", defaultBranch: "main", webURL: nil, visibility: .private,
                                                lastActivityAt: nil, summary: nil)
    static let githubRepository = CodeRepository(host: .github, externalId: "42", fullPath: "octo/backend", name: "backend",
                                                 defaultBranch: "main", webURL: nil, visibility: .private,
                                                 lastActivityAt: nil, summary: nil)
    static let firebaseProject = FirebaseProjectModel(id: "contoso-prod", displayName: "Contoso Prod", projectId: "contoso-prod")

    static let iosItem = StackProjectItem.appStoreApp(accountId: "asc", appId: "1001")
    static let androidItem = StackProjectItem.googlePlayApp(accountId: "play", packageName: "com.contoso.android")
    static let firebaseItem = StackProjectItem.firebaseProject(accountId: "fb", projectId: "contoso-prod")
    static let azureItem = StackProjectItem.repository(accountId: "az", host: .azureDevOps, path: "contoso/Mobile/contoso-ios")
    static let githubItem = StackProjectItem.repository(accountId: "gh", host: .github, path: "octo/backend")

    /// Every account with one cached item each.
    static func inventory() -> StackProjectInventory {
        var inventory = StackProjectInventory()
        inventory.accounts = [appStore, googlePlay, firebase, github, azure]
        inventory.hasReadAccounts = true
        inventory.appStoreApps = ["asc": [iosApp, hiddenIosApp]]
        inventory.googlePlayApps = ["play": [androidApp]]
        inventory.setFirebaseProjects([firebaseProject], accountId: "fb")
        inventory.repositories = ["az": [azureRepository], "gh": [githubRepository]]
        return inventory
    }

    /// Writes the accounts and their caches as the account screens do.
    static func seed(_ storage: MockPersistentStorable, accounts: [AccountModel] = [appStore, googlePlay, firebase, github, azure]) async throws {
        for account in accounts {
            try await storage.save(account, id: account.id)
        }
        try await storage.save(iosApp, id: "asc.\(iosApp.id)")
        try await storage.save(hiddenIosApp, id: "asc.\(hiddenIosApp.id)")
        try await storage.save([androidApp], id: GooglePlayAppItem.cacheKey(accountId: "play"))
        try await storage.save(CodeRepositoryListCache(accountId: "az", repositories: [azureRepository], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: "az"))
        try await storage.save(CodeRepositoryListCache(accountId: "gh", repositories: [githubRepository], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: "gh"))
    }

    /// The Firebase projects recorded by the Firebase project list.
    static let recordedFirebase = [
        FirebaseAnalyticsWidgetProject(accountId: "fb", projectId: "contoso-prod", displayName: "Contoso Prod")
    ]
}

/// A fixed inventory.
@MainActor
final class StubStackProjectInventoryLoader: StackProjectInventoryLoading {
    var inventory: StackProjectInventory
    private(set) var loadCount = 0

    init(_ inventory: StackProjectInventory = StackProjectFixtures.inventory()) {
        self.inventory = inventory
    }

    func load() async -> StackProjectInventory {
        loadCount += 1
        return inventory
    }
}

/// Records the syncs asked for new accounts; `onSync` plays the sync
/// (e.g. fills the inventory's caches).
@MainActor
final class StubStackProjectAccountSync: StackProjectAccountSyncing {
    private(set) var syncCount = 0
    var onSync: () -> Void = {}

    func syncNewAccounts() async {
        syncCount += 1
        onSync()
    }
}

/// Scripted live Firebase loads.
@MainActor
final class StubStackProjectFirebaseLoader: StackProjectFirebaseLoading {
    var results: [String: Result<[FirebaseProjectModel], Error>] = [:]
    private(set) var requestedAccountIds: [String] = []

    func projects(of account: AccountModel) async throws -> [FirebaseProjectModel] {
        requestedAccountIds.append(account.id)
        return try (results[account.id] ?? .success([])).get()
    }
}

/// `PersistentStorable` that yields around every read and write, so
/// operations that aren't serialized interleave.
actor YieldingStackProjectStorage: PersistentStorable {

    private let base = MockPersistentStorable()

    private func pause() async {
        for _ in 0..<3 { await Task.yield() }
    }

    func save<T: Codable>(_ item: T, id: String) async throws {
        await pause()
        try await base.save(item, id: id)
    }

    func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T? {
        let value = try await base.fetch(type, id: id)
        await pause()
        return value
    }

    func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T] {
        let values = try await base.fetchAll(type)
        await pause()
        return values
    }

    func delete<T: Codable>(_ type: T.Type, id: String) async throws {
        await pause()
        try await base.delete(type, id: id)
    }

    func deleteAll<T: Codable>(_ type: T.Type) async throws {
        try await base.deleteAll(type)
    }

    func saveRecords(_ records: [PersistedRecord], typeName: String) async throws {
        try await base.saveRecords(records, typeName: typeName)
    }

    func fetchRecords(typeName: String, accountId: String) async throws -> [PersistedRecord] {
        try await base.fetchRecords(typeName: typeName, accountId: accountId)
    }

    func fetchRecord(typeName: String, id: String) async throws -> PersistedRecord? {
        try await base.fetchRecord(typeName: typeName, id: id)
    }

    func deleteRecords(typeName: String, accountId: String, exceptIds: Set<String>) async throws {
        try await base.deleteRecords(typeName: typeName, accountId: accountId, exceptIds: exceptIds)
    }

    func deleteRecords(typeName: String, ids: Set<String>) async throws {
        try await base.deleteRecords(typeName: typeName, ids: ids)
    }

    func deleteAllRecords(accountId: String) async throws {
        try await base.deleteAllRecords(accountId: accountId)
    }
}

// MARK: - Waiting

/// Polls `condition` on the main actor until it holds or `timeout` passes,
/// then records a failure. Used instead of expectations fulfilled from a
/// `$uiState` sink: a view model republishes its state several times per
/// reload, so a sink would fulfill the same expectation more than once and
/// crash the test host.
@MainActor
func projectsEventually(
    timeout: Duration = .seconds(2),
    _ message: @autoclosure () -> String = "condition not met in time",
    file: StaticString = #filePath,
    line: UInt = #line,
    _ condition: () -> Bool
) async {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            XCTFail(message(), file: file, line: line)
            return
        }
        try? await Task.sleep(for: .milliseconds(10))
    }
}

/// Counts `.stackProjectsDidChange` posts on one center for as long as it is
/// alive; the observer is removed on `invalidate()` or deinit.
@MainActor
final class ProjectsChangeCounter {

    private(set) var count = 0
    private let center: NotificationCenter
    private var token: NSObjectProtocol?

    init(center: NotificationCenter) {
        self.center = center
        token = center.addObserver(forName: .stackProjectsDidChange, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.count += 1 }
        }
    }

    func invalidate() {
        if let token { center.removeObserver(token) }
        token = nil
    }

    deinit {
        if let token { center.removeObserver(token) }
    }
}
