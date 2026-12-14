import XCTest
import APIProviderFirebase
@testable import StackConnect

/// Regression: a user tried to add a Firebase account 20 times with the app
/// config file instead of a service account key, and only ever saw Foundation's
/// "The data couldn't be read because it is missing." These cover the offline
/// format check that now names the problem.
final class FirebaseServiceAccountKeyFormatTests: XCTestCase {

    private typealias Format = FirebaseServiceAccountKeyFormat
    private typealias Issue = FirebaseServiceAccountKeyIssue
    private typealias Fixtures = GooglePlayTestFixtures

    /// Shape of an Android app's `google-services.json` (dummy values).
    static let googleServicesJSON = #"""
    {
      "project_info": {
        "project_number": "123456789012",
        "project_id": "my-project",
        "storage_bucket": "my-project.appspot.com"
      },
      "client": [
        {
          "client_info": {
            "mobilesdk_app_id": "1:123456789012:android:abcdef0123456789",
            "android_client_info": { "package_name": "com.example.app" }
          },
          "api_key": [ { "current_key": "AIzaDummyDummyDummyDummyDummyDummyDummy" } ]
        }
      ],
      "configuration_version": "1"
    }
    """#

    /// Text of an Apple app's `GoogleService-Info.plist` (dummy values).
    static let googleServiceInfoPlist = #"""
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
    <plist version="1.0">
    <dict>
        <key>API_KEY</key>
        <string>AIzaDummyDummyDummyDummyDummyDummyDummy</string>
        <key>GCM_SENDER_ID</key>
        <string>123456789012</string>
        <key>BUNDLE_ID</key>
        <string>com.example.app</string>
        <key>PROJECT_ID</key>
        <string>my-project</string>
        <key>GOOGLE_APP_ID</key>
        <string>1:123456789012:ios:abcdef0123456789</string>
    </dict>
    </plist>
    """#

    /// Only the fields signing in needs: no `type`, `private_key_id`,
    /// `token_uri` nor any of the cosmetic URLs.
    private func minimalKeyJSON(privateKey: String) -> String {
        let object = [
            "project_id": Fixtures.projectId,
            "client_email": Fixtures.clientEmail,
            "private_key": privateKey
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Issues

    func testEmptyInputIsEmpty() {
        XCTAssertEqual(Format.issue(in: ""), .empty)
        XCTAssertEqual(Format.issue(in: " \n\t "), .empty)
    }

    func testGoogleServicesJSONIsTheAppConfigFile() {
        XCTAssertEqual(Format.issue(in: Self.googleServicesJSON), .appConfigFile)
    }

    func testGoogleServiceInfoPlistTextIsTheAppConfigFile() {
        XCTAssertEqual(Format.issue(in: Self.googleServiceInfoPlist), .appConfigFile)
    }

    func testNonJSONIsNotJSON() {
        XCTAssertEqual(Format.issue(in: "not json at all"), .notJSON)
        XCTAssertEqual(Format.issue(in: #"{"type": "service_account", "client_email": "#), .notJSON)
        XCTAssertEqual(Format.issue(in: #"["service_account"]"#), .notJSON)
    }

    func testAnotherTypeIsNotAServiceAccount() {
        XCTAssertEqual(Format.issue(in: Fixtures.serviceAccountJSON(type: "authorized_user")), .notServiceAccount)
    }

    func testMissingRequiredFieldsAreNamed() {
        XCTAssertEqual(Format.issue(in: Fixtures.serviceAccountJSON(privateKey: nil)), .missingField(.privateKey))
        XCTAssertEqual(Format.issue(in: Fixtures.serviceAccountJSON(privateKey: "  \n")), .missingField(.privateKey))
        XCTAssertEqual(Format.issue(in: Fixtures.serviceAccountJSON(clientEmail: nil)), .missingField(.clientEmail))
        XCTAssertEqual(Format.issue(in: Fixtures.serviceAccountJSON(projectId: nil)), .missingField(.projectId))
    }

    func testAFullKeyFileHasNoIssue() {
        XCTAssertNil(Format.issue(in: Fixtures.serviceAccountJSON()))
    }

    func testAMinimalKeyWithOnlyTheRequiredFieldsHasNoIssue() {
        XCTAssertNil(Format.issue(in: minimalKeyJSON(privateKey: "-----BEGIN PRIVATE KEY-----\nMIIEfake\n-----END PRIVATE KEY-----\n")))
    }

    // MARK: - Configuration

    func testAMinimalKeyBuildsAConfigurationWithTheDefaultTokenURI() throws {
        let json = minimalKeyJSON(privateKey: try Fixtures.makeRSAPrivateKeyPEM())

        let configuration = try Format.configuration(fromJSON: json)

        XCTAssertEqual(configuration.serviceAccount.projectId, Fixtures.projectId)
        XCTAssertEqual(configuration.serviceAccount.clientEmail, Fixtures.clientEmail)
        XCTAssertEqual(configuration.serviceAccount.tokenUri, "https://oauth2.googleapis.com/token")
        XCTAssertNil(configuration.serviceAccount.privateKeyId)
        XCTAssertNil(configuration.serviceAccount.type)
    }

    func testAStoredFullKeyStillDecodes() throws {
        // The stored format: the whole JSON file Google writes, every field set.
        let object: [String: String] = [
            "type": "service_account",
            "project_id": Fixtures.projectId,
            "private_key_id": Fixtures.privateKeyId,
            "private_key": try Fixtures.makeRSAPrivateKeyPEM(),
            "client_email": Fixtures.clientEmail,
            "client_id": "123456789012345678901",
            "auth_uri": "https://accounts.google.com/o/oauth2/auth",
            "token_uri": "https://oauth2.googleapis.com/token",
            "auth_provider_x509_cert_url": "https://www.googleapis.com/oauth2/v1/certs",
            "client_x509_cert_url": "https://www.googleapis.com/robot/v1/metadata/x509/sa"
        ]
        let data = try JSONSerialization.data(withJSONObject: object)

        let account = try JSONDecoder().decode(FirebaseServiceAccount.self, from: data)

        XCTAssertEqual(account.type, "service_account")
        XCTAssertEqual(account.privateKeyId, Fixtures.privateKeyId)
        XCTAssertEqual(account.clientId, "123456789012345678901")
        XCTAssertEqual(account.authUri, "https://accounts.google.com/o/oauth2/auth")
        XCTAssertEqual(account.clientX509CertUrl, "https://www.googleapis.com/robot/v1/metadata/x509/sa")
    }

    func testACosmeticFieldOfAnotherTypeDoesNotRejectTheKey() throws {
        let json = #"{"project_id":"p","client_email":"sa@p.iam.gserviceaccount.com","private_key":"k","client_id":1234}"#

        let account = try JSONDecoder().decode(FirebaseServiceAccount.self, from: Data(json.utf8))

        XCTAssertNil(account.clientId)
    }

    func testAnUnreadablePrivateKeyIsAnIssueNotFrameworkText() {
        let json = Fixtures.serviceAccountJSON(privateKey: "-----BEGIN PRIVATE KEY-----\nnot base64 !!\n-----END PRIVATE KEY-----\n")

        XCTAssertThrowsError(try Format.configuration(fromJSON: json)) { error in
            XCTAssertEqual(error as? Issue, .unreadablePrivateKey)
        }
    }

    func testConfigurationThrowsTheFormatIssueFirst() {
        XCTAssertThrowsError(try Format.configuration(fromJSON: Self.googleServicesJSON)) { error in
            XCTAssertEqual(error as? Issue, .appConfigFile)
        }
    }

    // MARK: - Messages and analytics

    func testMessagesGuideTheUser() {
        XCTAssertEqual(Issue.empty.message, String(localized: "Service Account JSON is required."))
        XCTAssertTrue(Issue.appConfigFile.message.contains("google-services.json"))
        XCTAssertTrue(Issue.appConfigFile.message.contains("Generate new private key"))
        XCTAssertTrue(Issue.missingField(.privateKey).message.contains("\"private_key\""))
        XCTAssertTrue(Issue.unreadablePrivateKey.message.contains("private key"))
        let all: [Issue] = [.empty, .notJSON, .appConfigFile, .notServiceAccount, .missingField(.projectId), .unreadablePrivateKey]
        for issue in all {
            XCTAssertFalse(issue.message.contains("couldn’t be read"), "\(issue)")
            XCTAssertFalse(issue.message.contains("couldn't be read"), "\(issue)")
        }
    }

    func testAnalyticsCarriesAFixedCodeAndField() {
        XCTAssertEqual(Issue.appConfigFile.analyticsFailure, AnalyticsFailure(category: .validation, errorCode: "app_config_file"))
        XCTAssertEqual(Issue.notJSON.analyticsFailure, AnalyticsFailure(category: .validation, errorCode: "not_json"))
        XCTAssertEqual(Issue.notServiceAccount.analyticsFailure, AnalyticsFailure(category: .validation, errorCode: "wrong_type"))
        XCTAssertEqual(Issue.empty.analyticsFailure, AnalyticsFailure(category: .validation, errorCode: "empty"))
        XCTAssertEqual(Issue.missingField(.projectId).analyticsFailure,
                       AnalyticsFailure(category: .validation, field: .projectId, errorCode: "missing_field"))
        XCTAssertEqual(Issue.missingField(.clientEmail).analyticsFailure,
                       AnalyticsFailure(category: .validation, field: .clientEmail, errorCode: "missing_field"))
        XCTAssertEqual(Issue.unreadablePrivateKey.analyticsFailure,
                       AnalyticsFailure(category: .validation, field: .privateKey, errorCode: "unreadable_private_key"))
        XCTAssertEqual(AnalyticsErrorCategory(connectionError: Issue.notJSON), .validation)
    }

    func testAnalyticsValuesAreStableSnakeCase() {
        let raws = Issue.Code.allCases.map(\.rawValue) + AnalyticsErrorField.allCases.map(\.rawValue)
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z0-9][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertNotNil(AnalyticsServerError.safeCode(raw), raw)
        }
        XCTAssertEqual(Issue.Field.allCases.map { AnalyticsErrorField($0).rawValue }, Issue.Field.allCases.map(\.rawValue))
    }
}
