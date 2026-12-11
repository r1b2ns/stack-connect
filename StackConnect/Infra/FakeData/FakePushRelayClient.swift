#if DEBUG
import Foundation

/// The relay in the DEBUG fake data mode: in memory, the device allowlisted.
/// No call leaves the device.
@MainActor
final class FakePushRelayClient: PushRelayClienting {

    private var identity: PushRelayIdentity?
    private var hooksById: [String: PushRelayHookSummary] = [:]
    private(set) var lastPushToStartToken: String?

    var isRegistered: Bool { identity != nil }
    var ownerId: String? { identity?.ownerId }

    @discardableResult
    func ensureRegistered(pushToStartToken: String?) async throws -> PushRelayIdentity {
        if let identity { return identity }
        let identity = PushRelayIdentity(ownerId: UUID().uuidString.lowercased(), deviceId: UUID().uuidString.lowercased(),
                                         deviceSecret: "fake", environment: .current)
        self.identity = identity
        lastPushToStartToken = pushToStartToken
        return identity
    }

    func deviceStatus() async throws -> PushRelayDeviceStatus {
        guard let identity else { throw PushRelayError.notRegistered }
        return PushRelayDeviceStatus(ownerId: identity.ownerId, deviceId: identity.deviceId, environment: identity.environment,
                                     canPush: true, hasPushToStartToken: lastPushToStartToken != nil)
    }

    func updatePushToStartToken(_ token: String) async throws {
        lastPushToStartToken = token
    }

    func clearPushToStartToken() async throws {
        lastPushToStartToken = nil
    }

    func deleteDevice() async throws {
        identity = nil
        hooksById = [:]
        lastPushToStartToken = nil
    }

    func registerActivityToken(runKey: String, token: String) async throws {}

    func createHook(_ request: PushRelayHookRequest) async throws -> PushRelayHook {
        guard request.host == CodeHostKind.github.rawValue else { throw PushRelayError.notSupported }
        let existing = hooksById.values.first { $0.repositoryId == request.repositoryId }
        let id = existing?.hookId ?? UUID().uuidString.lowercased()
        let url = "https://relay.invalid/ci/github/\(id)"
        hooksById[id] = PushRelayHookSummary(hookId: id, host: request.host, repositoryId: request.repositoryId,
                                             repositoryName: request.repositoryName, scope: request.scope, url: url)
        var hook = PushRelayHook(hookId: id, url: url, secret: "fake")
        hook.isNew = existing == nil
        return hook
    }

    func hooks() async throws -> [PushRelayHookSummary] {
        Array(hooksById.values)
    }

    func deleteHook(id: String) async throws {
        guard hooksById.removeValue(forKey: id) != nil else { throw PushRelayError.notFound }
    }
}
#endif
