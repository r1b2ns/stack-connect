import XCTest
@testable import StackConnect

/// "Ask an Admin" for store accounts: the step-by-step messages for Google
/// Cloud, Play Console and App Store Connect, which errors offer them, and
/// their analytics.
@MainActor
final class StoreAccountPermissionRequestTests: XCTestCase {

    private let appStoreLink = "https://apps.apple.com/app/id6761390987"
    private let email = "stackconnect@contoso-4f2a1.iam.gserviceaccount.com"
    private let topic = "projects/contoso-4f2a1/topics/stackconnect-play-rtdn"

    private var allRequests: [StoreAccountPermissionRequest] {
        [
            .pubSubAdmin(projectId: "contoso-4f2a1", serviceAccountEmail: email),
            .pubSubAdmin(projectId: "contoso-4f2a1", serviceAccountEmail: nil),
            .enablePubSubAPI(projectId: "contoso-4f2a1"),
            .allowGooglePlayPublisher(projectId: "contoso-4f2a1"),
            .playConsoleNotifications(topicName: topic, appNames: ["Contoso", "Contoso Fleet"]),
            .playConsoleNotifications(topicName: topic, appNames: ["Contoso"]),
            .appStoreConnectKey(.webhooks),
            .appStoreConnectKey(.serverNotifications)
        ]
    }

    private func text(_ request: StoreAccountPermissionRequest) -> String {
        PermissionRequestMessage.make(request).text
    }

    // MARK: - Every message

    func testEveryMessageHasAGreetingNumberedStepsAClosingAndEndsWithTheDownloadLink() {
        for request in allRequests {
            let message = PermissionRequestMessage.make(request)
            let paragraphs = message.text.components(separatedBy: "\n\n")
            let label = "\(request)"

            XCTAssertTrue(paragraphs.first?.hasPrefix("Hi, could you") == true, label)
            XCTAssertTrue(message.text.contains("\n1. "), label)
            XCTAssertTrue(message.text.contains("\n2. "), label)
            XCTAssertEqual(paragraphs.last, "Download StackConnect: \(appStoreLink)", label)
            XCTAssertTrue(paragraphs.dropLast().last?.contains("Thanks!") == true, "The closing comes right before the link: \(label)")
            XCTAssertFalse(message.subject.isEmpty, label)
        }
    }

    /// No token, private key, account id, relay or hook URL: the values the
    /// person types and the consoles' own links only.
    func testNoMessageCarriesForbiddenContent() throws {
        let forbidden = ["workers.dev", "relay", "Relay", "hook-", "?token=", "token=", "private_key", "BEGIN PRIVATE KEY",
                         "stackconnect://", "accountId", "Keychain", "password:", "Apple ID", "Device:", "iPhone"]
        let allowedHosts: Set<String> = ["apps.apple.com", "console.cloud.google.com", "appstoreconnect.apple.com", "play.google.com"]
        let links = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for request in allRequests {
            let message = PermissionRequestMessage.make(request)
            for word in forbidden {
                XCTAssertFalse(message.text.contains(word), "\(request) contains \(word)")
                XCTAssertFalse(message.subject.contains(word), "\(request) subject contains \(word)")
            }
            let hosts = links.matches(in: message.text, range: NSRange(message.text.startIndex..., in: message.text))
                .compactMap { $0.url?.host }
            XCTAssertFalse(hosts.isEmpty, "\(request)")
            XCTAssertTrue(Set(hosts).isSubset(of: allowedHosts), "\(request): \(hosts)")
        }
    }

    // MARK: - Google Cloud

    func testPubSubAdminNamesTheProjectTheServiceAccountAndEveryStep() {
        let message = PermissionRequestMessage.make(.pubSubAdmin(projectId: "contoso-4f2a1", serviceAccountEmail: email))

        XCTAssertTrue(message.text.contains("Project: contoso-4f2a1"))
        XCTAssertTrue(message.text.contains("Service account: \(email)"))
        XCTAssertTrue(message.text.contains("1. Open IAM for the project: https://console.cloud.google.com/iam-admin/iam?project=contoso-4f2a1"))
        XCTAssertTrue(message.text.contains("2. Click Grant access."))
        XCTAssertTrue(message.text.contains("3. In New principals, enter: \(email)"))
        XCTAssertTrue(message.text.contains("4. In Select a role, choose Pub/Sub Admin."))
        XCTAssertTrue(message.text.contains("5. Click Save."))
        XCTAssertTrue(message.text.contains("Let me know when it's done and I'll try again in StackConnect."))
        XCTAssertEqual(message.subject, "Google Cloud access request: contoso-4f2a1")
    }

    func testPubSubAdminWithoutTheEmailNamesTheKeysServiceAccount() {
        let text = text(.pubSubAdmin(projectId: "contoso-4f2a1", serviceAccountEmail: "  "))

        XCTAssertFalse(text.contains("Service account:"))
        XCTAssertTrue(text.contains("3. In New principals, enter the service account of the StackConnect key."))
    }

    func testEnablingTheAPILinksItsPageAndSaysItTakesMinutes() {
        let text = text(.enablePubSubAPI(projectId: "contoso-4f2a1"))

        XCTAssertTrue(text.contains("Cloud Pub/Sub API"))
        XCTAssertTrue(text.contains("1. Open the Cloud Pub/Sub API in APIs & Services › Library: https://console.cloud.google.com/apis/library/pubsub.googleapis.com?project=contoso-4f2a1"))
        XCTAssertTrue(text.contains("2. Click Enable."))
        XCTAssertTrue(text.contains("It can take a few minutes to apply."))
        XCTAssertTrue(text.contains("Project: contoso-4f2a1"))
    }

    func testTheOrganizationPolicyNamesThePrincipalThePolicyAndTheProject() {
        let message = PermissionRequestMessage.make(.allowGooglePlayPublisher(projectId: "contoso-4f2a1"))

        XCTAssertTrue(message.text.contains("Project: contoso-4f2a1"))
        XCTAssertTrue(message.text.contains("Principal to allow: google-play-developer-notifications@system.gserviceaccount.com"))
        XCTAssertTrue(message.text.contains("Policy: Domain restricted sharing (constraints/iam.allowedPolicyMemberDomains)"))
        XCTAssertTrue(message.text.contains("https://console.cloud.google.com/iam-admin/orgpolicies/iam-allowedPolicyMemberDomains?project=contoso-4f2a1"))
        XCTAssertTrue(message.text.contains("Override parent's policy"))
        XCTAssertTrue(message.text.contains("Click Set policy."))
        XCTAssertTrue(message.text.contains("I'll try again in StackConnect"))
        XCTAssertEqual(message.subject, "Google Cloud organization policy request: contoso-4f2a1")
    }

    // MARK: - Play Console

    func testThePlayConsoleStepNamesTheTopicTheAppsAndEveryStep() {
        let text = text(.playConsoleNotifications(topicName: topic, appNames: ["Contoso", "Contoso Fleet"]))

        XCTAssertTrue(text.contains("Topic name: \(topic)"))
        XCTAssertTrue(text.contains("Apps: Contoso and Contoso Fleet"))
        XCTAssertTrue(text.contains("1. Open Google Play Console and select the app: https://play.google.com/console\n"))
        XCTAssertTrue(text.contains("2. Go to Monetize with Play › Monetization setup."))
        XCTAssertTrue(text.contains("3. Turn on Real-time developer notifications."))
        XCTAssertTrue(text.contains("4. In Topic name, paste: \(topic)"))
        XCTAssertTrue(text.contains("5. Turn on notifications for one-time products too."))
        XCTAssertTrue(text.contains("6. Click Save changes."))
        XCTAssertTrue(text.contains("7. Click Send test notification."))
        XCTAssertTrue(text.contains("Repeat these steps for each app above."))
    }

    func testOneAppNeedsNoRepeat() {
        let text = text(.playConsoleNotifications(topicName: topic, appNames: ["Contoso"]))

        XCTAssertTrue(text.contains("Apps: Contoso"))
        XCTAssertFalse(text.contains("Repeat these steps"))
    }

    // MARK: - App Store Connect

    func testANewAppStoreConnectKeyIsAskedOfTheAccountHolderAndSentSecurely() {
        for purpose in [StoreAccountPermissionRequest.AppStoreConnectKeyPurpose.webhooks, .serverNotifications] {
            let message = PermissionRequestMessage.make(.appStoreConnectKey(purpose))

            XCTAssertTrue(message.text.contains("Only the Account Holder or an Admin can create one."))
            XCTAssertTrue(message.text.contains("Users and Access › Integrations › App Store Connect API › Team Keys: https://appstoreconnect.apple.com/access/integrations/api"))
            XCTAssertTrue(message.text.contains("Generate API Key"))
            XCTAssertTrue(message.text.contains("App Manager role (or Admin)"))
            XCTAssertTrue(message.text.contains(".p8 file"))
            XCTAssertTrue(message.text.contains("Issuer ID"))
            XCTAssertTrue(message.text.contains("Key ID"))
            XCTAssertTrue(message.text.contains("through a secure channel"))
            XCTAssertTrue(message.text.contains("I'll reconnect the account in StackConnect with the new key."))
            XCTAssertEqual(message.subject, "App Store Connect API key request")
        }
        XCTAssertTrue(text(.appStoreConnectKey(.webhooks)).contains("can't manage webhooks"))
        XCTAssertTrue(text(.appStoreConnectKey(.serverNotifications)).contains("App Store Server Notifications URL"))
    }

    // MARK: - Which errors ask someone else

    func testOnlyGoogleCloudFixesAnAdminMakesAreRequests() {
        XCTAssertEqual(StoreAccountPermissionRequest.googlePlay(.pubSub(.permissionDenied(projectId: "p")), projectId: "p",
                                                                serviceAccountEmail: email),
                       .pubSubAdmin(projectId: "p", serviceAccountEmail: email))
        XCTAssertEqual(StoreAccountPermissionRequest.googlePlay(.pubSub(.apiDisabled(projectId: "p")), projectId: nil, serviceAccountEmail: nil),
                       .enablePubSubAPI(projectId: "p"))
        XCTAssertEqual(StoreAccountPermissionRequest.googlePlay(.pubSub(.organizationPolicy), projectId: "p", serviceAccountEmail: nil),
                       .allowGooglePlayPublisher(projectId: "p"))
        XCTAssertNil(StoreAccountPermissionRequest.googlePlay(.pubSub(.organizationPolicy), projectId: nil, serviceAccountEmail: nil),
                     "No project to name: no half-filled steps")

        let others: [GooglePlayRevenueAlertError] = [
            .importedAccount, .noApps, .relay(.offline), .relay(.server(statusCode: 500)), .relay(.rejected(statusCode: 409)),
            .pubSub(.serviceAccountRequired), .pubSub(.missingProjectId), .pubSub(.missingCredentials), .pubSub(.unauthenticated),
            .pubSub(.notFound), .pubSub(.rejected(statusCode: 400)), .pubSub(.server(statusCode: 503)), .pubSub(.offline),
            .pubSub(.network), .pubSub(.invalidResponse)
        ]
        for error in others {
            XCTAssertNil(StoreAccountPermissionRequest.googlePlay(error, projectId: "p", serviceAccountEmail: email), "\(error)")
        }
    }

    func testOnlyAKeyWithoutTheRoleAsksForANewAppStoreConnectKey() {
        XCTAssertEqual(StoreAccountPermissionRequest.appStore(.missingRole, purpose: .webhooks), .appStoreConnectKey(.webhooks))
        XCTAssertEqual(StoreAccountPermissionRequest.appStore(.missingRole, purpose: .serverNotifications),
                       .appStoreConnectKey(.serverNotifications))
        let others: [AppStorePushError] = [
            .apiKeyRequired, .importedAccount, .missingCredentials, .tooManyWebhooks, .invalidCredentials, .rejected,
            .appNotFound, .webhookDisabled, .appStoreConnect(.network), .relay(.offline)
        ]
        for error in others {
            XCTAssertNil(StoreAccountPermissionRequest.appStore(error, purpose: .webhooks), "\(error)")
        }
    }

    // MARK: - Share link

    func testThePlayConsoleStepIsSharedAsStepsAndErrorsAsAskAnAdmin() {
        XCTAssertEqual(StackPermissionRequestShareLink.title(for: .storeAccount(.playConsoleNotifications(topicName: topic, appNames: []))),
                       "Share Steps")
        XCTAssertEqual(StackPermissionRequestShareLink.title(for: .storeAccount(.enablePubSubAPI(projectId: "p"))), "Ask an Admin")
        XCTAssertEqual(StackPermissionRequestShareLink.title(for: .codeHost(
            CodeHostPermissionRequest(kind: .manageWebhooks, host: .github, repositoryPath: "acme/web"))), "Ask an Admin")
    }

    func testAnyRequestBuildsTheSameMessageAsItsOwnType() {
        let store = StoreAccountPermissionRequest.enablePubSubAPI(projectId: "p")
        let codeHost = CodeHostPermissionRequest(kind: .manageWebhooks, host: .gitlab, repositoryPath: "acme/app")

        XCTAssertEqual(PermissionRequestMessage.make(PermissionRequest.storeAccount(store)), PermissionRequestMessage.make(store))
        XCTAssertEqual(PermissionRequestMessage.make(PermissionRequest.codeHost(codeHost)), PermissionRequestMessage.make(codeHost))
    }

    // MARK: - Analytics

    func testTheTapIsTrackedWithTheStoreAndStepButNeverTheValues() throws {
        let analytics = MockAnalyticsTracker()
        let request = StoreAccountPermissionRequest.pubSubAdmin(projectId: "contoso-4f2a1", serviceAccountEmail: email)

        StackTrackShareTapModifier.trackTap(.sharePermissionRequest, parameters: StackPermissionRequestShareLink.analyticsParameters(request),
                                            on: .pushSettingsGooglePlay, with: analytics)

        let event = try XCTUnwrap(analytics.taps(of: .sharePermissionRequest).first)
        XCTAssertEqual(event.parameters, [
            "button_name": .string("share_permission_request"),
            "screen_name": .string("push_settings_google_play"),
            "kind": .string("googlePlay"),
            "permission": .string("pubsub_admin")
        ])
        XCTAssertEqual(StackPermissionRequestShareLink.analyticsParameters(.appStoreConnectKey(.serverNotifications)), [
            "kind": .string("apple"),
            "permission": .string("asc_server_notifications_key")
        ])
        XCTAssertEqual(StackPermissionRequestShareLink.analyticsParameters(PermissionRequest.storeAccount(request)),
                       StackPermissionRequestShareLink.analyticsParameters(request))
    }

    func testAnalyticsValuesAreStableSnakeCase() {
        for raw in StoreAccountPermissionKind.allCases.map(\.rawValue) {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
    }
}
