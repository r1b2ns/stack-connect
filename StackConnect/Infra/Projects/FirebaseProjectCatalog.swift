import Foundation
import APIProviderFirebase
import StackProtocols

/// A Firebase project as the Projects feature sees it: enough to name a link
/// and to offer it in the linking step.
struct FirebaseCatalogProject: Hashable, Sendable {
    let accountId: String
    let projectId: String
    var displayName: String
    /// The project's apps when known (Growth cache); empty otherwise.
    var apps: [FirebaseCatalogApp] = []
}

struct FirebaseCatalogApp: Hashable, Sendable {
    let appId: String
    var displayName: String
    /// Bundle ID, package name or web URL.
    var identifier: String?
}

/// What is known about the user's Firebase projects, per account. Firebase
/// projects are not persisted by the regular sync (they load live in each
/// screen), so this merges two sources:
/// - the Growth cache (`GrowthRepository`, filled while `accountCategories`
///   is ON), read from storage;
/// - live lists loaded through `FirebaseProjectCataloging`.
///
/// Only a live list is authoritative: a project missing from it is gone. A
/// project missing from the cache alone may simply not be cached.
struct FirebaseCatalog: Sendable, Equatable {
    private(set) var projectsByAccount: [String: [FirebaseCatalogProject]] = [:]
    /// Accounts whose list was loaded live in this session.
    private(set) var liveAccountIds: Set<String> = []

    static let empty = FirebaseCatalog()

    /// Adds cached projects of an account, without overriding a live list.
    mutating func addCached(_ projects: [FirebaseCatalogProject], accountId: String) {
        guard !liveAccountIds.contains(accountId) else { return }
        projectsByAccount[accountId] = projects
    }

    /// Replaces an account's projects with a live list. Apps known from the
    /// cache are kept (the live list has no apps).
    mutating func setLive(_ projects: [FirebaseCatalogProject], accountId: String) {
        let cachedApps = Dictionary(
            (projectsByAccount[accountId] ?? []).map { ($0.projectId, $0.apps) },
            uniquingKeysWith: { first, _ in first }
        )
        projectsByAccount[accountId] = projects.map { project in
            var project = project
            if project.apps.isEmpty { project.apps = cachedApps[project.projectId] ?? [] }
            return project
        }
        liveAccountIds.insert(accountId)
    }

    func project(accountId: String, projectId: String) -> FirebaseCatalogProject? {
        projectsByAccount[accountId]?.first { $0.projectId == projectId }
    }

    func isLive(accountId: String) -> Bool {
        liveAccountIds.contains(accountId)
    }

    func projects(of accountId: String) -> [FirebaseCatalogProject] {
        projectsByAccount[accountId] ?? []
    }

    /// The cached Firebase projects of `accounts` (Growth cache), no network.
    static func cached(for accounts: [AccountModel], storage: PersistentStorable) async -> FirebaseCatalog {
        let repository = GrowthRepository(storage: storage)
        var catalog = FirebaseCatalog()
        for account in accounts where account.providerType == .firebase {
            let growth = (try? await repository.projects(accountId: account.id)) ?? []
            let projects = growth
                .filter { $0.origin.provider == .firebase && account.allowsApp(bundleId: $0.origin.externalId) }
                .map { project in
                    FirebaseCatalogProject(
                        accountId: account.id,
                        projectId: project.origin.externalId,
                        displayName: project.name,
                        apps: project.apps.map {
                            FirebaseCatalogApp(appId: $0.externalId, displayName: $0.name, identifier: $0.identifier)
                        }
                    )
                }
            if !projects.isEmpty {
                catalog.addCached(projects, accountId: account.id)
            }
        }
        return catalog
    }
}

// MARK: - Live

enum FirebaseProjectCatalogError: Error, Equatable {
    case missingCredentials
}

/// Loads an account's Firebase projects, and their apps, live.
@MainActor
protocol FirebaseProjectCataloging {
    func projects(of account: AccountModel) async throws -> [FirebaseCatalogProject]
    /// The apps (bundle IDs, package names) of `projectIds`, by project ID,
    /// loaded in parallel. A project whose apps can't be read is left out;
    /// throws only when the account can't be reached at all (credentials).
    func apps(of account: AccountModel, projectIds: [String]) async throws -> [String: [FirebaseCatalogApp]]
}

/// `FirebaseProjectCataloging` over the Firebase REST API, with the account's
/// stored credentials (service account or Google sign-in).
@MainActor
final class LiveFirebaseProjectCatalog: FirebaseProjectCataloging {

    private let keychain: KeyStorable
    private let googleAuth: (any GoogleAuthServicing)?

    init(keychain: KeyStorable = KeychainStorable.shared, googleAuth: (any GoogleAuthServicing)? = nil) {
        self.keychain = keychain
        self.googleAuth = googleAuth
    }

    func projects(of account: AccountModel) async throws -> [FirebaseCatalogProject] {
        let provider = try makeProvider(for: account)
        let projects = try await FirebaseProjectsService.fetchAll(provider: provider, account: account)
        return projects.map {
            FirebaseCatalogProject(accountId: account.id, projectId: $0.projectId, displayName: $0.displayName)
        }
    }

    func apps(of account: AccountModel, projectIds: [String]) async throws -> [String: [FirebaseCatalogApp]] {
        let provider = try makeProvider(for: account)
        return await withTaskGroup(of: (String, [FirebaseCatalogApp]?).self) { group in
            for projectId in Set(projectIds) {
                group.addTask {
                    let result = await FirebaseProjectAppsService.fetchApps(provider: provider, projectId: projectId)
                    guard !result.allFailed else { return (projectId, nil) }
                    let apps = result.apps.map {
                        FirebaseCatalogApp(appId: $0.appId, displayName: $0.displayName, identifier: $0.bundleId ?? $0.packageName)
                    }
                    return (projectId, apps)
                }
            }
            var appsByProject: [String: [FirebaseCatalogApp]] = [:]
            for await (projectId, apps) in group {
                if let apps { appsByProject[projectId] = apps }
            }
            return appsByProject
        }
    }

    private func makeProvider(for account: AccountModel) throws -> APIProviderFirebase {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)"),
              let provider = BackendEnvironment.firebaseProviders.makeProvider(
                  credentials: credentials,
                  tokens: googleAuth ?? GoogleAuthService.shared
              )
        else {
            throw FirebaseProjectCatalogError.missingCredentials
        }
        return provider
    }
}
