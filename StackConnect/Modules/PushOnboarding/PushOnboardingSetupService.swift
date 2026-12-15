import Foundation
import StackProtocols

// MARK: - Protocol

/// Reads what "Choose what sends alerts" offers and sets each chosen item
/// up with the existing push services, one task at a time.
@MainActor
protocol PushAlertsSetting: AnyObject {
    /// The project's repositories and apps (or the most recent ones).
    func items(for context: PushOnboardingContext) async -> PushSetupItems
    /// Runs one task. Throws a `PushSetupFailure` the row shows.
    func perform(_ task: PushSetupTask) async throws
}

// MARK: - Live

/// The live setup, through what Settings › Push uses: the device's
/// registration with the push service, the repositories' webhooks
/// (`CIPushSubscriptionManaging`), the apps' webhooks (`AppStorePushManaging`)
/// and revenue alerts (`AppStoreRevenueAlertManaging` plus the push service's
/// alert categories). Every webhook is created by this iPhone with the
/// account's own key; the push service never gets one.
@MainActor
final class LivePushAlertsSetup: PushAlertsSetting {

    /// Without a project: how many recent repositories and apps are offered.
    static let recentRepositoryLimit = 3
    static let recentAppLimit = 2

    private let storage: PersistentStorable
    private let inventoryLoader: StackProjectInventoryLoading
    private let relay: any PushRelayClienting
    private let repositories: CIPushSubscriptionManaging
    private let appStorePush: AppStorePushManaging
    private let revenue: AppStoreRevenueAlertManaging

    /// What `items(for:)` resolved, for `perform`.
    private var repositoryModels: [String: (CodeRepository, AccountModel)] = [:]
    private var appModels: [String: (AppModel, AccountModel)] = [:]

    init(storage: PersistentStorable? = nil,
         inventoryLoader: StackProjectInventoryLoading? = nil,
         relay: (any PushRelayClienting)? = nil,
         repositories: CIPushSubscriptionManaging? = nil,
         appStorePush: AppStorePushManaging? = nil,
         revenue: AppStoreRevenueAlertManaging? = nil) {
        let storage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = storage
        self.inventoryLoader = inventoryLoader ?? StackProjectInventoryLoader(storage: storage)
        self.relay = relay ?? BackendEnvironment.pushRelay
        self.repositories = repositories ?? CIPushSubscriptionService.shared
        self.appStorePush = appStorePush ?? AppStorePushService.shared
        self.revenue = revenue ?? AppStoreRevenueAlertService.shared
    }

    // MARK: Items

    func items(for context: PushOnboardingContext) async -> PushSetupItems {
        let inventory = await inventoryLoader.load()
        let result = Self.items(from: inventory, project: context.project)
        repositoryModels = result.repositories
        appModels = result.apps
        return result.items
    }

    /// The project's items, in its order; without a project, the most
    /// recently active repositories and the most recently changed apps.
    static func items(from inventory: StackProjectInventory, project: PushOnboardingProject?)
        -> (items: PushSetupItems, repositories: [String: (CodeRepository, AccountModel)], apps: [String: (AppModel, AccountModel)]) {
        var items = PushSetupItems(projectName: project?.name)
        var repositoryModels: [String: (CodeRepository, AccountModel)] = [:]
        var appModels: [String: (AppModel, AccountModel)] = [:]

        func addRepository(_ repository: CodeRepository, _ account: AccountModel) {
            guard CodeHostCIWebhookRegistrar.supportedHosts.contains(repository.host) else { return }
            let id = "\(account.id)|\(repository.id)"
            guard repositoryModels[id] == nil else { return }
            repositoryModels[id] = (repository, account)
            items.repositories.append(PushSetupRepository(id: id, accountId: account.id, accountName: account.name,
                                                          host: repository.host, fullPath: repository.fullPath))
        }
        func addApp(_ app: AppModel, _ account: AccountModel) {
            let id = "\(account.id)|\(app.id)"
            guard appModels[id] == nil else { return }
            appModels[id] = (app, account)
            items.apps.append(PushSetupApp(id: id, accountId: account.id, accountName: account.name, name: app.name,
                                           supportsRevenue: !account.isAppleIdSession))
        }

        if let project {
            for item in project.items {
                switch item {
                case .repository(let accountId, _, let path):
                    guard let account = inventory.account(id: accountId),
                          let repository = inventory.repositories[accountId]?.first(where: { $0.fullPath.caseInsensitiveCompare(path) == .orderedSame })
                    else { continue }
                    addRepository(repository, account)
                case .appStoreApp(let accountId, let appId):
                    guard let account = inventory.account(id: accountId),
                          let app = inventory.appStoreApps[accountId]?.first(where: { $0.id == appId }) else { continue }
                    addApp(app, account)
                case .googlePlayApp(let accountId, let packageName):
                    let title = inventory.googlePlayApps[accountId]?.first { $0.packageName == packageName }?.title
                    items.googlePlayApps.append(title ?? packageName)
                case .firebaseProject, .unknown:
                    continue
                }
            }
            return (items, repositoryModels, appModels)
        }

        let recentRepositories = inventory.accounts
            .flatMap { account in (inventory.repositories[account.id] ?? []).map { ($0, account) } }
            .filter { CodeHostCIWebhookRegistrar.supportedHosts.contains($0.0.host) }
            .sorted { ($0.0.lastActivityAt ?? .distantPast) > ($1.0.lastActivityAt ?? .distantPast) }
            .prefix(recentRepositoryLimit)
        for (repository, account) in recentRepositories { addRepository(repository, account) }

        let recentApps = inventory.accounts
            .flatMap { account in (inventory.appStoreApps[account.id] ?? []).filter { !$0.isArchived }.map { ($0, account) } }
            .sorted { ($0.0.lastModifiedDate ?? .distantPast) > ($1.0.lastModifiedDate ?? .distantPast) }
            .prefix(recentAppLimit)
        for (app, account) in recentApps { addApp(app, account) }

        if let play = inventory.accounts.lazy.compactMap({ inventory.googlePlayApps[$0.id]?.first }).first {
            items.googlePlayApps = [play.title ?? play.packageName]
        }
        return (items, repositoryModels, appModels)
    }

    // MARK: Tasks

    func perform(_ task: PushSetupTask) async throws {
        do {
            switch task {
            case .registerDevice:
                try await relay.ensureRegistered(pushToStartToken: nil)
            case .repository(let item, let scope):
                guard let (repository, account) = repositoryModels[item.id] else { throw PushSetupFailure.generic }
                _ = try await repositories.enable(repository: repository, account: account, scope: scope)
            case .appStoreAlerts(let item):
                guard let (app, account) = appModels[item.id] else { throw PushSetupFailure.generic }
                _ = try await appStorePush.enable(app: app, account: account)
            case .revenueAlerts(let item, let kinds):
                guard let (app, account) = appModels[item.id] else { throw PushSetupFailure.generic }
                if case .urlInUse = try await revenue.enable(app: app, account: account) {
                    throw PushSetupFailure(message: PushOnboardingCopy.revenueURLInUse)
                }
                let saved = try await relay.updateAlertPreferences(PushRevenueAlertKind.categories(for: kinds))
                await appStorePush.applyAlertPreferences(saved)
            }
        } catch let failure as PushSetupFailure {
            throw failure
        } catch {
            Log.print.error("[PushOnboarding] \(task.kind, privacy: .public) setup failed: \(error.localizedDescription, privacy: .public)")
            throw Self.failure(for: error)
        }
    }

    /// What the row reads for `error`: the services' own messages.
    static func failure(for error: Error) -> PushSetupFailure {
        if let error = error as? AppStorePushError { return PushSetupFailure(message: error.message) }
        if let error = error as? CIWebhookError { return PushSetupFailure(message: error.message) }
        return .generic
    }
}
