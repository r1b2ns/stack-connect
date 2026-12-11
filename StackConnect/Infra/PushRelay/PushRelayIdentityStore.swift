import Foundation

/// Where this device's relay identity and the last push-to-start token sent
/// live: the Keychain (the device secret authenticates every relay call).
/// Readable after the first unlock (`KeychainAccessibilityPolicy.standard`),
/// so the background launches iOS does for push-to-start can use them.
@MainActor
protocol PushRelayIdentityStoring: AnyObject {
    var identity: PushRelayIdentity? { get }
    func save(_ identity: PushRelayIdentity)
    /// Hex of the push-to-start token the relay last accepted.
    var lastPushToStartToken: String? { get }
    func saveLastPushToStartToken(_ token: String?)
    /// Forgets the identity and the last token (device deleted on the relay).
    func clear()
}

@MainActor
final class PushRelayIdentityStore: PushRelayIdentityStoring {

    static let identityKey = "pushRelay.identity"
    static let pushToStartTokenKey = "pushRelay.lastPushToStartToken"

    private let keychain: KeyStorable

    init(keychain: KeyStorable = KeychainStorable.shared) {
        self.keychain = keychain
    }

    var identity: PushRelayIdentity? {
        keychain.object(forKey: Self.identityKey)
    }

    func save(_ identity: PushRelayIdentity) {
        keychain.setObject(identity, forKey: Self.identityKey)
    }

    var lastPushToStartToken: String? {
        keychain.string(forKey: Self.pushToStartTokenKey)
    }

    func saveLastPushToStartToken(_ token: String?) {
        if let token {
            keychain.set(token, forKey: Self.pushToStartTokenKey)
        } else {
            keychain.removeObject(forKey: Self.pushToStartTokenKey)
        }
    }

    func clear() {
        keychain.removeObject(forKey: Self.identityKey)
        keychain.removeObject(forKey: Self.pushToStartTokenKey)
    }
}
