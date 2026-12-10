import Combine
import XCTest
@testable import StackConnect

/// Remote feature flags take effect in the running app: `FeatureFlagsStore`
/// publishes only real changes, the precedence holds with a remote source
/// updated live, and the widget mirror follows a flag flip.
@MainActor
final class FeatureFlagsLiveUpdateTests: XCTestCase {

    private var suites: [String] = []
    private var cancellables = Set<AnyCancellable>()

    override func tearDown() async throws {
        for suite in suites { UserDefaults().removePersistentDomain(forName: suite) }
        suites = []
        cancellables = []
        try await super.tearDown()
    }

    private func makeDefaults() -> UserDefaults {
        let suite = "FeatureFlagsLiveUpdateTests.\(UUID().uuidString)"
        suites.append(suite)
        return UserDefaults(suiteName: suite) ?? .standard
    }

    /// A store writing into `remote` instead of the app-wide values.
    private func makeStore(remote: MutableRemoteFeatureValues, notificationCenter: NotificationCenter = NotificationCenter()) -> FeatureFlagsStore {
        FeatureFlagsStore(notificationCenter: notificationCenter) { remote.values = $0.values }
    }

    // MARK: - Store

    func testApplyingANewSnapshotPublishesOnce() {
        let remote = MutableRemoteFeatureValues()
        let center = NotificationCenter()
        let store = makeStore(remote: remote, notificationCenter: center)
        var changes = 0
        var notifications = 0
        store.changes.sink { changes += 1 }.store(in: &cancellables)
        center.addObserver(forName: .featureFlagsDidChange, object: nil, queue: nil) { _ in notifications += 1 }

        let applied = store.apply(RemoteFeatureValueSnapshot(values: ["projects_enabled": true]))

        XCTAssertTrue(applied)
        XCTAssertEqual(store.revision, 1)
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(remote.values, ["projects_enabled": true])
    }

    func testApplyingAnIdenticalSnapshotPublishesNothing() {
        let remote = MutableRemoteFeatureValues()
        let store = makeStore(remote: remote)
        var changes = 0
        store.changes.sink { changes += 1 }.store(in: &cancellables)

        store.apply(RemoteFeatureValueSnapshot(values: ["projects_enabled": true]))
        let appliedAgain = store.apply(RemoteFeatureValueSnapshot(values: ["projects_enabled": true]))

        XCTAssertFalse(appliedAgain)
        XCTAssertEqual(store.revision, 1)
        XCTAssertEqual(changes, 1)
    }

    func testEveryDifferentSnapshotPublishes() {
        let store = makeStore(remote: MutableRemoteFeatureValues())
        var changes = 0
        store.changes.sink { changes += 1 }.store(in: &cancellables)

        store.apply(RemoteFeatureValueSnapshot(values: [:]))
        store.apply(RemoteFeatureValueSnapshot(values: ["today_enabled": true]))
        store.apply(RemoteFeatureValueSnapshot(values: ["today_enabled": false]))

        XCTAssertEqual(store.revision, 3)
        XCTAssertEqual(changes, 3)
        XCTAssertEqual(store.remoteValues, RemoteFeatureValueSnapshot(values: ["today_enabled": false]))
    }

    func testChangesFireAfterTheNewValuesAreReadable() {
        let remote = MutableRemoteFeatureValues()
        let store = makeStore(remote: remote)
        let flags = FeatureFlags(defaults: makeDefaults(), remoteValues: remote)
        var seen: [Bool] = []
        store.changes.sink { seen.append(flags.isEnabled(.authenticator)) }.store(in: &cancellables)

        store.apply(RemoteFeatureValueSnapshot(values: ["authenticator_enabled": true]))

        XCTAssertEqual(seen, [true])
    }

    // MARK: - Precedence with a live remote source

    func testRemoteValueAppliedLaterWinsOverTheCompiledDefault() {
        let remote = MutableRemoteFeatureValues()
        let store = makeStore(remote: remote)
        let flags = FeatureFlags(defaults: makeDefaults(), remoteValues: remote)
        XCTAssertFalse(flags.isEnabled(.projects), "Compiled-in default: OFF")

        store.apply(RemoteFeatureValueSnapshot(values: ["projects_enabled": true]))
        XCTAssertTrue(flags.isEnabled(.projects), "The same FeatureFlags sees the live update")

        store.apply(RemoteFeatureValueSnapshot(values: ["projects_enabled": false]))
        XCTAssertFalse(flags.isEnabled(.projects))
    }

    func testStoredValueStillWinsOverALiveRemoteUpdate() {
        let remote = MutableRemoteFeatureValues()
        let store = makeStore(remote: remote)
        let defaults = makeDefaults()
        defaults.set(false, forKey: FeatureFlag.googlePlayAccounts.rawValue)
        let flags = FeatureFlags(defaults: defaults, remoteValues: remote)

        store.apply(RemoteFeatureValueSnapshot(values: ["google_play_accounts_enabled": true]))

        XCTAssertFalse(flags.isEnabled(.googlePlayAccounts), "Launch argument / stored value > remote")
    }

    func testParameterRemovedRemotelyFallsBackToTheDefault() {
        let remote = MutableRemoteFeatureValues()
        let store = makeStore(remote: remote)
        let flags = FeatureFlags(defaults: makeDefaults(), remoteValues: remote)

        store.apply(RemoteFeatureValueSnapshot(values: ["account_connection_guide_enabled": false]))
        XCTAssertFalse(flags.isEnabled(.accountConnectionGuide), "The kill switch turns it off live")

        store.apply(RemoteFeatureValueSnapshot(values: [:]))
        XCTAssertTrue(flags.isEnabled(.accountConnectionGuide), "Compiled-in default (ON) once the parameter is gone")
    }

    func testLocalOnlyFlagIgnoresRemoteUpdates() {
        let remote = MutableRemoteFeatureValues()
        let store = makeStore(remote: remote)
        let flags = FeatureFlags(defaults: makeDefaults(), remoteValues: remote)

        store.apply(RemoteFeatureValueSnapshot(values: ["googlePlayReleaseWrites": true]))

        XCTAssertFalse(flags.isEnabled(.googlePlayReleaseWrites))
    }

    // MARK: - Widget mirror

    func testWidgetMirrorWritesAtStartAndOnEveryChange() {
        let remote = MutableRemoteFeatureValues()
        let subject = PassthroughSubject<Void, Never>()
        let flags = FeatureFlags(defaults: makeDefaults(), remoteValues: remote)
        var googlePlayWrites: [Bool] = []
        var projectsWrites: [Bool] = []
        var reactions: [WidgetFeatureFlagsMirror.Change] = []
        let mirror = WidgetFeatureFlagsMirror(
            featureFlags: flags,
            flagChanges: subject.eraseToAnyPublisher(),
            setGooglePlayAccountsEnabled: { googlePlayWrites.append($0) },
            setProjectsEnabled: { projectsWrites.append($0) },
            onChange: { reactions.append($0) }
        )

        mirror.start()
        XCTAssertEqual(googlePlayWrites, [false])
        XCTAssertEqual(projectsWrites, [false])
        XCTAssertTrue(reactions.isEmpty, "The launch mirror reloads nothing")

        remote.values = ["projects_enabled": true]
        subject.send()
        XCTAssertEqual(projectsWrites, [false, true])
        XCTAssertEqual(reactions, [WidgetFeatureFlagsMirror.Change(googlePlayAccounts: false, projects: true)])

        remote.values = ["projects_enabled": true, "today_enabled": true]
        subject.send()
        XCTAssertEqual(reactions.count, 1, "An unrelated flag change reloads no widget")

        remote.values = ["projects_enabled": true, "google_play_accounts_enabled": true]
        subject.send()
        XCTAssertEqual(googlePlayWrites.last, true)
        XCTAssertEqual(reactions.last, WidgetFeatureFlagsMirror.Change(googlePlayAccounts: true, projects: false))
    }
}

/// Remote Config stand-in whose values can change mid-test (a live update).
final class MutableRemoteFeatureValues: RemoteFeatureValueProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Bool]

    init(_ values: [String: Bool] = [:]) {
        storage = values
    }

    var values: [String: Bool] {
        get { lock.withLock { storage } }
        set { lock.withLock { storage = newValue } }
    }

    func boolValue(forKey key: String) -> Bool? {
        values[key]
    }
}
