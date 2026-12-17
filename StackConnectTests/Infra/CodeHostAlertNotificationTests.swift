import XCTest
import UserNotifications
@testable import StackConnect

/// The relay's alert pushes (plan `push-subscription.md`, "Phase 3
/// contract"): the `sc` payload, what a tap or an action does, and the
/// registered categories.
final class CodeHostAlertNotificationTests: XCTestCase {

    /// As the relay builds it (`appLink`): each segment percent-encoded,
    /// alphanumerics only, then every "%" encoded again.
    private let link = "stackconnect://pull-request/code%252E1/github%253Ar1b2ns%252Fstack%252Dconnect/42"

    private func alertPush(category: String = "CODE_HOST_ALERT", approval: [String: Any]? = nil) -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": "review_requested", "host": "github", "accountId": "code.1",
                                 "repositoryId": "github:r1b2ns/stack-connect", "deepLink": link]
        if let approval { sc["approval"] = approval }
        return ["aps": ["category": category], "sc": sc]
    }

    // MARK: - Payload

    func testParsesTheScPayload() throws {
        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: alertPush(approval: ["runId": "123", "environment": "production"])))

        XCTAssertEqual(payload.kind, "review_requested")
        XCTAssertEqual(payload.accountId, "code.1")
        XCTAssertEqual(payload.repositoryId, "github:r1b2ns/stack-connect")
        XCTAssertEqual(payload.deepLink?.absoluteString, link)
        XCTAssertEqual(payload.approval, .init(runId: "123", environment: "production"))
    }

    func testApprovalWithoutEnvironmentAndANumericRunId() throws {
        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: alertPush(approval: ["runId": 456])))

        XCTAssertEqual(payload.approval, .init(runId: "456", environment: nil))
    }

    /// A star push (`sc.kind == "star"`): parsed like any alert, and the tap
    /// opens the repository link.
    func testAStarPushOpensItsRepository() throws {
        let repositoryLink = "stackconnect://repository/code%252E1/github%253Ar1b2ns%252Fstack%252Dconnect"
        let push: [AnyHashable: Any] = [
            "aps": ["category": "CODE_HOST_ALERT", "thread-id": "star:github:r1b2ns/stack-connect",
                    "interruption-level": "passive"],
            "sc": ["v": 1, "kind": "star", "host": "github", "accountId": "code.1",
                   "repositoryId": "github:r1b2ns/stack-connect", "deepLink": repositoryLink]
        ]

        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: push))
        XCTAssertEqual(payload.kind, PushAlertCategory.star.rawValue)
        XCTAssertNil(payload.approval)

        let outcome = NotificationResponseRouter.outcome(userInfo: push, actionIdentifier: UNNotificationDefaultActionIdentifier)
        XCTAssertEqual(outcome, .open(URL(string: repositoryLink)!))
        guard case .open(let url) = outcome else { return }
        XCTAssertEqual(DeepLink(url: url), .repository(accountId: "code.1", repositoryId: "github:r1b2ns/stack-connect"))
    }

    /// A kind this app doesn't know (a newer relay) still opens its link.
    func testAnUnknownKindStillOpensItsDeepLink() {
        var push = alertPush()
        var sc = push["sc"] as! [String: Any]
        sc["kind"] = "some_future_kind"
        push["sc"] = sc

        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: push, actionIdentifier: UNNotificationDefaultActionIdentifier),
                       .open(URL(string: link)!))
    }

    func testALocalNotificationHasNoScPayload() {
        XCTAssertNil(CodeHostAlertPayload(userInfo: ["deeplink": "stackconnect://home"]))
    }

    // MARK: - Routing

    func testTappingAnAlertOpensItsDeepLink() {
        let outcome = NotificationResponseRouter.outcome(userInfo: alertPush(), actionIdentifier: UNNotificationDefaultActionIdentifier)

        XCTAssertEqual(outcome, .open(URL(string: link)!))
        guard case .open(let url) = outcome else { return }
        XCTAssertEqual(DeepLink(url: url), .pullRequest(accountId: "code.1", repositoryId: "github:r1b2ns/stack-connect", number: 42))
    }

    func testTappingALocalNotificationStillOpensItsLink() {
        let outcome = NotificationResponseRouter.outcome(userInfo: ["deeplink": "stackconnect://reviews"],
                                                         actionIdentifier: UNNotificationDefaultActionIdentifier)

        XCTAssertEqual(outcome, .open(URL(string: "stackconnect://reviews")!))
    }

    func testAForeignDeepLinkIsNotOpened() {
        var push = alertPush()
        var sc = push["sc"] as! [String: Any]
        sc["deepLink"] = "https://evil.example/x"
        push["sc"] = sc

        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: push, actionIdentifier: UNNotificationDefaultActionIdentifier), .none)
    }

    func testApproveAndRejectBecomeDeploymentReviews() {
        let push = alertPush(category: "DEPLOY_APPROVAL", approval: ["runId": "123"])

        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: push, actionIdentifier: PushNotificationCategory.approveAction),
                       .reviewDeployment(DeploymentReviewRequest(accountId: "code.1", repositoryId: "github:r1b2ns/stack-connect",
                                                                 runId: "123", environment: nil, state: .approved)))
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: push, actionIdentifier: PushNotificationCategory.rejectAction),
                       .reviewDeployment(DeploymentReviewRequest(accountId: "code.1", repositoryId: "github:r1b2ns/stack-connect",
                                                                 runId: "123", environment: nil, state: .rejected)))
    }

    // MARK: - GitLab approval

    private func gitLabApprovalPush(_ approval: [String: Any], host: String? = "gitlab") -> [AnyHashable: Any] {
        var sc: [String: Any] = ["v": 1, "kind": "deployment_approval", "accountId": "gl.1",
                                 "repositoryId": "gitlab:gitlab-org/gitlab-test",
                                 "deepLink": "stackconnect://repository/gl%2E1/gitlab%3Agitlab%2Dorg%2Fgitlab%2Dtest",
                                 "approval": approval]
        if let host { sc["host"] = host }
        return ["aps": ["category": "DEPLOY_APPROVAL"], "sc": sc]
    }

    func testParsesTheGitLabApproval() throws {
        let push = gitLabApprovalPush(["deploymentId": "15", "jobId": "380", "environment": "production", "projectId": "1"])
        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: push))

        XCTAssertEqual(payload.host, "gitlab")
        XCTAssertEqual(payload.approval?.gitLab, GitLabDeploymentTarget(projectId: "1", deploymentId: "15", jobId: "380"))
        XCTAssertEqual(payload.approval?.environment, "production")
    }

    func testGitLabApprovalIdsMayBeNumbersAndTheHostMayBeMissing() throws {
        let push = gitLabApprovalPush(["deploymentId": 15, "jobId": 380, "projectId": 1], host: nil)
        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: push))

        XCTAssertEqual(payload.approval?.gitLab, GitLabDeploymentTarget(projectId: "1", deploymentId: "15", jobId: "380"),
                       "Told apart by deploymentId without sc.host")
        XCTAssertNil(payload.approval?.environment)
    }

    func testAGitLabApprovalWithoutItsProjectIsIgnored() throws {
        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: gitLabApprovalPush(["deploymentId": "15", "jobId": "380"])))

        XCTAssertNil(payload.approval)
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: gitLabApprovalPush(["deploymentId": "15"]),
                                                          actionIdentifier: PushNotificationCategory.approveAction), .none)
    }

    func testGitLabApproveAndRejectBecomeGitLabReviews() {
        let push = gitLabApprovalPush(["deploymentId": "15", "jobId": "380", "environment": "production", "projectId": "1"])
        let target = GitLabDeploymentTarget(projectId: "1", deploymentId: "15", jobId: "380")

        let approve = NotificationResponseRouter.outcome(userInfo: push, actionIdentifier: PushNotificationCategory.approveAction)
        let reject = NotificationResponseRouter.outcome(userInfo: push, actionIdentifier: PushNotificationCategory.rejectAction)

        XCTAssertEqual(approve, .reviewDeployment(DeploymentReviewRequest(accountId: "gl.1", repositoryId: "gitlab:gitlab-org/gitlab-test",
                                                                          runId: "380", environment: "production", state: .approved,
                                                                          gitLab: target)))
        XCTAssertEqual(reject, .reviewDeployment(DeploymentReviewRequest(accountId: "gl.1", repositoryId: "gitlab:gitlab-org/gitlab-test",
                                                                         runId: "380", environment: "production", state: .rejected,
                                                                         gitLab: target)))
        guard case .reviewDeployment(let request) = approve else { return }
        XCTAssertEqual(request.host, .gitlab)
    }

    func testAGitHubApprovalHasNoGitLabTarget() throws {
        let payload = try XCTUnwrap(CodeHostAlertPayload(userInfo: alertPush(category: "DEPLOY_APPROVAL", approval: ["runId": "123"])))

        XCTAssertNil(payload.approval?.gitLab)
    }

    @MainActor
    func testGitLabRepositoryIdsResolveByPath() throws {
        let repository = try XCTUnwrap(CodeHostDeepLinkResolver.repository(fromId: "gitlab:group/sub/app"))

        XCTAssertEqual(repository.host, .gitlab)
        XCTAssertEqual(repository.fullPath, "group/sub/app")
        XCTAssertEqual(repository.name, "app")
        XCTAssertEqual(repository.externalId, "group%2Fsub%2Fapp", "GitLab's API takes the encoded path for the id")
        XCTAssertEqual(repository.id, "gitlab:group/sub/app")
        XCTAssertNil(CodeHostDeepLinkResolver.repository(fromId: "gitlab:app"))
        XCTAssertNil(CodeHostDeepLinkResolver.repository(fromId: "azureDevOps:org/app"))
        XCTAssertNil(CodeHostDeepLinkResolver.repository(fromId: "github:a/b/c"))
    }

    func testAnActionWithoutApprovalDoesNothing() {
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: alertPush(), actionIdentifier: PushNotificationCategory.approveAction), .none)
    }

    func testDismissDoesNothing() {
        XCTAssertEqual(NotificationResponseRouter.outcome(userInfo: alertPush(), actionIdentifier: UNNotificationDismissActionIdentifier), .none)
    }

    // MARK: - Categories

    func testCategoriesMatchTheContract() throws {
        let categories = PushNotificationCategory.all
        let alert = try XCTUnwrap(categories.first { $0.identifier == "CODE_HOST_ALERT" })
        XCTAssertTrue(alert.actions.isEmpty)
        let approval = try XCTUnwrap(categories.first { $0.identifier == "DEPLOY_APPROVAL" })
        XCTAssertEqual(approval.actions.map(\.identifier), [PushNotificationCategory.approveAction, PushNotificationCategory.rejectAction])
        XCTAssertTrue(approval.actions.allSatisfy { $0.options.contains(.authenticationRequired) })
        XCTAssertFalse(approval.actions.contains { $0.options.contains(.foreground) }, "Reviews run in the background")
        XCTAssertTrue(approval.actions[1].options.contains(.destructive))
        XCTAssertFalse(approval.actions[0].options.contains(.destructive))
    }

    // MARK: - Strings

    /// Every loc-key of the contract is a key of the app's string catalog,
    /// verbatim: iOS looks the push text up by it.
    func testEveryContractLocKeyIsInTheStringCatalog() {
        let keys = [
            "Review requested", "%1$@ asked you to review #%2$@: %3$@",
            "PR approved", "%1$@ approved #%2$@: %3$@",
            "Changes requested", "%1$@ requested changes on #%2$@: %3$@",
            "PR merged", "%1$@ merged #%2$@: %3$@",
            "New comment on #%1$@", "%1$@: %2$@",
            "Check failed on #%1$@", "%1$@ failed on %2$@",
            "CI failed on %1$@", "%1$@ #%2$@ failed",
            "Deployed to %1$@", "%1$@ by %2$@", "Deployment to %1$@ failed",
            "Deploy waiting for approval", "%1$@ is waiting for approval (%2$@)",
            "Release %1$@ published", "Security alert: %1$@", "%1$@",
            "New star", "%1$@ starred it · ⭐ %2$@",
            "New stars: %1$@", "%1$@ and others starred it · ⭐ %2$@"
        ]
        let missing = "__missing__"
        for key in keys {
            let value = Bundle.main.localizedString(forKey: key, value: missing, table: "Localizable")
            XCTAssertNotEqual(value, missing, key)
            XCTAssertEqual(String(format: value, "a", "b", "c").isEmpty, false, key)
        }
        let english = Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
        XCTAssertEqual(english?.localizedString(forKey: "%1$@ asked you to review #%2$@: %3$@", value: missing, table: "Localizable"),
                       "%1$@ asked you to review #%2$@: %3$@")
    }
}

/// `CodeHostDeepLinkResolver` and the handler: the alert pushes' pull
/// request and repository links, with the flags OFF and what they name
/// missing.
@MainActor
final class CodeHostAlertDeepLinkTests: XCTestCase {

    @MainActor
    private final class Navigator: HomeRootNavigating {
        enum Call: Equatable { case home, route(HomeRoute) }
        private(set) var calls: [Call] = []
        func showHome() { calls.append(.home) }
        func showAllReviews() {}
        func showNetworkAudit() {}
        func show(_ route: HomeRoute) { calls.append(.route(route)) }
        func showAccount(_ account: AccountModel, section: RootAccountSection, routes: [HomeRoute]) {}
    }

    private var storage: MockPersistentStorable!
    private var navigator: Navigator!
    private let account = CodeHostFixtures.account(.github, id: "code.1")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        navigator = Navigator()
        try await storage.save(account, id: account.id)
    }

    private func flags(browsing: Bool = true) -> FeatureFlags {
        .testing([.codeBrowsing: browsing])
    }

    private func resolver(_ flags: FeatureFlags) -> CodeHostDeepLinkResolver {
        CodeHostDeepLinkResolver(storage: storage, featureFlags: flags)
    }

    private var expectedAccount: AccountModel {
        var account = account
        account.fillMissingRules()
        return account
    }

    // MARK: - Links

    func testNewLinksRoundTrip() {
        let links: [DeepLink] = [
            .pullRequest(accountId: "code.1", repositoryId: "github:r1b2ns/stack-connect", number: 42),
            .repository(accountId: "code.1", repositoryId: "github:r1b2ns/stack-connect"),
            .pullRequest(accountId: "6F1C-UUID", repositoryId: "github:org/repo.with-dots_and spaces", number: 7)
        ]
        for link in links {
            XCTAssertEqual(DeepLink(url: link.url), link, "\(link)")
        }
    }

    func testParsesLinksAsTheRelayBuildsThem() {
        // The relay's `appLink`: each segment percent-encoded, alphanumerics
        // only, then "%" → "%25" (its tests' expectations, verbatim).
        XCTAssertEqual(DeepLink(url: URL(string: "stackconnect://pull-request/A%252D1/github%253Ar1b2ns%252Fstack%252Dconnect/42")!),
                       .pullRequest(accountId: "A-1", repositoryId: "github:r1b2ns/stack-connect", number: 42))
        XCTAssertEqual(DeepLink(url: URL(string: "stackconnect://repository/code%252E1/github%253Ar1b2ns%252Fstack%252Dconnect")!),
                       .repository(accountId: "code.1", repositoryId: "github:r1b2ns/stack-connect"))
        XCTAssertEqual(DeepLink(url: URL(string: "stackconnect://pull-request/0B6F4C2E%252D1A7D%252D4E39%252D9C51%252D2D8E4F6A7B90/gitlab%253Agitlab%252Dorg%252Fgitlab%252Dtest/1")!),
                       .pullRequest(accountId: "0B6F4C2E-1A7D-4E39-9C51-2D8E4F6A7B90", repositoryId: "gitlab:gitlab-org/gitlab-test", number: 1))
    }

    func testRejectsIncompleteOrNonNumericPullRequestLinks() {
        XCTAssertNil(DeepLink(url: URL(string: "stackconnect://pull-request/a/b")!))
        XCTAssertNil(DeepLink(url: URL(string: "stackconnect://pull-request/a/b/abc")!))
        XCTAssertNil(DeepLink(url: URL(string: "stackconnect://repository/a")!))
    }

    func testAnalyticsDestinations() {
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.pullRequest(accountId: "a", repositoryId: "b", number: 1).url), .pullRequest)
        XCTAssertEqual(AnalyticsDeepLinkDestination(url: DeepLink.repository(accountId: "a", repositoryId: "b").url), .repository)
    }

    // MARK: - Routes

    func testPullRequestOpensItsDetailFromTheRepositoryIdAlone() async {
        let route = await resolver(flags()).route(for: .pullRequest(accountId: "code.1", repositoryId: "github:octo/hello", number: 42))

        guard case let .codePullRequestDetail(pull, repository, routedAccount, _)? = route else {
            return XCTFail("Expected the pull request detail, got \(String(describing: route))")
        }
        XCTAssertEqual(pull.number, 42)
        XCTAssertEqual(repository.id, "github:octo/hello")
        XCTAssertEqual(repository.fullPath, "octo/hello")
        XCTAssertEqual(routedAccount.id, "code.1")
    }

    func testPullRequestUsesTheStoredRepositoryAndRow() async throws {
        var stored = CodeHostFixtures.repository(.github, path: "octo/hello")
        stored.defaultBranch = "trunk"
        let pull = CodePullRequest(number: 42, title: "Fix login", author: "mona", createdAt: nil, webURL: nil, isDraft: false,
                                   sourceBranch: "fix", targetBranch: "trunk")
        try await storage.save(CodeHostRepositorySnapshot(accountId: "code.1", repository: stored, runs: [], pullRequests: [pull], tags: [],
                                                          tagsFirstSeenAt: [:], fetchedAt: Date()),
                               id: CodeHostRepositorySnapshot.storageId(accountId: "code.1", repositoryId: stored.id))

        let route = await resolver(flags()).route(for: .pullRequest(accountId: "code.1", repositoryId: stored.id, number: 42))

        XCTAssertEqual(route, .codePullRequestDetail(pull: pull, repository: stored, account: expectedAccount))
    }

    func testPullRequestOpensTheRepositoryWhilePullRequestReviewsAreOff() async {
        let route = await resolver(flags(browsing: false)).route(for: .pullRequest(accountId: "code.1", repositoryId: "github:octo/hello", number: 42))

        guard case let .codeRepositoryDetail(repository, _)? = route else {
            return XCTFail("Expected the repository, got \(String(describing: route))")
        }
        XCTAssertEqual(repository.id, "github:octo/hello")
    }

    func testRepositoryLinkOpensTheRepositoryFromTheStoredList() async throws {
        let stored = CodeHostFixtures.repository(.github, path: "octo/hello", id: "999")
        try await storage.save(CodeRepositoryListCache(accountId: "code.1", repositories: [stored], fetchedAt: Date()),
                               id: CodeRepositoryListCache.storageId(accountId: "code.1"))

        let route = await resolver(flags()).route(for: .repository(accountId: "code.1", repositoryId: stored.id))

        XCTAssertEqual(route, .codeRepositoryDetail(repository: stored, account: expectedAccount))
    }

    func testUnknownAccountOrAnotherHostResolvesToNothing() async {
        let unknown = await resolver(flags()).route(for: .repository(accountId: "gone", repositoryId: "github:octo/hello"))
        let otherHost = await resolver(flags()).route(for: .repository(accountId: "code.1", repositoryId: "gitlab:group/app"))

        XCTAssertNil(unknown)
        XCTAssertNil(otherHost)
    }

    // MARK: - Handler

    func testHandlerOpensTheRouteWithTheFlagOn() async {
        let handler = HomeDeepLinkHandler(navigator: navigator, storage: storage, featureFlags: flags())

        await handler.openCodeHost(.repository(accountId: "code.1", repositoryId: "github:octo/hello"))

        XCTAssertEqual(navigator.calls.count, 1)
        guard case .route(.codeRepositoryDetail)? = navigator.calls.first else { return XCTFail("\(navigator.calls)") }
    }

    func testHandlerFallsBackToTheHome() async {
        let handler = HomeDeepLinkHandler(navigator: navigator, storage: storage, featureFlags: flags())

        await handler.openCodeHost(.pullRequest(accountId: "gone", repositoryId: "github:octo/hello", number: 1))

        XCTAssertEqual(navigator.calls, [.home])
    }

    /// Regression: the alert links are no longer behind a feature flag.
    /// With no flag set, a repository link opens the repository.
    func testLinksOpenWithNoFlagSet() async {
        let handler = HomeDeepLinkHandler(navigator: navigator, storage: storage, featureFlags: .testing([:]))

        await handler.openCodeHost(.repository(accountId: "code.1", repositoryId: "github:octo/hello"))

        guard case .route(.codeRepositoryDetail)? = navigator.calls.first else { return XCTFail("\(navigator.calls)") }
    }
}
