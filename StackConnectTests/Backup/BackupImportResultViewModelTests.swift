import XCTest
import StackProtocols
@testable import StackConnect

/// Backup import · result (plan `full-backup.md` §6.3, §6.6, §9).
@MainActor
final class BackupImportResultViewModelTests: XCTestCase {

    private var restorer: StubBackupRestorer!
    private var syncChecker: StubBackupSyncChecker!
    private var reconnector: RecordingPushReconnector!
    private var purchasing: ScriptedPushPurchasing!
    private var permission: FakePushNotificationPermission!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var importedReports: [BackupImportReport] = []

    private let northwind = AccountModel(id: "acc-nw", name: "Northwind", providerType: .apple)
    private let personal = AccountModel(id: "acc-me", name: "Personal", providerType: .apple, authMethod: .appleIdSignIn)

    override func setUp() async throws {
        try await super.setUp()
        restorer = StubBackupRestorer()
        syncChecker = StubBackupSyncChecker()
        reconnector = RecordingPushReconnector()
        purchasing = ScriptedPushPurchasing()
        permission = FakePushNotificationPermission()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        importedReports = []
    }

    override func tearDown() async throws {
        restorer = nil
        syncChecker = nil
        reconnector = nil
        purchasing = nil
        permission = nil
        keychain = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT() -> BackupImportResultViewModel {
        let preview = BackupPreview(
            payload: BackupPayload(createdAt: Date(timeIntervalSince1970: 1_797_000_000), appVersion: "3.1.0",
                                   passwordProtected: false, sections: BackupSections()),
            accounts: [],
            hiddenAccountCount: 0
        )
        return BackupImportResultViewModel(
            preview: preview,
            selection: BackupImportSelection(accountIds: [], conflictChoices: [:], dataItems: []),
            restorer: restorer,
            syncChecker: syncChecker,
            pushReconnector: reconnector,
            dependencies: PushOnboardingDependencies(
                purchasing: purchasing,
                entitlementReporter: PushEntitlementReportingStub(),
                permission: permission,
                analytics: analytics
            ),
            keychain: keychain,
            analytics: analytics,
            onImported: { [weak self] in self?.importedReports.append($0) }
        )
    }

    private func account(_ model: AccountModel, _ outcome: BackupImportOutcome, needsSignIn: Bool = false,
                         choice: BackupConflictChoice? = nil) -> BackupImportedAccount {
        BackupImportedAccount(fileId: "file-\(model.id)", name: model.name, provider: model.providerType, outcome: outcome,
                              account: outcome == .imported ? model : nil, needsSignIn: needsSignIn, choice: choice)
    }

    private var resultEvents: [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.action
                && $0.parameters[AnalyticsParameterKey.actionName] == .string(AnalyticsAction.importBackupResult.rawValue)
        }
    }

    // MARK: - Restore

    func testShowsWhatCameOverAndWhatNeedsAttention() async {
        var report = BackupImportReport()
        report.accounts = [account(northwind, .imported, choice: .replace),
                           account(personal, .imported, needsSignIn: true),
                           account(AccountModel(id: "acc-x", name: "Fabrikam", providerType: .apple), .failed(.invalidCredentials))]
        report.sections = [BackupImportedSection(item: .projects, outcome: .imported),
                           BackupImportedSection(item: .home, outcome: .failed(.storage))]
        report.droppedWidgets = 2
        report.appLockNotApplied = true
        restorer.report = report
        let sut = makeSUT()

        await sut.start()

        XCTAssertEqual(sut.uiState.phase, .done)
        XCTAssertEqual(sut.uiState.importedCount, 3)
        XCTAssertEqual(sut.uiState.totalCount, 5)
        XCTAssertEqual(sut.uiState.imported.map(\.id), ["account.file-acc-nw", "account.file-acc-me", "section.projects"])
        XCTAssertEqual(sut.uiState.notImported.map(\.id), ["account.file-acc-x", "section.home"])
        XCTAssertEqual(sut.uiState.notes.count, 2)
        XCTAssertEqual(sut.uiState.attention.map(\.reason), [.signIn])
        XCTAssertEqual(syncChecker.checkedIds, [["acc-nw"]], "personal logins are not synced")
        XCTAssertEqual(importedReports, [report], "the onboarding goes on with what was imported")
        XCTAssertTrue(sut.uiState.showsAllowNotifications)

        let event = resultEvents.last
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.importedBucket], .string(AnalyticsCountBucket(count: 3).rawValue))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.failedBucket], .string(AnalyticsCountBucket(count: 2).rawValue))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.conflictChoice], .string("replace"))
        for event in analytics.trackedEvents {
            XCTAssertFalse(event.parameters.values.contains(.string("Northwind")), "no names in analytics")
            XCTAssertFalse(event.parameters.values.contains(.string("acc-nw")), "no ids in analytics")
        }
    }

    func testStartsOnce() async {
        let sut = makeSUT()
        await sut.start()
        await sut.start()
        XCTAssertEqual(restorer.calls, 1)
    }

    func testAStoppedImportOffersTryAgain() async {
        var report = BackupImportReport()
        report.sections = [BackupImportedSection(item: .projects, outcome: .failed(.storage))]
        report.stoppedWithoutChanges = true
        restorer.report = report
        let sut = makeSUT()

        await sut.start()

        XCTAssertEqual(sut.uiState.phase, .stopped)
        XCTAssertTrue(importedReports.isEmpty, "nothing written: nothing for the onboarding")
        XCTAssertEqual(resultEvents.last?.parameters[AnalyticsParameterKey.result], .string("failure"))
        XCTAssertEqual(resultEvents.last?.parameters[AnalyticsParameterKey.errorCategory], .string("storage"))

        restorer.report = BackupImportReport(sections: [BackupImportedSection(item: .projects, outcome: .imported)])
        await sut.retry()
        XCTAssertEqual(restorer.calls, 2)
        XCTAssertEqual(sut.uiState.phase, .done)
    }

    // MARK: - Needs attention

    func testAFailedFirstSyncAsksToReconnectUntilFixed() async throws {
        let github = AccountModel(id: "acc-gh", name: "Northwind GH", providerType: .github, authMethod: .accessToken)
        restorer.report = BackupImportReport(accounts: [account(github, .imported), account(northwind, .imported)])
        syncChecker.failed = ["acc-gh", "acc-nw"]
        let sut = makeSUT()

        await sut.start()

        XCTAssertEqual(sut.uiState.attention.map(\.reason), [.reconnect, .reconnect])
        let row = try XCTUnwrap(sut.uiState.attention.first)
        XCTAssertTrue(row.canFix)
        guard case .reconnect(let account)? = sut.fix(row) else { return XCTFail("expected the reconnect wizard") }
        XCTAssertEqual(account.id, "acc-gh")
        // A key file account has no reconnect flow in the wizard.
        let keyRow = try XCTUnwrap(sut.uiState.attention.last)
        XCTAssertFalse(keyRow.canFix)
        XCTAssertNil(sut.fix(keyRow))

        syncChecker.failed = []
        await sut.wizardClosed()
        XCTAssertTrue(sut.uiState.attention.isEmpty)
    }

    func testASignInRowGoesOnceCredentialsAreStored() async {
        restorer.report = BackupImportReport(accounts: [account(personal, .imported, needsSignIn: true)])
        let sut = makeSUT()
        await sut.start()
        XCTAssertEqual(sut.uiState.attention.map(\.reason), [.signIn])

        keychain.set(Data("session".utf8), forKey: "credentials.acc-me")
        await sut.wizardClosed()

        XCTAssertTrue(sut.uiState.attention.isEmpty)
    }

    // MARK: - To finish

    func testRestorePurchases() async {
        let sut = makeSUT()
        purchasing.restoreOutcome = .restored(PushEntitlement(plan: .yearly, source: .purchase))
        await sut.restorePurchases()
        XCTAssertEqual(sut.uiState.restorePurchases, .restored)

        purchasing.restoreOutcome = .nothingToRestore
        await sut.restorePurchases()
        XCTAssertEqual(sut.uiState.restorePurchases, .message(PushOnboardingCopy.nothingToRestore))
    }

    func testAllowingNotificationsReconnectsPush() async {
        let sut = makeSUT()
        await sut.start()
        XCTAssertTrue(sut.uiState.showsAllowNotifications)

        await sut.allowNotifications()

        XCTAssertFalse(sut.uiState.showsAllowNotifications)
        XCTAssertEqual(reconnector.reconnectCalls, 1)
    }

    func testRefusedNotificationsReconnectNothing() async {
        permission = FakePushNotificationPermission(allows: false)
        let sut = makeSUT()

        await sut.allowNotifications()

        XCTAssertEqual(reconnector.reconnectCalls, 0)
    }
}

// MARK: - Doubles

@MainActor
final class StubBackupRestorer: BackupRestoring {
    var report = BackupImportReport()
    private(set) var calls = 0

    func restore(_ preview: BackupPreview, selection: BackupImportSelection) async -> BackupImportReport {
        calls += 1
        return report
    }
}

@MainActor
final class StubBackupSyncChecker: BackupImportSyncChecking {
    var failed: Set<String> = []
    private(set) var checkedIds: [[String]] = []

    func failedAccountIds(among accountIds: [String]) async -> Set<String> {
        checkedIds.append(accountIds)
        return failed.intersection(accountIds)
    }
}
