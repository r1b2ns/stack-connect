import XCTest
import StackProtocols
import UserNotifications
@testable import StackConnect

/// "Ask an Admin": the message asking a manager or admin to grant a code host
/// permission, which errors offer it, and its analytics.
@MainActor
final class PermissionRequestMessageTests: XCTestCase {

    private let appStoreLink = "https://apps.apple.com/app/id6761390987"

    private func request(_ kind: CodeHostPermissionKind, _ host: CodeHostKind, environment: String? = nil) -> CodeHostPermissionRequest {
        switch host {
        case .github:      return CodeHostPermissionRequest(kind: kind, host: host, repositoryPath: "acme/web", environment: environment)
        case .gitlab:      return CodeHostPermissionRequest(kind: kind, host: host, repositoryPath: "acme/mobile/app", environment: environment)
        case .azureDevOps: return CodeHostPermissionRequest(kind: kind, host: host, repositoryPath: "fabrikam/Fabrikam/api", environment: environment)
        }
    }

    // MARK: - Message: every host and permission

    func testEveryMessageNamesThePermissionWhereToSetItTheRepositoryAndTheAppStoreLink() {
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            for kind in CodeHostPermissionKind.allCases {
                let request = request(kind, host)
                let message = PermissionRequestMessage.make(request)
                let label = "\(host.rawValue) \(kind.rawValue)"

                XCTAssertTrue(message.text.contains(PermissionRequestMessage.need(kind, host: host)), label)
                XCTAssertTrue(message.text.contains(PermissionRequestMessage.location(kind, host: host)), label)
                XCTAssertTrue(message.text.contains(host.displayName), label)
                XCTAssertTrue(message.text.contains("Repository: \(request.repositoryName)"), label)
                XCTAssertTrue(message.text.contains("Why: to follow CI runs and get alerts on my phone with StackConnect."), label)
                XCTAssertTrue(message.text.contains("Download StackConnect: \(appStoreLink)"), label)
                XCTAssertTrue(message.subject.contains(request.repositoryPath), label)
            }
        }
    }

    func testEachHostNamesTheExactPermissionAndItsLocation() {
        let expected: [(CodeHostKind, CodeHostPermissionKind, String, String)] = [
            (.github, .manageWebhooks, "Admin role", "Settings › Collaborators and teams"),
            (.github, .approveDeployments, "required reviewer", "Settings › Environments › the environment › Required reviewers"),
            (.github, .runPipelines, "Write role", "Settings › Collaborators and teams"),
            (.github, .reviewPullRequests, "Write role", "Settings › Collaborators and teams"),
            (.github, .mergePullRequests, "branch protection rules", "Settings › Branches"),
            (.gitlab, .manageWebhooks, "Maintainer role", "Manage › Members"),
            (.gitlab, .approveDeployments, "approval rules", "Settings › CI/CD › Protected environments"),
            (.gitlab, .runPipelines, "Developer role", "Manage › Members"),
            (.gitlab, .reviewPullRequests, "Developer role", "Manage › Members"),
            (.gitlab, .mergePullRequests, "Allowed to merge", "Settings › Repository › Protected branches"),
            // Regression (found on a device): an admin granted only "Edit
            // subscriptions" and the create still answered 403. Creating needs
            // View + Edit, and the app deletes subscriptions too, so the request
            // names all three.
            (.azureDevOps, .manageWebhooks, "View subscriptions", "Project Settings › Service hooks › Security"),
            (.azureDevOps, .manageWebhooks, "Edit subscriptions", "Project Settings › Service hooks › Security"),
            (.azureDevOps, .manageWebhooks, "Delete subscriptions", "Project Settings › Service hooks › Security"),
            (.azureDevOps, .manageWebhooks, "Project Administrators", "Project Settings › Permissions"),
            (.azureDevOps, .approveDeployments, "approver", "Approvals and checks"),
            (.azureDevOps, .runPipelines, "Queue builds", "Manage security"),
            (.azureDevOps, .reviewPullRequests, "Contribute to pull requests", "Project Settings › Repositories › the repository › Security"),
            (.azureDevOps, .mergePullRequests, "Contribute and Contribute to pull requests", "Project Settings › Repositories › the repository › Security")
        ]
        for (host, kind, permission, location) in expected {
            let text = PermissionRequestMessage.make(request(kind, host)).text
            XCTAssertTrue(text.contains(permission), "\(host.rawValue) \(kind.rawValue): \(permission)")
            XCTAssertTrue(text.contains(location), "\(host.rawValue) \(kind.rawValue): \(location)")
        }
    }

    func testGitHubNamesTheOwner() {
        let text = PermissionRequestMessage.make(request(.manageWebhooks, .github)).text

        XCTAssertTrue(text.contains("Owner: acme"))
        XCTAssertTrue(text.contains("Repository: web"))
        XCTAssertFalse(text.contains("Project:"))
    }

    func testGitLabNamesTheGroupPath() {
        let text = PermissionRequestMessage.make(request(.manageWebhooks, .gitlab)).text

        XCTAssertTrue(text.contains("Group: acme/mobile"))
        XCTAssertTrue(text.contains("Repository: app"))
    }

    func testAzureDevOpsNamesTheOrganizationAndTheProject() {
        let text = PermissionRequestMessage.make(request(.manageWebhooks, .azureDevOps)).text

        XCTAssertTrue(text.contains("Organization: fabrikam"))
        XCTAssertTrue(text.contains("Project: Fabrikam"))
        XCTAssertTrue(text.contains("Repository: api"))
    }

    func testTheEnvironmentIsNamedOnlyWhenKnown() {
        XCTAssertTrue(PermissionRequestMessage.make(request(.approveDeployments, .github, environment: "production")).text
            .contains("Environment: production"))
        XCTAssertFalse(PermissionRequestMessage.make(request(.approveDeployments, .github)).text.contains("Environment:"))
        XCTAssertFalse(PermissionRequestMessage.make(request(.approveDeployments, .github, environment: "  ")).text.contains("Environment:"))
    }

    func testTheSubjectIsShortAndNamesTheRepository() {
        let message = PermissionRequestMessage.make(request(.manageWebhooks, .github))

        XCTAssertEqual(message.subject, "Permission request: acme/web")
    }

    /// No token, credential, device detail, StackConnect infrastructure or
    /// sign-in explanation: the only link is the App Store's.
    func testNoMessageCarriesForbiddenContent() throws {
        let forbidden = ["token", "Token", "password", "Password", "API key", ".p8", "relay", "Relay", "hook-", "secret",
                         "stackconnect://", "Device:", "App version", "Operating system", "iPhone", "iOS ", "sign in", "Sign in",
                         "log in", "Apple ID", "Keychain", "accountId"]
        let links = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for host in [CodeHostKind.github, .gitlab, .azureDevOps] {
            for kind in CodeHostPermissionKind.allCases {
                let message = PermissionRequestMessage.make(request(kind, host, environment: "production"))
                for word in forbidden {
                    XCTAssertFalse(message.text.contains(word), "\(host.rawValue) \(kind.rawValue) contains \(word)")
                    XCTAssertFalse(message.subject.contains(word), "\(host.rawValue) \(kind.rawValue) subject contains \(word)")
                }
                let urls = links.matches(in: message.text, range: NSRange(message.text.startIndex..., in: message.text))
                    .compactMap(\.url?.absoluteString)
                XCTAssertEqual(urls, [appStoreLink], "\(host.rawValue) \(kind.rawValue)")
            }
        }
    }

    // MARK: - Request

    func testARequestFromARepositoryIdKeepsItsHostAndPath() throws {
        let request = try XCTUnwrap(CodeHostPermissionRequest(kind: .approveDeployments, repositoryId: "gitlab:acme/mobile/app",
                                                              environment: "staging"))

        XCTAssertEqual(request.host, .gitlab)
        XCTAssertEqual(request.repositoryPath, "acme/mobile/app")
        XCTAssertEqual(request.environment, "staging")
        XCTAssertNil(CodeHostPermissionRequest(kind: .approveDeployments, repositoryId: "bitbucket:acme/app"))
        XCTAssertNil(CodeHostPermissionRequest(kind: .approveDeployments, repositoryId: "github:"))
    }

    func testTheUserInfoRoundTripsWithDisplayValuesOnly() throws {
        let request = request(.approveDeployments, .azureDevOps, environment: "prod")

        XCTAssertEqual(Set(request.userInfo.keys), ["kind", "host", "repository", "environment"])
        XCTAssertEqual(CodeHostPermissionRequest(userInfo: request.userInfo), request)
        XCTAssertNil(CodeHostPermissionRequest(userInfo: ["kind": "nope", "host": "github", "repository": "a/b"]))
    }

    // MARK: - Which errors offer it

    func testOnlyWebhookPermissionErrorsAskForTheWebhookPermission() {
        XCTAssertEqual(CIWebhookError.missingPermission(.github).permissionKind, .manageWebhooks)
        XCTAssertEqual(CIWebhookError.missingPermission(.gitlab).permissionKind, .manageWebhooks)
        XCTAssertEqual(CIWebhookError.missingProjectPermission(.azureDevOps).permissionKind, .manageWebhooks)
        let others: [CIWebhookError] = [
            .hostNotSupported(.gitlab), .missingCredentials, .invalidToken(.github), .rejected(.github),
            .codeHost(.server(statusCode: 500), .github), .codeHost(.offline, .gitlab), .relay(.offline)
        ]
        for error in others {
            XCTAssertNil(error.permissionKind, "\(error)")
        }
    }

    func testAWebhookErrorRequestNamesItsRepository() {
        let repository = CodeRepository(host: .gitlab, externalId: "1", fullPath: "acme/mobile/app", name: "app", visibility: .private)

        XCTAssertEqual(CIWebhookError.missingPermission(.gitlab).permissionRequest(for: repository),
                       CodeHostPermissionRequest(kind: .manageWebhooks, host: .gitlab, repositoryPath: "acme/mobile/app"))
        XCTAssertNil(CIWebhookError.rejected(.gitlab).permissionRequest(for: repository))
    }

    func testOnlyANotAllowedReviewAsksToBeAnApprover() {
        XCTAssertEqual(DeploymentReviewOutcome.notAllowed.permissionKind, .approveDeployments)
        let others: [DeploymentReviewOutcome] = [
            .reviewed(count: 1), .alreadyDecided, .unreachable, .unavailable, .manualActionOnly,
            .selfApprovalNotAllowed, .approvedJobNotStarted
        ]
        for outcome in others {
            XCTAssertNil(outcome.permissionKind, "\(outcome)")
        }
    }

    func testCodeBrowsingWritesAskForTheirRoleButTokenScopesDoNot() {
        let repository = CodeRepository(host: .github, externalId: "1", fullPath: "acme/web", name: "web", visibility: .private)

        XCTAssertEqual(CodeWritePurpose.ci.permissionRequest(for: repository)?.kind, .runPipelines)
        XCTAssertEqual(CodeWritePurpose.pullRequests.permissionRequest(for: repository)?.kind, .reviewPullRequests)
        XCTAssertEqual(CodeWritePurpose.review.permissionRequest(for: repository)?.kind, .reviewPullRequests)
        XCTAssertEqual(CodeWritePurpose.merge.permissionRequest(for: repository)?.kind, .mergePullRequests)
        XCTAssertEqual(CodeWritePurpose.merge.permissionRequest(for: repository)?.repositoryPath, "acme/web")
        XCTAssertNil(CodeWritePurpose.push.permissionRequest(for: repository), "Azure DevOps token scopes: the person's own fix")
        XCTAssertNil(CodeWritePurpose.ci.permissionRequest(for: nil))
    }

    // MARK: - Deployment review notice

    func testARefusedReviewNoticeCarriesTheRequestAndTheAskAnAdminCategory() throws {
        let review = DeploymentReviewRequest(accountId: "code.1", repositoryId: "github:acme/web", runId: "42",
                                             environment: "production", state: .approved)
        let request = try XCTUnwrap(LocalDeploymentReviewNotifier.permissionRequest(for: .notAllowed, request: review))

        XCTAssertEqual(request, CodeHostPermissionRequest(kind: .approveDeployments, host: .github, repositoryPath: "acme/web",
                                                          environment: "production"))
        let link = DeepLink.pipelineRun(accountId: "code.1", repositoryId: "github:acme/web", runId: "42")
        let userInfo = LocalDeploymentReviewNotifier.userInfo(link: link, permissionRequest: request)

        XCTAssertEqual(userInfo["deeplink"] as? String, link.url.absoluteString)
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: userInfo, actionIdentifier: PushNotificationCategory.askAdminAction),
                       .sharePermissionRequest(request))
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: userInfo, actionIdentifier: UNNotificationDefaultActionIdentifier),
                       .open(link.url), "A tap still opens the run")
    }

    func testOtherRefusedReviewsCarryNoRequest() {
        let review = DeploymentReviewRequest(accountId: "code.1", repositoryId: "gitlab:acme/app", runId: "7",
                                             environment: nil, state: .approved)

        XCTAssertNil(LocalDeploymentReviewNotifier.permissionRequest(for: .unreachable, request: review))
        XCTAssertNil(LocalDeploymentReviewNotifier.permissionRequest(for: .selfApprovalNotAllowed, request: review))
        let userInfo = LocalDeploymentReviewNotifier.userInfo(link: .repository(accountId: "code.1", repositoryId: "gitlab:acme/app"),
                                                             permissionRequest: nil)
        XCTAssertNil(userInfo[LocalDeploymentReviewNotifier.permissionRequestKey])
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: userInfo, actionIdentifier: PushNotificationCategory.askAdminAction), .none)
    }

    func testTheAskAnAdminCategoryOpensTheApp() throws {
        let category = try XCTUnwrap(PushNotificationCategory.all.first { $0.identifier == PushNotificationCategory.deployReviewDenied })

        XCTAssertEqual(category.actions.map(\.identifier), [PushNotificationCategory.askAdminAction])
        XCTAssertTrue(category.actions[0].options.contains(.foreground), "The share sheet needs the app")
    }

    // MARK: - Analytics

    func testTheTapIsTrackedWithTheHostAndPermissionButNeverTheMessage() throws {
        let analytics = MockAnalyticsTracker()
        let request = request(.manageWebhooks, .azureDevOps)

        StackTrackShareTapModifier.trackTap(.sharePermissionRequest, parameters: StackPermissionRequestShareLink.analyticsParameters(request),
                                            on: .pushSettingsAzureDevOps, with: analytics)

        let event = try XCTUnwrap(analytics.taps(of: .sharePermissionRequest).first)
        XCTAssertEqual(event.parameters, [
            "button_name": .string("share_permission_request"),
            "screen_name": .string("push_settings_azure_devops"),
            "kind": .string(CodeHostKind.azureDevOps.providerType.rawValue),
            "permission": .string("manage_webhooks")
        ])
    }

    func testTheNotificationActionTracksTheTapAndShowsTheShareSheet() throws {
        let analytics = MockAnalyticsTracker()
        let presenter = PermissionRequestSharePresenter(analytics: analytics)
        let request = request(.approveDeployments, .github, environment: "production")

        presenter.share(request)

        XCTAssertEqual(presenter.pending?.request, request)
        XCTAssertEqual(presenter.pending?.message, PermissionRequestMessage.make(request))
        let event = try XCTUnwrap(analytics.taps(of: .sharePermissionRequest).first)
        XCTAssertEqual(event.parameters["screen_name"], .string("deployment_review_notice"))
        XCTAssertEqual(event.parameters["permission"], .string("approve_deployments"))
    }

    func testAnalyticsValuesAreStableSnakeCase() {
        let raws = [AnalyticsButton.sharePermissionRequest.rawValue, AnalyticsScreen.deploymentReviewNotice.rawValue]
            + CodeHostPermissionKind.allCases.map(\.rawValue)
        for raw in raws {
            XCTAssertNotNil(raw.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), raw)
            XCTAssertLessThanOrEqual(raw.count, FirebaseAnalyticsPayload.maxStringValueLength, raw)
        }
    }
}
