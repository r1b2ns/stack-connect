import XCTest
@testable import StackConnect

@MainActor
final class BackupExporterTests: XCTestCase {

    private var directory: URL!
    private var builder: StubSnapshotBuilder!

    private let date = Date(timeIntervalSince1970: 1_797_000_000)

    override func setUp() async throws {
        try await super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("BackupExporterTests-\(UUID().uuidString)")
        builder = StubSnapshotBuilder(snapshot: BackupSnapshot(
            payload: BackupPayload(createdAt: date, appVersion: "3.1.0", passwordProtected: false,
                                   sections: BackupSections(preferences: BackupPreferencesDTO(analyticsEnabled: true))),
            summary: BackupExportSummary(exportedAccountIds: ["acc-northwind"])
        ))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        builder = nil
        directory = nil
        try await super.tearDown()
    }

    private func makeSUT(encrypt: (@Sendable (String, String) throws -> Data)? = nil) -> BackupExporter {
        if let encrypt {
            return BackupExporter(snapshotBuilder: builder, directory: directory, now: { [date] in date }, encrypt: encrypt)
        }
        return BackupExporter(snapshotBuilder: builder, directory: directory, now: { [date] in date })
    }

    private func readPayload(_ url: URL, password: String) throws -> BackupPayload {
        let json = try AccountCrypto.decrypt(data: Data(contentsOf: url), password: password, logsPayload: false)
        return try BackupPayload.decode(from: Data(json.utf8))
    }

    func testWithoutAPasswordTheFileOpensWithAnEmptyPassword() async throws {
        let result = try await makeSUT().export(BackupExportRequest(selection: .everything, password: nil))

        XCTAssertEqual(builder.passwordProtectedValues, [false])
        XCTAssertEqual(try readPayload(result.fileURL, password: ""), builder.snapshot.payload)
        XCTAssertEqual(result.summary.exportedAccountIds, ["acc-northwind"])
        XCTAssertEqual(result.byteCount, try Data(contentsOf: result.fileURL).count)
    }

    func testAnEmptyPasswordCountsAsNone() async throws {
        let result = try await makeSUT().export(BackupExportRequest(selection: .everything, password: ""))

        XCTAssertEqual(builder.passwordProtectedValues, [false])
        XCTAssertNoThrow(try readPayload(result.fileURL, password: ""))
    }

    func testWithAPasswordTheFileNeedsIt() async throws {
        let result = try await makeSUT().export(BackupExportRequest(selection: .everything, password: "Northwind-Backup-2026"))

        XCTAssertEqual(builder.passwordProtectedValues, [true])
        XCTAssertThrowsError(try readPayload(result.fileURL, password: "")) { error in
            XCTAssertEqual(error as? AccountCryptoError, .invalidPassword)
        }
        XCTAssertNoThrow(try readPayload(result.fileURL, password: "Northwind-Backup-2026"))
    }

    func testEncryptingAndSavingAreReportedAfterTheReading() async throws {
        builder.events = [.started(.preferences), .finished(.preferences)]
        var events: [BackupExportEvent] = []

        let result = try await makeSUT().export(BackupExportRequest(selection: .everything, password: nil)) { events.append($0) }

        XCTAssertEqual(events, [.started(.preferences), .finished(.preferences), .started(.encrypting), .finished(.encrypting),
                                .started(.saving), .finished(.saving, count: result.byteCount)])
    }

    func testAnEncryptionFailureStopsAtItsStep() async throws {
        var events: [BackupExportEvent] = []
        let sut = makeSUT(encrypt: { _, _ in throw AccountCryptoError.invalidPassword })

        _ = try? await sut.export(BackupExportRequest(selection: .everything, password: nil)) { events.append($0) }

        XCTAssertEqual(events, [.started(.encrypting)])
    }

    func testTheFileIsNamedByDateInTheDirectory() async throws {
        let result = try await makeSUT().export(BackupExportRequest(selection: .everything, password: nil))

        XCTAssertEqual(result.fileURL.deletingLastPathComponent().standardizedFileURL, directory.standardizedFileURL)
        XCTAssertEqual(result.fileURL.lastPathComponent, BackupFileType.fileName(for: date))
        XCTAssertEqual(result.fileURL.pathExtension, "scbackup")
    }

    func testTheFileStartsWithTheExportContainer() async throws {
        let result = try await makeSUT().export(BackupExportRequest(selection: .everything, password: nil))
        let data = try Data(contentsOf: result.fileURL)

        XCTAssertEqual(data.prefix(4), Data("SCEX".utf8))
        XCTAssertEqual(data[4], 0x03)
    }

    func testNothingSelectedWritesNothing() async throws {
        do {
            _ = try await makeSUT().export(BackupExportRequest(selection: BackupSelection(sections: []), password: nil))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BackupExportError, .nothingSelected)
        }
        XCTAssertTrue(builder.passwordProtectedValues.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testAReadFailureIsReported() async throws {
        builder.error = BackupSnapshotError.readFailed

        do {
            _ = try await makeSUT().export(BackupExportRequest(selection: .everything, password: nil))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BackupExportError, .readFailed)
        }
    }

    func testAnEncryptionFailureWritesNothing() async throws {
        let sut = makeSUT { _, _ in throw AccountCryptoError.keyDerivationFailed }

        do {
            _ = try await sut.export(BackupExportRequest(selection: .everything, password: nil))
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? BackupExportError, .encryptionFailed)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }

    func testTheEncryptionGetsTheEmptyPasswordWithoutOne() async throws {
        let passwords = LockedPasswords()
        let sut = makeSUT { json, password in
            passwords.append(password)
            return try AccountCrypto.encrypt(json: json, password: password)
        }

        _ = try await sut.export(BackupExportRequest(selection: .everything, password: nil))
        _ = try await sut.export(BackupExportRequest(selection: .everything, password: "Contoso-Pass"))

        XCTAssertEqual(passwords.values, ["", "Contoso-Pass"])
    }
}

// MARK: - Test doubles

@MainActor
private final class StubSnapshotBuilder: BackupSnapshotBuilding {
    let snapshot: BackupSnapshot
    var error: Error?
    var events: [BackupExportEvent] = []
    private(set) var passwordProtectedValues: [Bool] = []

    init(snapshot: BackupSnapshot) {
        self.snapshot = snapshot
    }

    func build(_ selection: BackupSelection, passwordProtected: Bool,
               progress: BackupExportProgressHandler?) async throws -> BackupSnapshot {
        passwordProtectedValues.append(passwordProtected)
        for event in events { progress?(event) }
        if let error { throw error }
        return snapshot
    }
}

private final class LockedPasswords: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []

    func append(_ value: String) {
        lock.withLock { stored.append(value) }
    }

    var values: [String] {
        lock.withLock { stored }
    }
}
