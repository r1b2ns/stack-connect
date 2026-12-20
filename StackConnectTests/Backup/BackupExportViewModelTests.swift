import XCTest
import StackProtocols
@testable import StackConnect

@MainActor
final class BackupExportViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var credentials: StubCredentialsReader!
    private var exporter: StubBackupExporter!
    private var lastExport: InMemoryLastExportStore!
    private var analytics: MockAnalyticsTracker!
    private var removedFiles: [URL] = []
    private var sut: BackupExportViewModel!

    private let now = Date(timeIntervalSince1970: 1_797_000_000)
    private let fileURL = URL(fileURLWithPath: "/tmp/StackConnect-2026-12-11.scbackup")

    // Fictional accounts.
    private let northwind = AccountModel(id: "acc-northwind", name: "Northwind", providerType: .apple, role: .developer)
    private let contoso = AccountModel(id: "acc-contoso", name: "Contoso Play", providerType: .googlePlay)
    private let fabrikam = AccountModel(id: "acc-fabrikam", name: "Fabrikam", providerType: .firebase)

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        for account in [northwind, contoso, fabrikam] {
            try await storage.save(account, id: account.id)
        }
        credentials = StubCredentialsReader()
        exporter = StubBackupExporter(result: BackupExportResult(
            fileURL: fileURL,
            summary: BackupExportSummary(exportedAccountIds: ["acc-northwind", "acc-contoso", "acc-fabrikam"]),
            byteCount: 2_048
        ))
        lastExport = InMemoryLastExportStore()
        analytics = MockAnalyticsTracker()
        removedFiles = []
        sut = BackupExportViewModel(
            storage: storage,
            credentialsReader: credentials,
            exporter: exporter,
            lastExportStore: lastExport,
            analytics: analytics,
            passwordGenerator: { "Generated-Strong-Pass-0042" },
            removeFile: { [unowned self] in self.removedFiles.append($0) },
            now: { [now] in now }
        )
        await sut.load()
    }

    override func tearDown() async throws {
        sut = nil
        analytics = nil
        lastExport = nil
        exporter = nil
        credentials = nil
        storage = nil
        try await super.tearDown()
    }

    private func setPassword(_ password: String, confirm: String? = nil) {
        sut.uiState.password = password
        sut.uiState.confirmPassword = confirm ?? password
    }

    private func exportActions() -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.action && $0.parameters[AnalyticsParameterKey.actionName] == .string(AnalyticsAction.exportBackup.rawValue)
        }
    }

    // MARK: - Defaults and selection

    func testEveryAccountAndAllDataButTheAuthenticatorAreSelectedByDefault() {
        XCTAssertEqual(sut.uiState.phase, .form)
        XCTAssertEqual(sut.uiState.accounts.map(\.account.name), ["Contoso Play", "Fabrikam", "Northwind"], "sorted by name")
        XCTAssertTrue(sut.uiState.allAccountsSelected)
        XCTAssertEqual(sut.uiState.selectedData, Set(BackupExportDataItem.allCases).subtracting([.authenticator]))
        XCTAssertEqual(sut.uiState.itemCount, 3 + 5)
        XCTAssertTrue(sut.uiState.protectWithPassword, "password ON by default")
    }

    func testTheAccountSubtitleNamesTheStoreTheConnectionAndTheRole() throws {
        let row = try XCTUnwrap(sut.uiState.accounts.first { $0.id == northwind.id })
        XCTAssertEqual(row.subtitle, "\(ProviderType.apple.displayName) · \(northwind.connection.title) · \(AccountRole.developer.displayName)")
    }

    func testTogglingAndSelectAllUpdateTheCounts() {
        sut.toggleAccount(id: northwind.id)
        XCTAssertEqual(sut.uiState.selectedAccountCount, 2)
        XCTAssertFalse(sut.uiState.allAccountsSelected)

        sut.deselectAllAccounts()
        XCTAssertEqual(sut.uiState.selectedAccountCount, 0)

        sut.selectAllAccounts()
        XCTAssertEqual(sut.uiState.selectedAccountCount, 3)
        XCTAssertEqual(analytics.taps(of: .selectNone).count, 1)
        XCTAssertEqual(analytics.taps(of: .selectAll).count, 1)

        sut.toggleDataItem(.authenticator)
        sut.toggleDataItem(.home)
        XCTAssertTrue(sut.uiState.selectedData.contains(.authenticator))
        XCTAssertFalse(sut.uiState.selectedData.contains(.home))
    }

    func testNothingSelectedDisablesExport() {
        setPassword("Northwind-Backup-2026")
        sut.deselectAllAccounts()
        BackupExportDataItem.allCases.filter(sut.uiState.selectedData.contains).forEach(sut.toggleDataItem)

        XCTAssertEqual(sut.uiState.itemCount, 0)
        XCTAssertFalse(sut.uiState.canExport)
    }

    // MARK: - Password

    func testAnEmptyOrMismatchedPasswordDisablesExport() {
        XCTAssertFalse(sut.uiState.canExport, "empty while protection is on")

        setPassword("Northwind-Backup-2026", confirm: "Northwind-Backup-2025")
        XCTAssertTrue(sut.uiState.passwordsMismatch)
        XCTAssertFalse(sut.uiState.canExport)

        setPassword("Northwind-Backup-2026")
        XCTAssertFalse(sut.uiState.passwordsMismatch)
        XCTAssertTrue(sut.uiState.canExport)
    }

    func testNoMismatchIsShownBeforeTheConfirmationIsTyped() {
        sut.uiState.password = "Northwind"
        XCTAssertFalse(sut.uiState.passwordsMismatch)
    }

    func testTurningProtectionOffNeedsNoPassword() {
        sut.setPasswordProtection(false)

        XCTAssertTrue(sut.uiState.canExport)
        XCTAssertEqual(analytics.taps(of: .toggleBackupPassword).first?.parameters[AnalyticsParameterKey.enabled], .bool(false))
    }

    func testStrengthFollowsThePassword() {
        XCTAssertEqual(sut.uiState.passwordStrength, .empty)
        sut.uiState.password = "abc"
        XCTAssertEqual(sut.uiState.passwordStrength, .weak)
        sut.uiState.password = "northwind2026"
        XCTAssertEqual(sut.uiState.passwordStrength, .fair)
        sut.uiState.password = "Northwind-Backup-2026!"
        XCTAssertEqual(sut.uiState.passwordStrength, .strong)
    }

    func testGenerateFillsBothFieldsAndShowsThePassword() {
        sut.generatePassword()

        XCTAssertEqual(sut.uiState.password, "Generated-Strong-Pass-0042")
        XCTAssertEqual(sut.uiState.confirmPassword, "Generated-Strong-Pass-0042")
        XCTAssertEqual(sut.uiState.generatedPassword, "Generated-Strong-Pass-0042")
        XCTAssertTrue(sut.uiState.canExport)
        XCTAssertEqual(analytics.taps(of: .generatePassword).count, 1)

        sut.didCopyPassword()
        XCTAssertEqual(analytics.taps(of: .copyPassword).count, 1)
    }

    // MARK: - Export

    func testExportBuildsTheSelectionAndPresentsTheShareSheet() async throws {
        setPassword("Northwind-Backup-2026")
        sut.toggleAccount(id: fabrikam.id)

        await sut.export()

        let request = try XCTUnwrap(exporter.requests.first)
        XCTAssertEqual(request.password, "Northwind-Backup-2026")
        XCTAssertEqual(request.selection.accountIds, [northwind.id, contoso.id])
        XCTAssertEqual(request.selection.sections, [.accounts, .projects, .home, .annotations, .codeRepositories, .push, .preferences])
        guard case .done(let done) = sut.uiState.phase else { return XCTFail("\(sut.uiState.phase)") }
        XCTAssertEqual(done.fileName, "StackConnect-2026-12-11.scbackup")
        XCTAssertEqual(done.accountCount, 3)
        XCTAssertTrue(done.isPasswordProtected)
        XCTAssertEqual(done.dataItems, [.projects, .home, .favorites, .push, .preferences])
        XCTAssertEqual(sut.uiState.shareRequest?.fileURL, fileURL)
        XCTAssertEqual(sut.uiState.shareState, .sharing)
    }

    func testWithoutPasswordTheRequestHasNone() async throws {
        sut.setPasswordProtection(false)
        sut.uiState.password = "ignored"

        await sut.export()

        XCTAssertNil(try XCTUnwrap(exporter.requests.first).password)
        guard case .done(let done) = sut.uiState.phase else { return XCTFail() }
        XCTAssertFalse(done.isPasswordProtected)
    }

    func testNoAccountSelectedLeavesTheAccountsSectionOut() async throws {
        sut.setPasswordProtection(false)
        sut.deselectAllAccounts()

        await sut.export()

        let request = try XCTUnwrap(exporter.requests.first)
        XCTAssertNil(request.selection.accountIds)
        XCTAssertFalse(request.selection.sections.contains(.accounts))
    }

    func testASuccessIsTrackedWithoutNamesOrIds() async throws {
        setPassword("Northwind-Backup-2026")

        await sut.export()

        let event = try XCTUnwrap(exportActions().first)
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.password], .string("yes"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.sections], .string("accounts,projects,home,annotations,push,codeRepositories,preferences"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.accountsBucket], .string("2_5"))
        XCTAssertEqual(event.parameters[AnalyticsParameterKey.screenName], .string("backup_export"))
        let values = event.parameters.values.map { "\($0)" }.joined()
        XCTAssertFalse(values.contains("Northwind"))
        XCTAssertFalse(values.contains("acc-"))
        XCTAssertEqual(analytics.taps(of: .export).count, 1)
    }

    // MARK: - Missing credentials

    func testAccountsWithoutCredentialsAskFirst() async {
        credentials.missingIds = [fabrikam.id]
        sut.setPasswordProtection(false)

        await sut.export()

        XCTAssertEqual(sut.uiState.alert, .missingCredentials([fabrikam]))
        XCTAssertTrue(exporter.requests.isEmpty, "nothing written before the choice")
        XCTAssertEqual(sut.uiState.phase, .form)
    }

    func testExportWithoutThemLeavesThoseAccountsOut() async throws {
        credentials.missingIds = [fabrikam.id]
        sut.setPasswordProtection(false)
        await sut.export()

        await sut.exportWithoutMissingAccounts()

        XCTAssertNil(sut.uiState.alert)
        XCTAssertEqual(try XCTUnwrap(exporter.requests.first).selection.accountIds, [northwind.id, contoso.id])
        XCTAssertEqual(analytics.taps(of: .exportWithoutMissing).count, 1)
    }

    /// Regression: SwiftUI clears the alert through its `isPresented` binding
    /// before the async "Export Without Them" action runs, so the export must
    /// not depend on the alert still being set.
    func testExportWithoutThemStillExportsAfterTheAlertWasDismissed() async throws {
        credentials.missingIds = [fabrikam.id]
        sut.setPasswordProtection(false)
        await sut.export()

        sut.dismissAlert()
        await sut.exportWithoutMissingAccounts()

        XCTAssertEqual(try XCTUnwrap(exporter.requests.first).selection.accountIds, [northwind.id, contoso.id])
        XCTAssertEqual(analytics.taps(of: .exportWithoutMissing).count, 1)
    }

    func testReconnectReturnsTheAccountAndTracksACancel() async throws {
        credentials.missingIds = [fabrikam.id]
        sut.setPasswordProtection(false)
        await sut.export()

        let account = sut.reconnectMissingAccount()

        XCTAssertEqual(account, fabrikam)
        XCTAssertNil(sut.uiState.alert)
        XCTAssertEqual(try XCTUnwrap(exportActions().first).parameters[AnalyticsParameterKey.result], .string("cancelled"))
        XCTAssertTrue(exporter.requests.isEmpty)
    }

    func testCancelClosesTheAlertAndTracksACancel() async throws {
        credentials.missingIds = [fabrikam.id]
        sut.setPasswordProtection(false)
        await sut.export()

        sut.cancelMissingCredentials()

        XCTAssertNil(sut.uiState.alert)
        XCTAssertEqual(try XCTUnwrap(exportActions().first).parameters[AnalyticsParameterKey.result], .string("cancelled"))
    }

    // MARK: - Failure

    func testAWriteFailureShowsTheAlertAndTryAgainExportsAgain() async throws {
        exporter.error = BackupExportError.writeFailed
        sut.setPasswordProtection(false)

        await sut.export()

        XCTAssertEqual(sut.uiState.alert, .writeFailed)
        XCTAssertEqual(sut.uiState.phase, .form)
        let failure = try XCTUnwrap(exportActions().first)
        XCTAssertEqual(failure.parameters[AnalyticsParameterKey.result], .string("failure"))
        XCTAssertEqual(failure.parameters[AnalyticsParameterKey.errorCategory], .string("storage"))
        XCTAssertEqual(failure.parameters[AnalyticsParameterKey.password], .string("no"))

        exporter.error = nil
        await sut.retryExport()

        XCTAssertEqual(exporter.requests.count, 2)
        guard case .done = sut.uiState.phase else { return XCTFail("\(sut.uiState.phase)") }
        XCTAssertEqual(analytics.taps(of: .tryAgain).count, 1)
    }

    func testErrorCategories() {
        XCTAssertEqual(BackupExportViewModel.errorCategory(for: BackupExportError.readFailed), .storage)
        XCTAssertEqual(BackupExportViewModel.errorCategory(for: BackupExportError.encryptionFailed), .unknown)
        XCTAssertEqual(BackupExportViewModel.errorCategory(for: CocoaError(.fileWriteNoPermission)), .unknown)
    }

    // MARK: - Share

    func testACompletedShareRecordsTheDateAndDeletesTheFile() async {
        sut.setPasswordProtection(false)
        await sut.export()

        sut.shareFinished(completed: true)

        XCTAssertEqual(lastExport.lastExportAt, now)
        XCTAssertEqual(sut.uiState.shareState, .saved)
        XCTAssertNil(sut.uiState.shareRequest)
        XCTAssertEqual(removedFiles, [fileURL])
    }

    func testAShareClosedWithoutSavingKeepsTheFileForShareAgain() async {
        sut.setPasswordProtection(false)
        await sut.export()

        sut.shareFinished(completed: false)

        XCTAssertNil(lastExport.lastExportAt)
        XCTAssertEqual(sut.uiState.shareState, .notSaved)
        XCTAssertTrue(removedFiles.isEmpty)

        sut.shareAgain()
        XCTAssertEqual(sut.uiState.shareRequest?.fileURL, fileURL)
        XCTAssertEqual(sut.uiState.shareState, .sharing)
        XCTAssertEqual(analytics.taps(of: .share).count, 1)

        sut.finish()
        XCTAssertEqual(removedFiles, [fileURL])
        XCTAssertEqual(analytics.taps(of: .done).count, 1)
    }

    func testLeavingTheScreenDeletesAFileStillThereOnce() async {
        sut.setPasswordProtection(false)
        await sut.export()

        sut.discardFile()
        sut.discardFile()

        XCTAssertEqual(removedFiles, [fileURL])
    }
}

// MARK: - Test doubles

@MainActor
private final class StubCredentialsReader: BackupCredentialsReading {
    var missingIds: Set<String> = []

    func credentials(for account: AccountModel) -> BackupCredentials {
        missingIds.contains(account.id) ? .missing : .credentials(["fake": "value"])
    }
}

@MainActor
private final class StubBackupExporter: BackupExporting {
    let result: BackupExportResult
    var error: Error?
    private(set) var requests: [BackupExportRequest] = []

    init(result: BackupExportResult) {
        self.result = result
    }

    func export(_ request: BackupExportRequest) async throws -> BackupExportResult {
        requests.append(request)
        if let error { throw error }
        return result
    }
}

@MainActor
private final class InMemoryLastExportStore: BackupLastExportStoring {
    private(set) var lastExportAt: Date?

    func recordExport(at date: Date) {
        lastExportAt = date
    }
}
