import Foundation

/// Projects carried by an encrypted account file (`.scexport`, flag
/// `projects`, plan `projects.md` §9 phase 6).
///
/// **Export:** the projects that link at least one item of the exported
/// account, narrowed to those links: links to other accounts are dropped (and
/// so are dashboard pins of other accounts' Firebase projects), as are links
/// to apps outside the export's per-app scope. A link this version can't
/// read (`LinkedItemRef.unknown`) travels only when its raw JSON names the
/// exported account.
///
/// **Import:** the importer gives the account a new id (or the replaced
/// account's), so every link of the file is moved from the exported account
/// id to it. Projects merge by id (`ProjectStoring.importProjects`).
///
/// **Format:** an optional `projects` key of the payload, an array of
/// `ProjectModel` JSON objects. Files without it (older versions, or no
/// project to carry) import as before, and older importers ignore the key, so
/// the transfer format version is unchanged.
enum AccountProjectsTransfer {

    static let payloadKey = "projects"

    // MARK: - Export

    /// The projects to write into `accountId`'s file, in list order.
    /// - Parameter appIdentifiers: the per-app scope of the export, as App
    ///   Store app ids and Google Play package names; `nil` = every app.
    static func exportable(
        _ projects: [ProjectModel],
        accountId: String,
        appIdentifiers: Set<String>? = nil
    ) -> [ProjectModel] {
        projects
            .sorted { ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt) }
            .compactMap { project -> ProjectModel? in
                let links = project.links.filter { carries($0.item, accountId: accountId, appIdentifiers: appIdentifiers) }
                // Only unknown links left: nothing the importer can show.
                guard links.contains(where: { $0.item.service != nil }) else { return nil }
                var narrowed = project
                narrowed.links = links
                if case .linkedApp(let linkId) = narrowed.icon, !links.contains(where: { $0.id == linkId }) {
                    narrowed.icon = .initials
                }
                narrowed.dashboard = narrowed.dashboard.map { configuration in
                    var configuration = configuration
                    if let pinned = configuration.firebaseProject, pinned.accountId != accountId {
                        configuration.firebaseProject = nil
                    }
                    return configuration
                }
                return narrowed
            }
    }

    /// Whether `item` belongs in `accountId`'s file.
    static func carries(_ item: LinkedItemRef, accountId: String, appIdentifiers: Set<String>?) -> Bool {
        switch item {
        case .appStoreApp(let owner, let appId):
            return owner == accountId && (appIdentifiers?.contains(appId) ?? true)
        case .googlePlayApp(let owner, let packageName):
            return owner == accountId && (appIdentifiers?.contains(packageName) ?? true)
        case .firebaseProject(let owner, _), .firebaseApp(let owner, _, _), .repository(let owner, _, _):
            return owner == accountId
        case .unknown:
            return item.rawAccountId == accountId
        }
    }

    /// `projects` as the JSON value of the payload key, `nil` when there is
    /// nothing to write (the key is then left out).
    static func jsonObject(for projects: [ProjectModel]) -> Any? {
        guard !projects.isEmpty,
              let data = try? encoder.encode(projects),
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return object
    }

    // MARK: - Import

    /// The projects of a payload's `projects` value: each element decodes on
    /// its own, so one unreadable project doesn't lose the others. Absent or
    /// not an array: none.
    static func projects(fromJSONObject value: Any?) -> [ProjectModel] {
        guard let array = value as? [Any] else { return [] }
        return array.compactMap { element in
            guard JSONSerialization.isValidJSONObject(element),
                  let data = try? JSONSerialization.data(withJSONObject: element) else { return nil }
            return try? decoder.decode(ProjectModel.self, from: data)
        }
    }

    /// `projects` with every link of `exportedAccountId` moved to
    /// `importedAccountId`; links of any other account are dropped (a file
    /// only carries its own account's links). Projects left with nothing to
    /// show are dropped.
    static func remapped(_ projects: [ProjectModel], from exportedAccountId: String, to importedAccountId: String) -> [ProjectModel] {
        projects.compactMap { project -> ProjectModel? in
            var remapped = project
            remapped.links = project.links.compactMap { link -> ProjectLink? in
                guard link.item.rawOrKnownAccountId == exportedAccountId,
                      let item = link.item.replacingAccountId(with: importedAccountId) else { return nil }
                var moved = link
                moved.item = item
                return moved
            }
            guard remapped.links.contains(where: { $0.item.service != nil }) else { return nil }
            if case .linkedApp(let linkId) = remapped.icon, !remapped.links.contains(where: { $0.id == linkId }) {
                remapped.icon = .initials
            }
            remapped.dashboard = project.dashboard.map { configuration in
                var configuration = configuration
                if let pinned = configuration.firebaseProject {
                    configuration.firebaseProject = pinned.accountId == exportedAccountId
                        ? HomeWidgetFirebaseTarget(accountId: importedAccountId, projectId: pinned.projectId,
                                                   displayName: pinned.displayName, accountName: pinned.accountName)
                        : nil
                }
                return configuration
            }
            return remapped
        }
    }

    // MARK: - Coding

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

// MARK: - Account of a link

extension LinkedItemRef {

    /// The `accountId` field of an unknown link's raw JSON, when it has one.
    var rawAccountId: String? {
        guard case .unknown(let raw) = self,
              case .object(let fields)? = try? ProjectJSONValue.decoded(from: raw),
              case .string(let accountId)? = fields["accountId"] else { return nil }
        return accountId
    }

    /// `accountId` for a known link, `rawAccountId` for an unknown one.
    var rawOrKnownAccountId: String? {
        accountId ?? rawAccountId
    }

    /// The same item in another account (the transfer's id remap). An
    /// unknown link has its raw `accountId` field rewritten; `nil` when it
    /// has none.
    func replacingAccountId(with newAccountId: String) -> LinkedItemRef? {
        switch self {
        case .appStoreApp(_, let appId):
            return .appStoreApp(accountId: newAccountId, appId: appId)
        case .googlePlayApp(_, let packageName):
            return .googlePlayApp(accountId: newAccountId, packageName: packageName)
        case .firebaseProject(_, let projectId):
            return .firebaseProject(accountId: newAccountId, projectId: projectId)
        case .firebaseApp(_, let projectId, let appId):
            return .firebaseApp(accountId: newAccountId, projectId: projectId, appId: appId)
        case .repository(_, let host, let path):
            return .repository(accountId: newAccountId, host: host, path: path)
        case .unknown(let raw):
            guard case .object(var fields)? = try? ProjectJSONValue.decoded(from: raw),
                  fields["accountId"] != nil else { return nil }
            fields["accountId"] = .string(newAccountId)
            guard let data = try? ProjectJSONValue.object(fields).encoded() else { return nil }
            return .unknown(raw: data)
        }
    }
}

// MARK: - Export sheet inputs

/// What the export entry points (Settings › Accounts › an account, Account
/// Settings) hand the exporter about projects.
enum AccountExportScope {

    /// The per-app scope as app identifiers (App Store app ids, Google Play
    /// package names) of `apps`; `nil` (every app) without a scope.
    static func appIdentifiers(of apps: [ExportableApp], appsBundles: [String]?) -> Set<String>? {
        guard let appsBundles, !appsBundles.isEmpty else { return nil }
        let bundles = Set(appsBundles)
        return Set(apps.filter { bundles.contains($0.bundleId) }.flatMap { [$0.id, $0.bundleId] })
    }

    /// What an export carries about projects, read when the file is built
    /// (never what the sheet happened to load before): every stored project
    /// (none while the flag is OFF) and, with a per-app scope, the account's
    /// app identifiers it keeps, so project links to those apps travel.
    static func projectInputs(
        for account: AccountModel,
        appsBundles: [String]?,
        storage: PersistentStorable,
        featureFlags: FeatureFlags
    ) async -> (projects: [ProjectModel], scopedAppIdentifiers: Set<String>?) {
        let projects = await projects(storage: storage, featureFlags: featureFlags)
        guard !projects.isEmpty, let appsBundles, !appsBundles.isEmpty else { return (projects, nil) }
        let apps = await ExportableAppsLoader.apps(for: account, storage: storage)
        return (projects, appIdentifiers(of: apps, appsBundles: appsBundles))
    }

    /// Every stored project, or none while the `projects` flag is OFF (the
    /// file then carries no project).
    static func projects(storage: PersistentStorable, featureFlags: FeatureFlags) async -> [ProjectModel] {
        guard featureFlags.isEnabled(.projects) else { return [] }
        do {
            return try await storage.fetchAll(ProjectModel.self)
        } catch {
            Log.print.error("[AccountExport] Projects not read: \(error.localizedDescription)")
            return []
        }
    }
}
