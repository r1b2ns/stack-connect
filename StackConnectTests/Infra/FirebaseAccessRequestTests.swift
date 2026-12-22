import XCTest
import APIProviderFirebase
@testable import StackConnect

/// `FirebaseAccessRequest`: Google's 403 `PERMISSION_DENIED` is told apart
/// from a disabled API, a missing scope and quota; the way out (IAM or Google
/// Analytics, "Ask an Admin") and the shared console links are built from
/// display values only.
@MainActor
final class FirebaseAccessRequestTests: XCTestCase {

    static let permissionDeniedJSON = #"{"error":{"code":403,"message":"The caller does not have permission","status":"PERMISSION_DENIED"}}"#
    private static let analyticsDetailsURL = URL(string: "https://firebase.googleapis.com/v1beta1/projects/stack-connect-88e17/analyticsDetails")
    private static let runReportURL = URL(string: "https://analyticsdata.googleapis.com/v1beta/properties/123456:runReport")

    private func failure(_ status: Int, _ json: String?, url: URL? = analyticsDetailsURL) throws -> APIProviderFirebase.Error {
        let response = try json.map { try JSONDecoder().decode(ErrorResponse.self, from: Data($0.utf8)) }
        return .requestFailure(status, response, url)
    }

    // MARK: - Detection

    func testPermissionDeniedOnTheFirebaseAPIAsksForTheProjectsIAM() throws {
        let error = try failure(403, Self.permissionDeniedJSON)

        let request = try XCTUnwrap(FirebaseAccessRequest.denied(error, projectId: "stack-connect-88e17", feature: .analytics, member: "sa@p.iam.gserviceaccount.com"))

        XCTAssertEqual(request.resource, .firebaseProject)
        XCTAssertEqual(request.projectId, "stack-connect-88e17")
        XCTAssertEqual(request.member, "sa@p.iam.gserviceaccount.com")
        XCTAssertEqual(request.consoleLink.url.absoluteString, "https://console.cloud.google.com/iam-admin/iam?project=stack-connect-88e17")
        XCTAssertEqual(request.consoleLink.kind, .iam)
    }

    func testPermissionDeniedOnTheAnalyticsDataAPIAsksForThePropertyAccess() throws {
        let error = try failure(403, Self.permissionDeniedJSON, url: Self.runReportURL)

        let request = try XCTUnwrap(FirebaseAccessRequest.denied(error, projectId: "demo", feature: .analytics, member: nil))

        XCTAssertEqual(request.resource, .analyticsProperty(propertyId: "123456"))
        XCTAssertEqual(request.consoleLink.url, ConsoleLink.googleAnalyticsHome)
    }

    func testIAMPermissionDeniedReasonAndAMissingBodyAreStillDenials() throws {
        let iam = #"{"error":{"code":403,"status":"PERMISSION_DENIED","message":"denied","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"IAM_PERMISSION_DENIED"}]}}"#
        XCTAssertNotNil(FirebaseAccessRequest.denied(try failure(403, iam), projectId: "demo", feature: .analytics, member: nil))
        XCTAssertNotNil(FirebaseAccessRequest.denied(try failure(403, nil), projectId: "demo", feature: .analytics, member: nil))
    }

    func testOtherErrorsAreNotDenials() throws {
        let billing = #"{"error":{"code":403,"status":"PERMISSION_DENIED","message":"billing","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"BILLING_DISABLED"}]}}"#
        let notFound = #"{"error":{"code":404,"status":"NOT_FOUND","message":"nope"}}"#
        let errors: [Error] = [
            try failure(403, ScriptedFirebaseExecutor.serviceDisabledJSON),
            try failure(403, ScriptedFirebaseExecutor.scopeInsufficientJSON),
            try failure(403, billing),
            try failure(404, notFound),
            try failure(401, ScriptedFirebaseExecutor.unauthorizedJSON),
            URLError(.notConnectedToInternet)
        ]
        for error in errors {
            XCTAssertNil(FirebaseAccessRequest.denied(error, projectId: "demo", feature: .analytics, member: nil), "\(error)")
        }
    }

    func testResourceReadsThePropertyIdOnlyWhenNumeric() {
        XCTAssertEqual(FirebaseAccessRequest.resource(for: URL(string: "https://analyticsdata.googleapis.com/v1beta/properties/42:batchRunReports")),
                       .analyticsProperty(propertyId: "42"))
        XCTAssertEqual(FirebaseAccessRequest.resource(for: URL(string: "https://analyticsdata.googleapis.com/v1beta/properties/abc:runReport")),
                       .analyticsProperty(propertyId: nil))
        XCTAssertEqual(FirebaseAccessRequest.resource(for: URL(string: "https://fcmdata.googleapis.com/v1beta1/projects/demo/androidApps/a/deliveryData")),
                       .firebaseProject)
        XCTAssertEqual(FirebaseAccessRequest.resource(for: nil), .firebaseProject)
    }

    func testBlankMemberIsUnknown() {
        XCTAssertNil(FirebaseAccessRequest(projectId: "demo", feature: .analytics, member: "  ").member)
    }

    // MARK: - Identity

    func testMemberIsTheServiceAccountEmailOrTheGoogleAccountEmail() {
        let keychain = MockKeyStorable()
        let serviceAccount = AccountModel(id: "sa", name: "SA", providerType: .firebase)
        keychain.setObject(FirebaseCredentials(serviceAccountJSON: GooglePlayTestFixtures.serviceAccountJSON()), forKey: "credentials.sa")
        let signIn = GoogleSignInFirebaseFixtures.account()
        GoogleSignInFirebaseFixtures.storeCredentials(for: signIn, in: keychain)
        let auth = GoogleSignInFirebaseFixtures.auth()

        XCTAssertEqual(FirebaseAccessRequest.member(of: serviceAccount, keychain: keychain, auth: auth), GooglePlayTestFixtures.clientEmail)
        XCTAssertEqual(FirebaseAccessRequest.member(of: signIn, keychain: keychain, auth: auth), GoogleSignInFirebaseFixtures.email)
        XCTAssertNil(FirebaseAccessRequest.member(of: AccountModel(id: "none", name: "None", providerType: .firebase), keychain: keychain, auth: auth))
    }

    // MARK: - Screen copy

    func testScreenMessageNeverShowsGooglesRawTextAndNamesTheAccount() {
        let request = FirebaseAccessRequest(projectId: "demo", feature: .analytics, member: "sa@p.iam.gserviceaccount.com")

        XCTAssertFalse(request.screenMessage.contains("The caller does not have permission"))
        XCTAssertTrue(request.screenMessage.contains("Firebase Analytics Viewer"))
        XCTAssertTrue(request.screenMessage.hasSuffix(String(localized: "Account that needs access: sa@p.iam.gserviceaccount.com")))
        XCTAssertFalse(FirebaseAccessRequest(projectId: "demo", feature: .messaging).screenMessage.contains("\n"),
                       "no account line when the email is unknown")
    }

    // MARK: - Ask an Admin

    func testFirebaseProjectMessageHasTheIAMStepsAndTheAccount() {
        let request = FirebaseAccessRequest(projectId: "stack-connect-88e17", feature: .analytics, member: "sa@p.iam.gserviceaccount.com")

        let message = PermissionRequestMessage.make(.firebaseAccess(request))

        XCTAssertTrue(message.text.contains("https://console.cloud.google.com/iam-admin/iam?project=stack-connect-88e17"))
        XCTAssertTrue(message.text.contains("sa@p.iam.gserviceaccount.com"))
        XCTAssertTrue(message.text.contains("Firebase Analytics Viewer"))
        XCTAssertTrue(message.text.contains(PermissionRequestMessage.appStoreLink))
        XCTAssertTrue(message.subject.contains("stack-connect-88e17"))
    }

    func testMessagingMessageAsksForACloudMessagingRole() {
        let message = PermissionRequestMessage.make(.firebaseAccess(FirebaseAccessRequest(projectId: "demo", feature: .messaging)))

        XCTAssertTrue(message.text.contains("Firebase Cloud Messaging Admin"))
        XCTAssertTrue(message.text.contains(String(localized: "In New principals, enter the email of the account that needs access.")))
    }

    func testRemoteConfigAsksForItsViewerRole() {
        let request = FirebaseAccessRequest(projectId: "demo", feature: .remoteConfig)

        XCTAssertTrue(request.screenMessage.contains("Firebase Remote Config Viewer"))
        XCTAssertTrue(PermissionRequestMessage.make(.firebaseAccess(request)).text.contains("Firebase Remote Config Viewer"))
        XCTAssertEqual(request.permissionKind, "firebase_remote_config_viewer")
    }

    func testAnalyticsPropertyMessagePointsToGoogleAnalytics() {
        let request = FirebaseAccessRequest(projectId: "demo", feature: .analytics, resource: .analyticsProperty(propertyId: "123456"), member: "dev@example.com")

        let message = PermissionRequestMessage.make(.firebaseAccess(request))

        XCTAssertTrue(message.text.contains(ConsoleLink.googleAnalyticsHome.absoluteString))
        XCTAssertTrue(message.text.contains("123456"))
        XCTAssertTrue(message.text.contains("dev@example.com"))
        XCTAssertFalse(message.text.contains("console.cloud.google.com"))
    }

    func testAskAnAdminAnalyticsNeverCarryTheProjectOrTheEmail() {
        let request = FirebaseAccessRequest(projectId: "secret-project", feature: .analytics, member: "dev@example.com")

        let parameters = StackPermissionRequestShareLink.analyticsParameters(.firebaseAccess(request))

        XCTAssertEqual(parameters[AnalyticsParameterKey.kind], .string("firebase"))
        XCTAssertEqual(parameters[AnalyticsParameterKey.permission], .string("firebase_analytics_viewer"))
        let values = parameters.values.map { "\($0)" }.joined()
        XCTAssertFalse(values.contains("secret-project"))
        XCTAssertFalse(values.contains("dev@example.com"))
    }

    // MARK: - Console links

    func testShareTextIsTheSentenceThenTheURL() throws {
        let url = try XCTUnwrap(URL(string: "https://console.developers.google.com/apis/api/analyticsdata.googleapis.com/overview?project=123"))
        let link = ConsoleLink.enableAPI(url)

        XCTAssertEqual(link.shareText, "\(link.shareIntro)\n\(url.absoluteString)")
        XCTAssertEqual(link.analyticsButton, .enableApi)
        XCTAssertEqual(ConsoleLink.iam(projectId: "demo").analyticsButton, .openIam)
        XCTAssertEqual(ConsoleLink.googleAnalytics.analyticsButton, .openGoogleAnalytics)
    }

    func testEnableAPIFromAStringNeedsAURL() {
        XCTAssertNil(ConsoleLink.enableAPI(nil as String?))
        XCTAssertNotNil(ConsoleLink.enableAPI("https://console.developers.google.com/apis/api/x/overview?project=1"))
    }

    func testShareLinkAnalyticsSendTheKindOnly() {
        let link = ConsoleLink.iam(projectId: "secret-project")

        let parameters = StackConsoleLinkActions.analyticsParameters(link)

        XCTAssertEqual(parameters, [AnalyticsParameterKey.kind: .string("iam")])
        XCTAssertTrue(AnalyticsButton.allCases.contains(.shareLink))
        XCTAssertEqual(Set(AnalyticsButton.allCases.map(\.rawValue)).count, AnalyticsButton.allCases.count)
    }

    // MARK: - Error report

    func testTechnicalDetailsKeepGooglesTextForTheReport() throws {
        let lines = FirebaseErrorDetails.lines(for: try failure(403, Self.permissionDeniedJSON))

        XCTAssertEqual(lines, [
            "HTTP 403",
            "Status: PERMISSION_DENIED",
            "Google: The caller does not have permission",
            "Endpoint: firebase.googleapis.com/v1beta1/projects/stack-connect-88e17/analyticsDetails"
        ])
        XCTAssertEqual(FirebaseErrorDetails.lines(for: URLError(.timedOut)), [])
    }
}
