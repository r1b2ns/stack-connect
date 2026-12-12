import XCTest
import ActivityKit
import UserNotifications
@testable import StackConnect

/// What the Notification Service Extension writes for an App Store Connect
/// push (`AppStoreAlertContent`, compiled into the extension and the app),
/// the App Group directory it reads, and the tap routing.
final class AppStoreAlertContentTests: XCTestCase {

    private let entry = AppStoreHookEntry.fixture(hookId: "h-1", accountId: "acc-1", appId: "app-1", appName: "Trailhead",
                                                  versions: ["ver-1": "2.4.0"])

    private func userInfo(event: String, kind: String, newValue: String? = nil, resourceId: String? = nil,
                          host: String = "appStoreConnect") -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": kind, "host": host, "hookId": "h-1", "event": event, "resourceType": "appStoreVersions"]
        sc["newValue"] = newValue
        sc["resourceId"] = resourceId
        return ["aps": ["alert": ["title-loc-key": "App Store Connect"]], "sc": sc]
    }

    // MARK: - Payload

    func testParsesTheContractPayload() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(
            event: "appStoreVersionAppVersionStateUpdated", kind: "app_version_status", newValue: "IN_REVIEW", resourceId: "ver-1"
        )))

        XCTAssertEqual(payload.hookId, "h-1")
        XCTAssertEqual(payload.eventKind, .appVersionState)
        XCTAssertEqual(payload.newValue, "IN_REVIEW")
        XCTAssertEqual(payload.resourceId, "ver-1")
    }

    func testGitHubAndLocalNotificationsAreNotAppStoreConnect() {
        XCTAssertNil(AppStoreAlertPayload(userInfo: userInfo(event: "x", kind: "pr_review", host: "github")))
        XCTAssertNil(AppStoreAlertPayload(userInfo: ["deeplink": "stackconnect://home"]))
    }

    // MARK: - Text

    func testVersionStateWithAKnownVersion() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(
            event: "appStoreVersionAppVersionStateUpdated", kind: "app_version_status", newValue: "WAITING_FOR_REVIEW", resourceId: "ver-1"
        )))

        let text = try XCTUnwrap(AppStoreAlertContent.resolve(payload, entry: entry))

        XCTAssertEqual(text.title, "Trailhead")
        XCTAssertEqual(text.body, "Version 2.4.0 is now Waiting for Review")
        XCTAssertEqual(text.deepLink, DeepLink.app(accountId: "acc-1", appId: "app-1").url)
    }

    func testVersionStateWithAnUnknownVersion() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(
            event: "appStoreVersionAppVersionStateUpdated", kind: "app_version_status", newValue: "READY_FOR_DISTRIBUTION", resourceId: "other"
        )))

        XCTAssertEqual(AppStoreAlertContent.resolve(payload, entry: entry)?.body, "An app version is now Ready for Distribution")
    }

    func testBuildProcessing() throws {
        let complete = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(event: "buildUploadStateUpdated", kind: "build_processing", newValue: "COMPLETE")))
        let failed = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(event: "buildUploadStateUpdated", kind: "build_processing", newValue: "FAILED")))
        let processing = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(event: "buildUploadStateUpdated", kind: "build_processing", newValue: "PROCESSING")))

        XCTAssertEqual(AppStoreAlertContent.resolve(complete, entry: entry)?.body, "A build finished processing")
        XCTAssertEqual(AppStoreAlertContent.resolve(failed, entry: entry)?.body, "A build failed processing")
        XCTAssertNil(AppStoreAlertContent.resolve(processing, entry: entry), "Not an alert: the relay's text stays")
    }

    func testTestFlightReviewAndFeedback() throws {
        let review = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(
            event: "buildBetaDetailExternalBuildStateUpdated", kind: "testflight_review", newValue: "BETA_APPROVED"
        )))
        let screenshot = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(event: "betaFeedbackScreenshotSubmissionCreated", kind: "testflight_feedback")))
        let crash = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(event: "betaFeedbackCrashSubmissionCreated", kind: "testflight_feedback")))

        XCTAssertEqual(AppStoreAlertContent.resolve(review, entry: entry)?.body, "TestFlight review: Approved")
        XCTAssertEqual(AppStoreAlertContent.resolve(screenshot, entry: entry)?.body, "New TestFlight feedback")
        XCTAssertEqual(AppStoreAlertContent.resolve(crash, entry: entry)?.body, "New TestFlight crash report")
    }

    // MARK: - Test event

    /// App Store Connect's "Send Test" (`webhookPingCreated`).
    private func testEventUserInfo(event: String? = "webhookPingCreated", kind: String? = "test") -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "host": "appStoreConnect", "hookId": "h-1"]
        sc["event"] = event
        sc["kind"] = kind
        return ["aps": ["alert": ["title-loc-key": "App Store Connect",
                                  "loc-key": "Test alert: App Store Connect alerts are working"]], "sc": sc]
    }

    func testTheTestEventIsATest() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: testEventUserInfo(kind: nil)))

        XCTAssertEqual(payload.eventKind, .test)
    }

    func testTheTestKindIsATest() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: testEventUserInfo(event: nil)))

        XCTAssertEqual(payload.eventKind, .test)
    }

    func testATestEventWithAKnownHookNamesTheApp() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: testEventUserInfo()))

        let text = try XCTUnwrap(AppStoreAlertContent.resolve(payload, entry: entry))
        XCTAssertEqual(text.title, "Trailhead")
        XCTAssertEqual(text.body, "Test alert: alerts for this app are working")
        XCTAssertEqual(text.deepLink, DeepLink.app(accountId: "acc-1", appId: "app-1").url)
    }

    func testATestEventWithAnUnknownHookKeepsTheRelayText() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: testEventUserInfo()))

        XCTAssertNil(AppStoreAlertContent.resolve(payload, entry: nil))
    }

    /// D3: unresolved on this device → the relay's generic text stays.
    func testAnUnknownHookKeepsTheRelayText() throws {
        let payload = try XCTUnwrap(AppStoreAlertPayload(userInfo: userInfo(
            event: "appStoreVersionAppVersionStateUpdated", kind: "app_version_status", newValue: "IN_REVIEW"
        )))

        XCTAssertNil(AppStoreAlertContent.resolve(payload, entry: nil))
    }

    func testStateNames() {
        XCTAssertEqual(AppStoreAlertContent.appVersionStateName("IN_REVIEW"), "In Review")
        XCTAssertEqual(AppStoreAlertContent.appVersionStateName("REJECTED"), "Rejected")
        XCTAssertEqual(AppStoreAlertContent.appVersionStateName("SOME_NEW_STATE"), "Some New State")
        XCTAssertEqual(AppStoreAlertContent.testFlightStateName("IN_BETA_REVIEW"), "In Review")
        XCTAssertEqual(AppStoreAlertContent.testFlightStateName("BETA_REJECTED"), "Rejected")
    }

    func testUserInfoCarriesTheDeepLink() {
        let url = DeepLink.app(accountId: "acc-1", appId: "app-1").url
        let updated = AppStoreAlertContent.userInfo(userInfo(event: "e", kind: "k"), deepLink: url)

        XCTAssertEqual((updated["sc"] as? [String: Any])?["deepLink"] as? String, url.absoluteString)
        XCTAssertEqual((updated["sc"] as? [String: Any])?["hookId"] as? String, "h-1", "The rest of sc stays")
        XCTAssertEqual(updated["deeplink"] as? String, url.absoluteString)
    }

    // MARK: - Routing

    func testATapOpensTheLinkTheExtensionWrote() {
        let url = DeepLink.app(accountId: "acc-1", appId: "app-1").url
        let info = AppStoreAlertContent.userInfo(userInfo(event: "e", kind: "k"), deepLink: url)

        let outcome = NotificationResponseRouter.outcome(userInfo: info, actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                         appStoreHookLink: { _ in nil })

        XCTAssertEqual(outcome, .open(url))
    }

    func testWithoutTheExtensionTheHookIsResolvedOnTap() {
        let url = DeepLink.app(accountId: "acc-1", appId: "app-1").url

        let outcome = NotificationResponseRouter.outcome(userInfo: userInfo(event: "e", kind: "k"),
                                                         actionIdentifier: UNNotificationDefaultActionIdentifier,
                                                         appStoreHookLink: { $0 == "h-1" ? url : nil })

        XCTAssertEqual(outcome, .open(url))
    }

    func testTheAppStoreConnectCategoryIsRegistered() {
        XCTAssertTrue(PushNotificationCategory.all.contains { $0.identifier == "ASC_ALERT" })
    }

    // MARK: - Directory

    func testDirectoryRoundTripsInAFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let directory = AppStoreHookDirectory(fileURL: folder.appendingPathComponent(AppStoreHookDirectory.fileName))

        XCTAssertTrue(directory.allEntries().isEmpty, "No file: empty")
        try directory.write([entry])

        XCTAssertEqual(directory.allEntries(), [entry])
        XCTAssertEqual(directory.entry(hookId: "h-1"), entry)
        XCTAssertNil(directory.entry(hookId: "other"))

        try directory.write([])
        XCTAssertTrue(directory.allEntries().isEmpty)
    }
}

/// The app review Live Activity's payload: the relay's JSON (plan
/// `push-subscription.md`, "Phase 4 contract") decodes into
/// `AppReviewActivityAttributes` with ActivityKit's default decoder (dates
/// in seconds since 2001-01-01).
final class AppReviewActivityPayloadTests: XCTestCase {

    /// The relay's content-state and attributes, as it sends them.
    private let fixture = Data("""
    {
      "attributes": {"activityKey": "h-1|ver-1", "hookId": "h-1", "versionId": "ver-1"},
      "content-state": {"state": "IN_REVIEW", "phase": "inReview", "since": 786000000, "updatedAt": 786000060}
    }
    """.utf8)

    private struct Envelope: Decodable {
        let attributes: AppReviewActivityAttributes
        let contentState: AppReviewActivityAttributes.ContentState

        enum CodingKeys: String, CodingKey {
            case attributes
            case contentState = "content-state"
        }
    }

    func testDecodesTheContractFixture() throws {
        let envelope = try JSONDecoder().decode(Envelope.self, from: fixture)

        XCTAssertEqual(envelope.attributes.activityKey, "h-1|ver-1")
        XCTAssertEqual(envelope.attributes.hookId, "h-1")
        XCTAssertEqual(envelope.attributes.versionId, "ver-1")
        XCTAssertEqual(envelope.contentState.state, "IN_REVIEW")
        XCTAssertEqual(envelope.contentState.phase, .inReview)
        XCTAssertEqual(envelope.contentState.since, Date(timeIntervalSinceReferenceDate: 786_000_000))
        XCTAssertEqual(envelope.contentState.updatedAt, Date(timeIntervalSinceReferenceDate: 786_000_060))
        XCTAssertFalse(envelope.contentState.isFinal)
    }

    func testEveryPhaseOfTheContractDecodes() throws {
        for (raw, phase) in [("waiting", AppReviewActivityAttributes.Phase.waiting), ("inReview", .inReview), ("approved", .approved),
                             ("rejected", .rejected), ("ready", .ready)] {
            let json = Data(#"{"state":"X","phase":"\#(raw)","since":0,"updatedAt":0}"#.utf8)
            XCTAssertEqual(try JSONDecoder().decode(AppReviewActivityAttributes.ContentState.self, from: json).phase, phase)
        }
        XCTAssertEqual(AppReviewActivityAttributes.Phase.allCases.filter(\.isFinal), [.approved, .rejected, .ready])
    }

    func testAnUnknownPhaseDoesNotBreakTheUpdate() throws {
        let json = Data(#"{"state":"X","phase":"somethingNew","since":0,"updatedAt":0}"#.utf8)

        XCTAssertEqual(try JSONDecoder().decode(AppReviewActivityAttributes.ContentState.self, from: json).phase, .inReview)
    }

    func testEncodesWithTheContractKeys() throws {
        let state = AppReviewActivityAttributes.ContentState(state: "WAITING_FOR_REVIEW", phase: .waiting,
                                                             since: Date(timeIntervalSinceReferenceDate: 10),
                                                             updatedAt: Date(timeIntervalSinceReferenceDate: 20))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])

        XCTAssertEqual(Set(object.keys), ["state", "phase", "since", "updatedAt"])
        XCTAssertEqual(object["phase"] as? String, "waiting")
        XCTAssertEqual(object["since"] as? Double, 10)
        XCTAssertEqual(AppReviewActivityAttributes.activityKey(hookId: "h", versionId: "v"), "h|v")
    }
}
