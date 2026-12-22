import APIProviderFirebase
import XCTest
@testable import StackConnect

final class RemoteConfigSnapshotTests: XCTestCase {

    private func info(_ json: String) throws -> RemoteConfigVersionInfo? {
        RemoteConfigVersionInfo(try JSONDecoder().decode(RemoteConfigVersion.self, from: Data(json.utf8)))
    }

    func testAFullVersion() throws {
        let info = try XCTUnwrap(try info(#"""
        {"versionNumber": "45", "updateTime": "2026-12-20T18:05:00.123456Z", "updateOrigin": "CONSOLE", "updateType": "ROLLBACK", "rollbackSource": "43",
         "updateUser": {"name": "Priya Raman", "email": "priya.raman@northwind.example"}, "description": "Back to the previous paywall"}
        """#))
        XCTAssertEqual(info.number, "45")
        XCTAssertNotNil(info.date, "Google sends microseconds")
        XCTAssertEqual(info.author, .person(name: "Priya Raman", email: "priya.raman@northwind.example"))
        XCTAssertEqual(info.origin, .console)
        XCTAssertTrue(info.isRollback)
        XCTAssertEqual(info.rollbackSource, "43")
        XCTAssertFalse(info.isForced)
        XCTAssertEqual(info.note, "Back to the previous paywall")
    }

    func testALegacyVersionHasNoAuthorOrDate() throws {
        let info = try XCTUnwrap(try info(#"{"versionNumber": "3", "isLegacy": true, "description": " ", "updateUser": {}, "rollbackSource": "0"}"#))
        XCTAssertNil(info.date)
        XCTAssertNil(info.author)
        XCTAssertNil(info.origin)
        XCTAssertNil(info.note)
        XCTAssertFalse(info.isRollback)
        XCTAssertTrue(info.isLegacy)
        XCTAssertNil(try self.info("{}"), "Nothing to open without a number")
    }

    func testOriginsTypesAndServiceAccounts() throws {
        let forced = try XCTUnwrap(try info(#"{"versionNumber": "1", "updateType": "FORCED_UPDATE", "updateOrigin": "REST_API", "updateUser": {"email": "ci@demo.iam.gserviceaccount.com"}}"#))
        XCTAssertTrue(forced.isForced)
        XCTAssertTrue(forced.isFirst)
        XCTAssertEqual(forced.author, .serviceAccount(email: "ci@demo.iam.gserviceaccount.com"))
        XCTAssertEqual(forced.origin, .restAPI)
        XCTAssertEqual(RemoteConfigVersionInfo.Origin("ADMIN_SDK_NODE"), .adminSDK)
        XCTAssertEqual(RemoteConfigVersionInfo.Origin("TERRAFORM"), .other("TERRAFORM"))
        XCTAssertNil(RemoteConfigVersionInfo.Origin("REMOTE_CONFIG_UPDATE_ORIGIN_UNSPECIFIED"))
    }

    func testVersionsAreOrderedAsNumbers() {
        XCTAssertTrue(RemoteConfigVersionInfo(number: "9").isOlder(than: RemoteConfigVersionInfo(number: "10")))
        XCTAssertFalse(RemoteConfigVersionInfo(number: "10").isOlder(than: RemoteConfigVersionInfo(number: "9")))
    }

    func testTheRawJSONKeepsWhatTheModelsDrop() throws {
        let snapshot = try RemoteConfigSnapshot(info: RemoteConfigVersionInfo(number: "1"), data: Data(#"""
        {"version": {"versionNumber": "1"}, "parameters": {"p": {"future": 1.10, "defaultValue": {"value": "1"}}}}
        """#.utf8))
        XCTAssertEqual(snapshot.rawJSON, """
        {
          "parameters": {
            "p": {
              "defaultValue": {
                "value": "1"
              },
              "future": 1.10
            }
          }
        }
        """)
    }

    /// Google may answer an `etag` on the template, conditions, parameters and
    /// groups: publishing the same content again changes nothing.
    func testETagsAreNotAChangeButParametersNamedLikeThemAre() throws {
        func snapshot(_ etag: String, value: String = "1") throws -> RemoteConfigSnapshot {
            try RemoteConfigSnapshot(info: RemoteConfigVersionInfo(number: "1"), data: Data(#"""
            {"etag": "\#(etag)", "version": {"versionNumber": "1"},
             "conditions": [{"name": "A", "expression": "percent <= 1", "etag": "\#(etag)"}],
             "parameters": {"etag": {"defaultValue": {"value": "\#(value)"}, "etag": "\#(etag)"}, "version": {"defaultValue": {"value": "\#(value)"}}},
             "parameterGroups": {"G": {"etag": "\#(etag)", "parameters": {"p": {"defaultValue": {"value": "1"}, "etag": "\#(etag)"}}}}}
            """#.utf8))
        }

        let same = RemoteConfigDiffer.diff(from: try snapshot("etag-1"), to: try snapshot("etag-2"))
        XCTAssertTrue(same.isEmpty)
        XCTAssertFalse(same.hasUnrecognizedChanges)

        let raw = try snapshot("etag-1").rawJSON
        XCTAssertFalse(raw.contains("etag-1"))
        XCTAssertNotEqual(raw, try snapshot("etag-1", value: "2").rawJSON)
        XCTAssertTrue(raw.contains(#""etag": {"#) && raw.contains(#""version": {"#), "Parameters with those names stay")
        XCTAssertFalse(RemoteConfigDiffer.diff(from: try snapshot("etag-1"), to: try snapshot("etag-1", value: "2")).isEmpty)
    }
}
