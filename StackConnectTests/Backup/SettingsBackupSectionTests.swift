import Combine
import XCTest
@testable import StackConnect

/// Settings › Backup: shown only with the `fullBackup` flag (live), with
/// the last backup's date.
@MainActor
final class SettingsBackupSectionTests: XCTestCase {

    private func makeSUT(
        flags: FeatureFlags,
        lastExport: Date? = nil,
        flagChanges: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()
    ) -> (SettingsViewModel, BackupLastExportStore) {
        let preferences = MockKeyStorable()
        let store = BackupLastExportStore(preferences: preferences)
        if let lastExport { store.recordExport(at: lastExport) }
        let sut = SettingsViewModel(
            storage: MockPersistentStorable(),
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            featureFlags: flags,
            backupExportStore: store,
            flagChanges: flagChanges
        )
        return (sut, store)
    }

    func testTheSectionIsHiddenWithTheFlagOff() {
        let (sut, _) = makeSUT(flags: .testing([.fullBackup: false]))

        XCTAssertFalse(sut.uiState.showsBackup)
    }

    func testTheSectionShowsWithTheFlagOn() {
        let (sut, _) = makeSUT(flags: .testing([.fullBackup: true]))

        XCTAssertTrue(sut.uiState.showsBackup)
        XCTAssertNil(sut.uiState.lastBackupAt, "no backup yet")
    }

    func testTheSectionFollowsALiveFlagChange() {
        let changes = PassthroughSubject<Void, Never>()
        let remote = MutableRemoteFeatureValues()
        let suite = "SettingsBackupSectionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let flags = FeatureFlags(defaults: defaults, remoteValues: remote)
        let (sut, _) = makeSUT(flags: flags, flagChanges: changes.eraseToAnyPublisher())
        XCTAssertFalse(sut.uiState.showsBackup)

        remote.values = ["full_backup_enabled": true]
        changes.send()

        XCTAssertTrue(sut.uiState.showsBackup)
    }

    func testTheLastBackupDateIsShownAndRefreshed() {
        let date = Date(timeIntervalSince1970: 1_797_000_000)
        let (sut, store) = makeSUT(flags: .testing([.fullBackup: true]), lastExport: date)
        XCTAssertEqual(sut.uiState.lastBackupAt, date)

        let later = date.addingTimeInterval(3_600)
        store.recordExport(at: later)
        sut.loadBackupSummary()

        XCTAssertEqual(sut.uiState.lastBackupAt, later)
    }
}
