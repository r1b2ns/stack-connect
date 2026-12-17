import Foundation

/// A repository whose CI runs follow on the lock screen: its webhook exists
/// on the host and on the relay.
struct CIPushSubscription: Codable, Equatable, Hashable, Sendable {
    let accountId: String
    let host: CodeHostKind
    /// `CodeRepository.id` ("github:owner/name").
    let repositoryId: String
    /// `CodeRepository.fullPath`.
    let repositoryName: String
    var scope: CIPushScope
    /// The relay's hook id.
    let hookId: String
    /// The webhook's delivery URL (found again on the host by it).
    let hookURL: String
    var enabledAt: Date
    /// GitLab: the numeric project id; Azure DevOps: the Git repository
    /// GUID (`CodeRepository.externalId`), for the hooks endpoints once the
    /// repository list is gone. `nil` for GitHub, and in lists stored
    /// before it existed (the project's path is used then).
    var externalId: String? = nil
    /// Azure DevOps: the project GUID, what the Approvals API of a Live
    /// Activity's Approve / Reject goes to. `nil` for the other hosts.
    var externalProjectId: String? = nil
    /// Azure DevOps: when it was turned on, the user couldn't delete service
    /// hook subscriptions in the project ("Delete subscriptions"). It works
    /// all the same; the row warns that the subscriptions Azure disables
    /// once they're turned off stay listed until an admin deletes them.
    /// `nil` when allowed, unknown, or on the other hosts.
    var missingDeletePermission: Bool? = nil

    /// The row's "can't delete subscriptions" warning shows.
    var lacksDeletePermission: Bool { missingDeletePermission == true }
}

/// The repositories turned on in Settings › Push, kept on the device so a
/// launch (a background one for push-to-start included) knows whether to
/// forward the push tokens without asking the relay. Not a secret (the
/// webhook secret is never stored): app data, in SwiftData.
@MainActor
protocol CIPushSubscriptionStoring: AnyObject {
    func subscriptions() async -> [CIPushSubscription]
    func save(_ subscription: CIPushSubscription) async
    func remove(repositoryId: String, accountId: String) async
}

/// The stored list (one record, `cipush.subscriptions`). Its type name is
/// the SwiftData row's type key: never rename it once shipped.
struct CIPushSubscriptionList: Codable, Equatable, Sendable {
    var items: [CIPushSubscription]
}

/// One record (`cipush.subscriptions`) holding the list.
@MainActor
final class CIPushSubscriptionStore: CIPushSubscriptionStoring {

    static let storageId = "cipush.subscriptions"

    private let storage: PersistentStorable

    init(storage: PersistentStorable? = nil) {
        self.storage = storage ?? SwiftDataStorable.shared
    }

    func subscriptions() async -> [CIPushSubscription] {
        do {
            return try await storage.fetch(CIPushSubscriptionList.self, id: Self.storageId)?.items ?? []
        } catch {
            Log.print.error("[PushRelay] Subscriptions not read: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    func save(_ subscription: CIPushSubscription) async {
        var items = await subscriptions()
        items.removeAll { CodeRepository.isSameId($0.repositoryId, subscription.repositoryId) && $0.accountId == subscription.accountId }
        items.append(subscription)
        await write(items)
    }

    func remove(repositoryId: String, accountId: String) async {
        var items = await subscriptions()
        items.removeAll { CodeRepository.isSameId($0.repositoryId, repositoryId) && $0.accountId == accountId }
        await write(items)
    }

    private func write(_ items: [CIPushSubscription]) async {
        do {
            if items.isEmpty {
                try await storage.delete(CIPushSubscriptionList.self, id: Self.storageId)
            } else {
                try await storage.save(CIPushSubscriptionList(items: items), id: Self.storageId)
            }
        } catch {
            Log.print.error("[PushRelay] Subscriptions not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
