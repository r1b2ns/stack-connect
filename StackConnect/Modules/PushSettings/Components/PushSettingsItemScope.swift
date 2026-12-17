import Foundation

// MARK: - Item scope

/// The items a provider's push settings screen is limited to, when it opens
/// from an item instead of Settings › Push: a repository's settings, an app's
/// detail, or a project's editor (one scope per provider of its items). Only
/// the listed items show, each under its account; every other account and
/// item of the provider is left out.
///
/// Keys per provider: App Store Connect app ids, Google Play package names,
/// repository full paths (`CodeRepository.fullPath`, compared without case,
/// like `StackProjectItem.repository`).
struct PushSettingsItemScope: Hashable {

    /// Account id → the keys of its items in scope.
    let itemsByAccount: [String: Set<String>]
    /// The screen's title (the repository's or the app's name, or the
    /// provider's on a project's screen); `nil` keeps the screen's own.
    let title: String?

    init(itemsByAccount: [String: Set<String>], title: String? = nil) {
        self.itemsByAccount = itemsByAccount.mapValues { Set($0.map(Self.normalized)) }
        self.title = title
    }

    /// One item of one account.
    init(accountId: String, key: String, title: String? = nil) {
        self.init(itemsByAccount: [accountId: [key]], title: title)
    }

    /// The accounts with an item in scope.
    var accountIds: Set<String> { Set(itemsByAccount.keys) }

    /// How many items the scope lists.
    var itemCount: Int { itemsByAccount.values.reduce(0) { $0 + $1.count } }

    func contains(accountId: String, key: String) -> Bool {
        itemsByAccount[accountId]?.contains(Self.normalized(key)) ?? false
    }

    /// Repository paths differ in case between a host's answers and a
    /// project's stored link: keys compare lowercased.
    private static func normalized(_ key: String) -> String { key.lowercased() }
}

// MARK: - Scoped destination

/// A provider's push settings limited to some items: what a repository's
/// "Push", an app's "Push" or a project's provider row opens
/// (`HomeRoute.scopedPushSettings`).
struct ScopedPushSettingsDestination: Hashable {
    let provider: AccountPushSettingsDestination
    let scope: PushSettingsItemScope

    /// A repository's push settings (Repository Settings › Push).
    static func repository(_ repository: CodeRepository, accountId: String) -> ScopedPushSettingsDestination {
        ScopedPushSettingsDestination(provider: .codeHost(repository.host),
                                      scope: PushSettingsItemScope(accountId: accountId, key: repository.fullPath,
                                                                   title: repository.name))
    }

    /// An App Store Connect app's push settings (app detail › Push).
    static func appStoreApp(id: String, name: String, accountId: String) -> ScopedPushSettingsDestination {
        ScopedPushSettingsDestination(provider: .appStoreConnect,
                                      scope: PushSettingsItemScope(accountId: accountId, key: id, title: name))
    }

    /// A Google Play app's push settings (app detail › Push): Google Play's
    /// alerts are set per account, so the screen shows the app's account.
    static func googlePlayApp(packageName: String, name: String, accountId: String) -> ScopedPushSettingsDestination {
        ScopedPushSettingsDestination(provider: .googlePlay,
                                      scope: PushSettingsItemScope(accountId: accountId, key: packageName, title: name))
    }
}

extension ScopedPushSettingsDestination {

    /// A store app's push settings (the stores' app detail › Push); `nil`
    /// for a provider without push settings.
    static func storeApp(_ app: StoreApp) -> ScopedPushSettingsDestination? {
        switch app.origin.provider {
        case .apple:
            return .appStoreApp(id: app.origin.externalId, name: app.name, accountId: app.origin.accountId)
        case .googlePlay:
            return .googlePlayApp(packageName: app.origin.externalId, name: app.name, accountId: app.origin.accountId)
        case .firebase, .github, .gitlab, .azureDevOps:
            return nil
        }
    }
}

// MARK: - Project scope

/// A project's push settings (Edit Project › Push): one row per provider
/// with an item in the project, in Settings › Push's order (App Store
/// Connect, Google Play, then the code hosts), each opening that provider's
/// screen limited to the project's items. Firebase projects have no push
/// settings: they are counted, never listed.
struct ProjectPushSettingsScope: Hashable {

    let projectName: String
    let destinations: [ScopedPushSettingsDestination]
    /// The project's items without push settings (Firebase projects).
    let unavailableItemCount: Int

    init(projectName: String, items: [StackProjectItem]) {
        self.projectName = projectName
        var appStore: [String: Set<String>] = [:]
        var googlePlay: [String: Set<String>] = [:]
        var repositories: [CodeHostKind: [String: Set<String>]] = [:]
        var unavailable = 0
        for item in items {
            switch item {
            case .appStoreApp(let accountId, let appId):
                appStore[accountId, default: []].insert(appId)
            case .googlePlayApp(let accountId, let packageName):
                googlePlay[accountId, default: []].insert(packageName)
            case .repository(let accountId, let host, let path):
                repositories[host, default: [:]][accountId, default: []].insert(path)
            case .firebaseProject:
                unavailable += 1
            case .unknown:
                continue
            }
        }
        var destinations: [ScopedPushSettingsDestination] = []
        if !appStore.isEmpty {
            destinations.append(ScopedPushSettingsDestination(provider: .appStoreConnect,
                                                              scope: PushSettingsItemScope(itemsByAccount: appStore)))
        }
        if !googlePlay.isEmpty {
            destinations.append(ScopedPushSettingsDestination(provider: .googlePlay,
                                                              scope: PushSettingsItemScope(itemsByAccount: googlePlay)))
        }
        for host in CodeHostKind.allCases {
            guard let byAccount = repositories[host], !byAccount.isEmpty else { continue }
            destinations.append(ScopedPushSettingsDestination(provider: .codeHost(host),
                                                              scope: PushSettingsItemScope(itemsByAccount: byAccount)))
        }
        self.destinations = destinations
        self.unavailableItemCount = unavailable
    }

    /// At least one item of the project can send pushes.
    var hasPushItems: Bool { !destinations.isEmpty }
}

// MARK: - Accounts

extension Array where Element == AccountModel {

    /// The accounts with an item in `itemScope`; all of them without one.
    func scoped(toItems itemScope: PushSettingsItemScope?) -> [AccountModel] {
        guard let itemScope else { return self }
        return filter { itemScope.accountIds.contains($0.id) }
    }
}
