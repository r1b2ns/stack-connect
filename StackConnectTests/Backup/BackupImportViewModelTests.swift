import XCTest
import StackProtocols
@testable import StackConnect

/// Backup import · choose file, password and file errors.
@MainActor
final class BackupImportViewModelTests: XCTestCase {

    private var reader: StubBackupReader!
    private var analytics: MockAnalyticsTracker!
    private var removed: [URL] = []
    private var sut: BackupImportViewModel!

    private let fileURL = URL(fileURLWithPath: "/tmp/StackConnect-2026-12-20.scbackup")
    private let preview = BackupPreview(
        payload: BackupPayload(createdAt: Date(timeIntervalSince1970: 1_797_000_000), appVersion: "3.1.0", passwordProtected: true, sections: BackupSections()),
        accounts: [],
        hiddenAccountCount: 0
    )

    override func setUp() async throws {
        try await super.setUp()
        reader = StubBackupReader()
        analytics = MockAnalyticsTracker()
        removed = []
        makeSUT(source: .settings)
    }

    override func tearDown() async throws {
        sut = nil
        reader = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(source: BackupImportSource) {
        sut = BackupImportViewModel(source: source, reader: reader, analytics: analytics) { [weak self] in self?.removed.append($0) }
    }

    private func importActions() -> [AnalyticsEvent] {
        actions(.importBackup)
    }

    private func actions(_ action: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter {
            $0.name == AnalyticsEventName.action && $0.parameters[AnalyticsParameterKey.actionName] == .string(action.rawValue)
        }
    }

    // MARK: - Opening

    func testAFileWithoutPasswordOpensStraightToThePreview() async {
        reader.results = [.success(preview)]

        let opened = await sut.filePicked(fileURL)

        XCTAssertEqual(opened, preview)
        XCTAssertEqual(reader.passwords, [""])
        XCTAssertEqual(sut.uiState.phase, .pick)
        let event = importActions().last
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.source], .string("settings"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.password], .string("no"))
        XCTAssertEqual(actions(.pickBackupFile).first?.parameters[AnalyticsParameterKey.result], .string("success"))
    }

    func testAProtectedFileAsksForThePasswordWithoutAFailure() async {
        reader.results = [.failure(.passwordRequired)]

        let opened = await sut.filePicked(fileURL)

        XCTAssertNil(opened)
        XCTAssertEqual(sut.uiState.phase, .password)
        XCTAssertEqual(sut.uiState.fileName, "StackConnect-2026-12-20.scbackup")
        XCTAssertFalse(sut.uiState.canOpen, "no password typed yet")
        XCTAssertTrue(importActions().isEmpty, "asking for the password is not a failure")
    }

    func testAWrongPasswordShowsTheInlineErrorThenTheRightOneOpens() async {
        reader.results = [.failure(.passwordRequired), .failure(.wrongPassword), .success(preview)]
        _ = await sut.filePicked(fileURL)

        sut.uiState.password = "nope"
        let first = await sut.openWithPassword()
        XCTAssertNil(first)
        XCTAssertTrue(sut.uiState.showsWrongPassword)
        XCTAssertEqual(sut.uiState.phase, .password)
        XCTAssertEqual(importActions().last?.parameters[AnalyticsParameterKey.errorCategory], .string("wrong_password"))
        XCTAssertEqual(importActions().last?.parameters[AnalyticsParameterKey.password], .string("yes"))

        sut.uiState.password = "Northwind-Backup-2026"
        let second = await sut.openWithPassword()
        XCTAssertEqual(second, preview)
        XCTAssertFalse(sut.uiState.showsWrongPassword)
        XCTAssertEqual(sut.uiState.password, "", "the password is not kept")
        XCTAssertEqual(reader.passwords, ["", "nope", "Northwind-Backup-2026"])
    }

    func testCancelOnThePasswordGoesBackToChooseFile() async {
        reader.results = [.failure(.passwordRequired)]
        _ = await sut.filePicked(fileURL)

        sut.cancelPassword()

        XCTAssertEqual(sut.uiState.phase, .pick)
        XCTAssertNil(sut.uiState.fileName)
        XCTAssertEqual(importActions().last?.parameters[AnalyticsParameterKey.result], .string("cancelled"))
    }

    func testForgotPasswordThenAnotherFileOpensThePicker() async {
        reader.results = [.failure(.passwordRequired)]
        _ = await sut.filePicked(fileURL)

        sut.forgotPassword()
        XCTAssertTrue(sut.uiState.showsForgotPassword)
        sut.anotherFile()

        XCTAssertFalse(sut.uiState.showsForgotPassword)
        XCTAssertTrue(sut.uiState.showsFilePicker)
        XCTAssertEqual(sut.uiState.phase, .pick)
    }

    func testConnectManuallyClosesTheSheet() {
        sut.forgotPassword()
        sut.connectAccountsManually()
        XCTAssertFalse(sut.uiState.showsForgotPassword)
    }

    // MARK: - Errors

    func testAnAccountExportOffersTheAccountImport() async {
        let copy = URL(fileURLWithPath: "/tmp/import-1.scexport")
        reader.loadError = .accountExport(fileURL: copy)

        _ = await sut.filePicked(fileURL)

        XCTAssertEqual(sut.uiState.alert, .notABackup(fileURL: copy))
        XCTAssertEqual(sut.importAccountFile(), copy)
        XCTAssertNil(sut.uiState.alert)
        XCTAssertTrue(removed.isEmpty, "the wizard reads the copy")
        XCTAssertEqual(importActions().last?.parameters[AnalyticsParameterKey.errorCategory], .string("invalid_file"))
    }

    func testDismissingTheAccountExportAlertDeletesTheCopy() async {
        let copy = URL(fileURLWithPath: "/tmp/import-2.scexport")
        reader.loadError = .accountExport(fileURL: copy)
        _ = await sut.filePicked(fileURL)

        sut.dismissAlert()

        XCTAssertEqual(removed, [copy])
    }

    func testAnUnreadableFileOffersAnotherFile() async {
        reader.results = [.failure(.unreadable)]
        _ = await sut.filePicked(fileURL)

        XCTAssertEqual(sut.uiState.alert, .unreadable)
        sut.anotherFile()
        XCTAssertTrue(sut.uiState.showsFilePicker)
    }

    func testANewerFileAsksForAnUpdate() async {
        reader.results = [.failure(.newerSchema(2))]
        _ = await sut.filePicked(fileURL)

        XCTAssertEqual(sut.uiState.alert, .newerSchema)
        XCTAssertEqual(importActions().last?.parameters[AnalyticsParameterKey.errorCategory], .string("unsupported_version"))
        sut.openAppStore()
        XCTAssertNil(sut.uiState.alert)
    }

    func testThePickerCancelledOrFailedIsTracked() {
        sut.filePickerCancelled()
        sut.filePickerFailed()

        XCTAssertEqual(actions(.pickBackupFile).map { $0.parameters[AnalyticsParameterKey.result] }, [.string("cancelled"), .string("failure")])
        XCTAssertEqual(sut.uiState.alert, .unreadable)
    }

    // MARK: - Incoming files

    func testAnIncomingFileOpensOnceWithItsSource() async {
        makeSUT(source: .openFile)
        reader.results = [.success(preview), .success(preview)]

        let first = await sut.openIncomingFile(fileURL)
        let second = await sut.openIncomingFile(fileURL)

        XCTAssertEqual(first, preview)
        XCTAssertNil(second)
        XCTAssertEqual(importActions().count, 1)
        XCTAssertEqual(importActions().first?.parameters[AnalyticsParameterKey.source], .string("open_file"))
    }

    func testNoEventCarriesTheFileName() async {
        reader.results = [.failure(.passwordRequired), .failure(.wrongPassword)]
        _ = await sut.filePicked(fileURL)
        sut.uiState.password = "x"
        _ = await sut.openWithPassword()

        for event in analytics.trackedEvents {
            XCTAssertFalse(event.parameters.values.contains(.string("StackConnect-2026-12-20.scbackup")))
        }
    }
}

// MARK: - Stub

@MainActor
final class StubBackupReader: BackupReading {
    var loadError: BackupReadError?
    var results: [Result<BackupPreview, BackupReadError>] = []
    private(set) var passwords: [String] = []

    func load(from url: URL) throws -> BackupFile {
        if let loadError { throw loadError }
        return BackupFile(data: Data("backup".utf8), fileName: url.lastPathComponent)
    }

    func open(_ file: BackupFile, password: String) async throws -> BackupPreview {
        passwords.append(password)
        guard !results.isEmpty else { throw BackupReadError.unreadable }
        return try results.removeFirst().get()
    }
}
