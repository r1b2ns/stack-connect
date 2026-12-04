import Security
import XCTest
@testable import StackConnect

/// `KeyChainBackend` that keeps whole attribute sets, keyed by account and
/// sync attribute (a synced and a local item of the same account are two
/// items, as in the real Keychain). Records every query / item that names
/// `kSecAttrSynchronizable` (the store never should).
private final class AttributeKeychainBackend: KeychainBackend, @unchecked Sendable {

    struct Item {
        var data: Data
        var accessible: String
        var synchronizable: Bool
    }

    var items: [String: Item] = [:]   // "account|sync"
    private(set) var receivedSynchronizableAttribute: [Any] = []

    private func record(_ dictionary: [String: Any]) {
        if let value = dictionary[kSecAttrSynchronizable as String] {
            receivedSynchronizableAttribute.append(value)
        }
    }

    private func id(_ account: String, _ sync: Bool) -> String { "\(account)|\(sync)" }

    private func matches(_ item: (key: String, value: Item), _ query: [String: Any]) -> Bool {
        let account = String(item.key.split(separator: "|")[0])
        if let wanted = query[kSecAttrAccount as String] as? String, wanted != account { return false }
        let sync = query[kSecAttrSynchronizable as String]
        if let flag = sync as? Bool, flag != item.value.synchronizable { return false }
        return true
    }

    func copyMatching(_ query: [String: Any]) -> (status: OSStatus, result: AnyObject?) {
        record(query)
        let found = items.filter { matches($0, query) }
        guard !found.isEmpty else { return (errSecItemNotFound, nil) }
        if (query[kSecMatchLimit as String] as? String) == (kSecMatchLimitAll as String) {
            let list: [[String: Any]] = found.map { [kSecAttrAccount as String: String($0.key.split(separator: "|")[0])] }
            return (errSecSuccess, list as NSArray)
        }
        return (errSecSuccess, found.first?.value.data as AnyObject?)
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        record(attributes)
        guard let account = attributes[kSecAttrAccount as String] as? String,
              let data = attributes[kSecValueData as String] as? Data,
              let accessible = attributes[kSecAttrAccessible as String] as? String else { return errSecParam }
        let sync = attributes[kSecAttrSynchronizable as String] as? Bool ?? false
        guard items[id(account, sync)] == nil else { return errSecDuplicateItem }
        items[id(account, sync)] = Item(data: data, accessible: accessible, synchronizable: sync)
        return errSecSuccess
    }

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        record(query)
        record(attributes)
        let keys = items.filter { matches($0, query) }.map(\.key)
        guard !keys.isEmpty else { return errSecItemNotFound }
        for key in keys {
            if let data = attributes[kSecValueData as String] as? Data { items[key]?.data = data }
            if let accessible = attributes[kSecAttrAccessible as String] as? String { items[key]?.accessible = accessible }
        }
        return errSecSuccess
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        record(query)
        let keys = items.filter { matches($0, query) }.map(\.key)
        guard !keys.isEmpty else { return errSecItemNotFound }
        keys.forEach { items[$0] = nil }
        return errSecSuccess
    }
}

final class KeychainAuthenticatorStoreTests: XCTestCase {

    private var backend: AttributeKeychainBackend!
    private var center: NotificationCenter!

    override func setUp() {
        super.setUp()
        backend = AttributeKeychainBackend()
        center = NotificationCenter()
    }

    private func makeSUT() -> KeychainAuthenticatorStore {
        KeychainAuthenticatorStore(service: "test.authenticator", backend: backend, notificationCenter: center)
    }

    func testEachAccountIsItsOwnDeviceOnlyItem() throws {
        let sut = makeSUT()
        let github = AuthenticatorFixtures.account("GitHub", order: 1)
        let aws = AuthenticatorFixtures.account("AWS", order: 0)

        try sut.save([github, aws])

        XCTAssertEqual(backend.items.count, 2)
        XCTAssertTrue(backend.items.values.allSatisfy { !$0.synchronizable })
        XCTAssertTrue(backend.items.values.allSatisfy { $0.accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String })
        XCTAssertEqual(try sut.loadAll().map(\.issuer), ["AWS", "GitHub"], "List order")
        XCTAssertEqual(try sut.loadAll().first?.secret, AuthenticatorFixtures.secret)
    }

    func testSaveReplacesTheSameAccount() throws {
        let sut = makeSUT()
        var account = AuthenticatorFixtures.account("GitHub", order: 0)
        try sut.save(account)
        account.issuer = "GitHub Enterprise"

        try sut.save(account)

        XCTAssertEqual(backend.items.count, 1)
        XCTAssertEqual(try sut.loadAll().map(\.issuer), ["GitHub Enterprise"])
    }

    func testDeleteRemovesTheItem() throws {
        let sut = makeSUT()
        let account = AuthenticatorFixtures.account("GitHub", order: 0)
        try sut.save(account)

        try sut.delete(id: account.id)

        XCTAssertTrue(try sut.loadAll().isEmpty)
        XCTAssertNoThrow(try sut.delete(id: account.id), "Deleting a missing item is fine")
    }

    func testNoQueryOrItemIsEverSynchronizable() throws {
        let sut = makeSUT()
        var account = AuthenticatorFixtures.account("GitHub", order: 0)
        try sut.save(account)
        account.issuer = "GitHub Enterprise"

        try sut.save(account)
        _ = try sut.loadAll()
        try sut.delete(id: account.id)

        XCTAssertTrue(backend.receivedSynchronizableAttribute.isEmpty, "No query or item names kSecAttrSynchronizable")
    }

    func testUpdatesKeepTheItemDeviceOnly() throws {
        let sut = makeSUT()
        var account = AuthenticatorFixtures.account("GitHub", order: 0)
        try sut.save(account)
        account.issuer = "GitHub Enterprise"

        try sut.save(account)

        XCTAssertEqual(backend.items.count, 1)
        XCTAssertTrue(backend.items.values.allSatisfy { !$0.synchronizable })
        XCTAssertTrue(backend.items.values.allSatisfy { $0.accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String })
    }

    func testWritesPostAChange() throws {
        let sut = makeSUT()
        let expectation = expectation(forNotification: .authenticatorAccountsDidChange, object: nil, notificationCenter: center)

        try sut.save(AuthenticatorFixtures.account("GitHub", order: 0))

        wait(for: [expectation], timeout: 1)
    }
}
