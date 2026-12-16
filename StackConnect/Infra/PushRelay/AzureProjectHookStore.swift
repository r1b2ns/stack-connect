import Foundation

/// The relay's Azure DevOps project hook of one project, as last created or
/// found again (`POST /v1/azure-project-hooks`). Its URL is how the
/// project's pipeline subscriptions are found on Azure DevOps once the relay
/// forgot the hook (a re-registration): never logged nor shown.
struct AzureProjectHookRecord: Codable, Equatable, Sendable {
    /// The project GUID, lowercased.
    let projectId: String
    var hookId: String
    var url: String
    /// URLs of earlier project hooks of this project (before a
    /// re-registration) whose subscriptions may still be on Azure DevOps.
    var previousURLs: [String] = []
}

/// The stored list (one record, `cipush.azureProjectHooks`). Its type name is
/// the SwiftData row's type key: never rename it once shipped.
struct AzureProjectHookRecordList: Codable, Equatable, Sendable {
    var items: [AzureProjectHookRecord]
}

/// The project hooks kept on the device (app data, in SwiftData: the URL is
/// no secret, the secret is never stored).
@MainActor
final class AzureProjectHookStore {

    static let storageId = "cipush.azureProjectHooks"

    private let storage: PersistentStorable

    init(storage: PersistentStorable) {
        self.storage = storage
    }

    func record(projectId: String) async -> AzureProjectHookRecord? {
        await records().first { $0.projectId == projectId.lowercased() }
    }

    /// The project's hook is now `hookId` / `url`; a different URL stored
    /// before is kept in `previousURLs`.
    func save(projectId: String, hookId: String, url: String) async {
        var items = await records()
        let key = projectId.lowercased()
        var record = items.first { $0.projectId == key } ?? AzureProjectHookRecord(projectId: key, hookId: hookId, url: url)
        if record.url != url, !record.previousURLs.contains(record.url) {
            record.previousURLs.append(record.url)
        }
        record.hookId = hookId
        record.url = url
        items.removeAll { $0.projectId == key }
        items.append(record)
        await write(items)
    }

    /// The earlier URLs' subscriptions are gone.
    func forgetPreviousURLs(projectId: String) async {
        var items = await records()
        guard let index = items.firstIndex(where: { $0.projectId == projectId.lowercased() }),
              !items[index].previousURLs.isEmpty else { return }
        items[index].previousURLs = []
        await write(items)
    }

    func remove(projectId: String) async {
        var items = await records()
        items.removeAll { $0.projectId == projectId.lowercased() }
        await write(items)
    }

    func records() async -> [AzureProjectHookRecord] {
        do {
            return try await storage.fetch(AzureProjectHookRecordList.self, id: Self.storageId)?.items ?? []
        } catch {
            Log.print.error("[PushRelay] Azure DevOps project hooks not read: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    private func write(_ items: [AzureProjectHookRecord]) async {
        do {
            if items.isEmpty {
                try await storage.delete(AzureProjectHookRecordList.self, id: Self.storageId)
            } else {
                try await storage.save(AzureProjectHookRecordList(items: items), id: Self.storageId)
            }
        } catch {
            Log.print.error("[PushRelay] Azure DevOps project hooks not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
