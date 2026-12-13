#if DEBUG
import Foundation

/// Cloud Pub/Sub in the DEBUG fake data mode: every call succeeds, in
/// memory. No call leaves the device.
struct FakeGooglePubSubSessionFactory: GooglePubSubSessionMaking {

    static let projectId = "stackconnect-demo"

    func makeSession(for account: AccountModel, keychain: KeyStorable) throws -> GooglePubSubSession {
        GooglePubSubSession(projectId: Self.projectId, client: FakeGooglePubSubClient())
    }
}

struct FakeGooglePubSubClient: GooglePubSubClienting {
    func createTopic(projectId: String, topicId: String) async throws -> Bool { true }
    func grantPublisher(projectId: String, topicId: String, member: String) async throws {}
    func upsertPushSubscription(projectId: String, subscriptionId: String, topicId: String, pushEndpoint: String) async throws {}
    func deleteSubscription(projectId: String, subscriptionId: String) async throws {}
}
#endif
