import Combine
import Foundation
@testable import StackConnect

/// In-memory `AuthenticatorStoring` that records calls and can be told to fail.
final class MockAuthenticatorStore: AuthenticatorStoring, @unchecked Sendable {

    struct InjectedFailure: Error {}

    private let lock = NSLock()
    private var _accounts: [UUID: AuthenticatorAccount]

    var failsSave = false
    var failsDelete = false
    private(set) var savedBatches: [[AuthenticatorAccount]] = []
    private(set) var deletedIds: [UUID] = []

    init(accounts: [AuthenticatorAccount] = []) {
        _accounts = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
    }

    var accounts: [AuthenticatorAccount] {
        lock.withLock { Array(_accounts.values) }
            .sorted { ($0.sortOrder, $0.createdAt) < ($1.sortOrder, $1.createdAt) }
    }

    func loadAll() throws -> [AuthenticatorAccount] {
        accounts
    }

    func save(_ accounts: [AuthenticatorAccount]) throws {
        if failsSave { throw InjectedFailure() }
        lock.withLock {
            savedBatches.append(accounts)
            accounts.forEach { _accounts[$0.id] = $0 }
        }
    }

    func delete(id: UUID) throws {
        if failsDelete { throw InjectedFailure() }
        lock.withLock {
            deletedIds.append(id)
            _accounts[id] = nil
        }
    }
}

/// Face ID / passcode stand-in with a scripted answer.
final class MockAuthenticatorOwnerAuthenticator: AuthenticatorOwnerAuthenticating, @unchecked Sendable {
    var succeeds: Bool
    private(set) var reasons: [String] = []

    init(succeeds: Bool = true) {
        self.succeeds = succeeds
    }

    func authenticate(reason: String) async -> Bool {
        reasons.append(reason)
        return succeeds
    }
}

final class MockAuthenticatorPasteboard: AuthenticatorPasteboardWriting, @unchecked Sendable {
    private(set) var copiedCodes: [String] = []

    func copy(code: String) {
        copiedCodes.append(code)
    }
}

struct MockAuthenticatorLinkableAccounts: AuthenticatorLinkableAccountsProviding {
    var accounts: [AccountModel] = []

    func linkableAccounts() async -> [AccountModel] {
        accounts
    }
}

@MainActor
final class MockAuthenticatorLock: AuthenticatorLocking {
    @Published var isLocked: Bool
    var unlockSucceeds = true
    private(set) var unlockCallCount = 0
    private(set) var requireFaceIDChangeCount = 0

    init(isLocked: Bool = false) {
        self.isLocked = isLocked
    }

    var lockStatePublisher: AnyPublisher<Bool, Never> {
        $isLocked.removeDuplicates().eraseToAnyPublisher()
    }

    func unlock() async -> Bool {
        unlockCallCount += 1
        if unlockSucceeds { isLocked = false }
        return unlockSucceeds
    }

    func requireFaceIDDidChange() {
        requireFaceIDChangeCount += 1
    }
}

struct StubQRImageDecoder: AuthenticatorQRImageDecoding {
    var payloads: [String] = []

    func payloads(in imageData: Data) async -> [String] {
        payloads
    }
}

struct StubCameraAuthorization: AuthenticatorCameraAuthorizing {
    var hasCamera = true
    var access: AuthenticatorCameraAccess = .authorized
    var grantsOnRequest = true

    func currentAccess() -> AuthenticatorCameraAccess { access }
    func requestAccess() async -> Bool { grantsOnRequest }
}

enum AuthenticatorFixtures {
    /// RFC 6238 SHA1 seed.
    static let secret = Data("12345678901234567890".utf8)

    static func account(
        _ issuer: String,
        account: String = "dana@example.com",
        order: Int,
        link: String? = nil
    ) -> AuthenticatorAccount {
        AuthenticatorAccount(
            issuer: issuer,
            accountName: account,
            secret: secret,
            sortOrder: order,
            linkedAccountId: link,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(order))
        )
    }

    /// Preferences on a fresh in-memory store.
    static func preferences() -> AuthenticatorPreferences {
        AuthenticatorPreferences(storage: MockKeyStorable())
    }
}
