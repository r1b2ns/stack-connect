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

    private func makeSUT(center: NotificationCenter = NotificationCenter(),
                         preview: BackupPreview? = nil,
                         selection: BackupImportSelection = BackupImportSelection(accountIds: [], conflictChoices: [:], dataItems: []),
                         paused: ((BackupProgressUiState?) -> Void)? = nil) -> BackupImportResultViewModel {
        let preview = preview ?? BackupPreview(
            payload: BackupPayload(createdAt: Date(timeIntervalSince1970: 1_797_000_000), appVersion: "3.1.0",
                                   passwordProtected: false, sections: BackupSections()),
            accounts: [],
            hiddenAccountCount: 0
        )
        var holder: BackupImportResultViewModel?
        let sut = BackupImportResultViewModel(
            preview: preview,
            selection: selection,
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
            notificationCenter: center,
            stepPause: paused == nil ? 0 : 0.5,
            sleep: { _ in paused?(holder?.uiState.progress) },
            onImported: { [weak self] in self?.importedReports.append($0) }
        )
        holder = sut
        return sut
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

    /// Regression: the result screen stayed blank forever. With no progress
    /// before `start()`, the `.importing` body was empty, so SwiftUI never ran
    /// the `.task` that calls `start()` and nothing was imported.
    func testTheFirstStateAlreadyShowsTheImportProgress() async throws {
        let (preview, selection) = progressFixture()
        let sut = makeSUT(preview: preview, selection: selection)

        XCTAssertEqual(sut.uiState.phase, .importing)
        let progress = try XCTUnwrap(sut.uiState.progress, "the first frame is the progress screen, never an empty view")
        XCTAssertEqual(progress.steps.first?.id, BackupImportStep.preparing.rawValue)
        XCTAssertEqual(progress.activeStep?.id, BackupImportStep.preparing.rawValue)
        XCTAssertTrue(progress.steps.dropFirst().allSatisfy { $0.state == .pending })
        XCTAssertEqual(restorer.calls, 0, "nothing runs before start()")

        await sut.start()
        await sut.start()

        XCTAssertEqual(restorer.calls, 1, "start() still runs the restore once")
        XCTAssertEqual(sut.uiState.phase, .done)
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
        var report = BackupImportReport()
        report.hasPendingPush = true
        restorer.report = report
        reconnector.outcome = .waitingForIdentity
        let sut = makeSUT()
        await sut.start()
        XCTAssertTrue(sut.uiState.showsAllowNotifications)
        XCTAssertEqual(sut.uiState.push, .waitingForPermission)

        reconnector.outcome = .reconnected(remaining: 0)
        await sut.allowNotifications()

        XCTAssertFalse(sut.uiState.showsAllowNotifications)
        XCTAssertEqual(reconnector.reconnectCalls, 2)
        XCTAssertEqual(sut.uiState.push, .on)
    }

    // MARK: - Progress

    private func entry(_ model: AccountModel) -> BackupPreviewAccount {
        BackupPreviewAccount(
            entry: BackupAccountDTO(account: BackupAccountModelDTO(model), credentials: ["issuerID": "i", "privateKeyID": "K", "privateKey": "PEM"],
                                    needsSignIn: false),
            existingAccount: nil, isUnusable: false
        )
    }

    /// A file with two accounts, projects, Home and push; the selection takes
    /// both accounts, projects and push (not the Home).
    private func progressFixture() -> (BackupPreview, BackupImportSelection) {
        let fabrikam = AccountModel(id: "acc-fab", name: "Fabrikam", providerType: .apple)
        let sections = BackupSections(
            projects: BackupProjectsDTO(groups: [], projects: [], icons: [:]),
            home: BackupHomeDTO(nowLayout: nil, widgetConfigurations: [], collapsedAccountGroupIds: []),
            push: BackupPushDTO(alertCategories: ["star": true])
        )
        let preview = BackupPreview(
            payload: BackupPayload(createdAt: Date(timeIntervalSince1970: 1_797_000_000), appVersion: "3.1.0", passwordProtected: false, sections: sections),
            accounts: [entry(northwind), entry(fabrikam)],
            hiddenAccountCount: 0
        )
        return (preview, BackupImportSelection(accountIds: [northwind.id, fabrikam.id], dataItems: [.projects, .push]))
    }

    func testTheProgressStepsFollowTheSelectionAndTheRestorer() async throws {
        let (preview, selection) = progressFixture()
        let fabrikam = preview.accounts[1].account
        let importedNorthwind = BackupImportedAccount(fileId: northwind.id, name: northwind.name, provider: .apple, outcome: .imported,
                                                      account: northwind, needsSignIn: false, choice: nil)
        let failedFabrikam = BackupImportedAccount(fileId: "acc-fab", name: fabrikam.name, provider: .apple, outcome: .failed(.invalidCredentials),
                                                   account: nil, needsSignIn: false, choice: nil)
        restorer.events = [.started(.preparing), .finished(.preparing, succeeded: true), .started(.accounts),
                           .accountStarted(fileId: northwind.id), .accountFinished(importedNorthwind),
                           .accountStarted(fileId: "acc-fab"), .accountFinished(failedFabrikam),
                           .finished(.accounts, succeeded: false),
                           .started(.projects), .finished(.projects, succeeded: true), .started(.push), .finished(.push, succeeded: true)]
        var report = BackupImportReport()
        report.accounts = [importedNorthwind, failedFabrikam]
        report.sections = [BackupImportedSection(item: .projects, outcome: .imported), BackupImportedSection(item: .push, outcome: .imported)]
        report.hasPendingPush = true
        restorer.report = report
        reconnector.outcome = .waitingForSubscription
        var snapshots: [BackupProgressUiState] = []
        let sut = makeSUT(preview: preview, selection: selection) { if let state = $0 { snapshots.append(state) } }

        await sut.start()

        let first = try XCTUnwrap(snapshots.first)
        XCTAssertEqual(first.kind, .import)
        XCTAssertEqual(first.steps.map(\.id), ["preparing", "accounts", "projects", "push", "finishing"], "no Home: not selected")
        XCTAssertEqual(first.accounts.map(\.id), [northwind.id, "acc-fab"])
        XCTAssertTrue(first.subtitle.hasSuffix(BackupProgressCopy.itemCount(4)))

        // After the first account: running step, eyebrow and its row.
        let afterFirst = snapshots[1]
        XCTAssertEqual(afterFirst.eyebrow, BackupProgressCopy.importAccountsEyebrow(1, of: 2))
        XCTAssertEqual(afterFirst.accounts.first?.status, .imported)
        XCTAssertEqual(afterFirst.accounts.last?.status, .waiting)
        XCTAssertEqual(afterFirst.step("accounts")?.detail, BackupProgressCopy.importingAccount(1, of: 2))
        XCTAssertEqual(afterFirst.progress, (1 + 0.5) / 5, accuracy: 0.001)

        // A failing account never stops the import: warning, then the rest.
        let afterAccounts = snapshots[3]
        XCTAssertEqual(afterAccounts.step("accounts")?.state, .warning)
        XCTAssertEqual(afterAccounts.step("accounts")?.detail, BackupProgressCopy.notImported("Fabrikam", failure: .invalidCredentials))
        XCTAssertEqual(afterAccounts.accounts.last?.status, .failed(.invalidCredentials))
        XCTAssertEqual(afterAccounts.eyebrow, BackupProgressCopy.eyebrow)

        // Push: the reconnector's state, while "Updating StackConnect" runs.
        let last = try XCTUnwrap(snapshots.last)
        XCTAssertEqual(last.step("push")?.state, .warning)
        XCTAssertEqual(last.step("push")?.detail, BackupProgressCopy.pushDetail(.waitingForSubscription))
        XCTAssertEqual(last.step("finishing")?.state, .done)
        XCTAssertEqual(last.progress, 1)

        XCTAssertEqual(sut.uiState.phase, .done, "hands off to the result")
        XCTAssertNil(sut.uiState.progress)
        XCTAssertEqual(sut.uiState.push, .waitingForSubscription)
    }

    func testPushStepIsDoneWhenTheAlertsAreBack() async throws {
        let (preview, selection) = progressFixture()
        restorer.events = [.started(.push), .finished(.push, succeeded: true)]
        var report = BackupImportReport()
        report.hasPendingPush = true
        restorer.report = report
        reconnector.outcome = .reconnected(remaining: 0)
        var snapshots: [BackupProgressUiState] = []
        let sut = makeSUT(preview: preview, selection: selection) { if let state = $0 { snapshots.append(state) } }

        await sut.start()

        XCTAssertEqual(snapshots.last?.step("push")?.state, .done)
        XCTAssertEqual(snapshots.last?.step("push")?.detail, BackupProgressCopy.pushDetail(.on))
    }

    func testASectionThatFailedEndsAsWarning() async throws {
        let (preview, selection) = progressFixture()
        restorer.events = [.started(.projects), .finished(.projects, succeeded: false)]
        var snapshots: [BackupProgressUiState] = []
        let sut = makeSUT(preview: preview, selection: selection) { if let state = $0 { snapshots.append(state) } }

        await sut.start()

        XCTAssertEqual(snapshots.first?.step("projects")?.state, .warning)
        XCTAssertEqual(snapshots.first?.step("projects")?.detail, BackupProgressCopy.sectionFailed)
    }

    func testOneAccountHasNoAccountsCard() async {
        let (preview, _) = progressFixture()
        var snapshots: [BackupProgressUiState] = []
        let sut = makeSUT(preview: preview, selection: BackupImportSelection(accountIds: [northwind.id])) { if let state = $0 { snapshots.append(state) } }

        await sut.start()

        XCTAssertEqual(snapshots.first?.accounts, [])
        XCTAssertEqual(snapshots.first?.steps.map(\.id), ["preparing", "accounts", "finishing"])
    }

    func testAStoppedImportLeavesTheProgressForTheStoppedScreen() async {
        let (preview, selection) = progressFixture()
        var report = BackupImportReport()
        report.stoppedWithoutChanges = true
        restorer.report = report
        let sut = makeSUT(preview: preview, selection: selection)

        await sut.start()

        XCTAssertEqual(sut.uiState.phase, .stopped)
        XCTAssertNil(sut.uiState.progress)
    }

    func testAccountStatusesOfTheCard() {
        XCTAssertEqual(BackupImportResultViewModel.status(of: account(northwind, .imported)), .imported)
        XCTAssertEqual(BackupImportResultViewModel.status(of: account(northwind, .imported, choice: .replace)), .replaced)
        XCTAssertEqual(BackupImportResultViewModel.status(of: account(personal, .imported, needsSignIn: true)), .importedSignIn)
        XCTAssertEqual(BackupImportResultViewModel.status(of: account(northwind, .skipped)), .skipped)
        XCTAssertEqual(BackupImportResultViewModel.status(of: account(northwind, .failed(.storage))), .failed(.storage))
    }

    // MARK: - Push

    func testNoPushRowWithoutRestoredPushSettings() async {
        let sut = makeSUT()
        await sut.start()
        XCTAssertNil(sut.uiState.push)
        XCTAssertEqual(reconnector.reconnectCalls, 0)
    }

    func testThePushRowFollowsTheReconnector() {
        XCTAssertEqual(BackupPushRestoreState(.nothingPending), .on)
        XCTAssertEqual(BackupPushRestoreState(.reconnected(remaining: 0)), .on)
        XCTAssertEqual(BackupPushRestoreState(.reconnected(remaining: 2)), .waitingForSync)
        XCTAssertEqual(BackupPushRestoreState(.waitingForIdentity), .waitingForPermission)
        XCTAssertEqual(BackupPushRestoreState(.waitingForSubscription), .waitingForSubscription)
        XCTAssertEqual(BackupPushRestoreState(.waitingForService), .waitingForService)
    }

    func testRestoringPurchasesSendsWhatWaitedForTheSubscription() async {
        var report = BackupImportReport()
        report.hasPendingPush = true
        restorer.report = report
        reconnector.outcome = .waitingForSubscription
        let sut = makeSUT()
        await sut.start()
        XCTAssertEqual(sut.uiState.push, .waitingForSubscription)

        reconnector.outcome = .reconnected(remaining: 0)
        purchasing.restoreOutcome = .restored(PushEntitlement(plan: .yearly, source: .purchase))
        await sut.restorePurchases()

        XCTAssertEqual(sut.uiState.push, .on)
    }

    func testItemsWaitingForTheFirstSyncAreTriedAgainAfterIt() async {
        var report = BackupImportReport()
        report.hasPendingPush = true
        report.accounts = [account(northwind, .imported)]
        restorer.report = report
        reconnector.outcome = .reconnected(remaining: 1)
        let sut = makeSUT()

        await sut.start()

        XCTAssertEqual(reconnector.reconnectCalls, 2, "once after the restore, once after the first sync")
        XCTAssertEqual(sut.uiState.push, .waitingForSync)
    }

    func testARegistrationWhileTheScreenShowsUpdatesThePushRow() async {
        var report = BackupImportReport()
        report.hasPendingPush = true
        restorer.report = report
        reconnector.outcome = .waitingForIdentity
        let center = NotificationCenter()
        let sut = makeSUT(center: center)
        await sut.start()

        reconnector.outcome = .reconnected(remaining: 0)
        center.post(name: .pushRelayDeviceRegistered, object: nil)
        for _ in 0..<20 where sut.uiState.push != .on { await Task.yield(); try? await Task.sleep(for: .milliseconds(10)) }

        XCTAssertEqual(sut.uiState.push, .on)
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
    /// Reported before the report, in order.
    var events: [BackupRestoreEvent] = []
    private(set) var calls = 0

    func restore(_ preview: BackupPreview, selection: BackupImportSelection,
                 progress: BackupRestoreProgressHandler?) async -> BackupImportReport {
        calls += 1
        for event in events { progress?(event) }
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
