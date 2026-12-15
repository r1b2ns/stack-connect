import XCTest
@testable import StackConnect

/// `AccountCascadeDeleter`'s progress (the account deletion screen): the
/// plan per provider, the order and states of the steps, and the result.
@MainActor
final class AccountCascadeDeleterProgressTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var events: [AccountDeletionEvent] = []

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        events = []
    }

    override func tearDown() async throws {
        storage = nil
        keychain = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    @discardableResult
    private func delete(
        _ account: AccountModel,
        ci: (any CIPushSubscriptionManaging)? = nil,
        appStorePush: (any AppStorePushManaging)? = nil,
        googleAuth: (any GoogleAuthServicing)? = nil
    ) async throws -> AccountDeletionResult {
        try await AccountCascadeDeleter.delete(
            account, storage: storage, keychain: keychain,
            googleAuth: googleAuth,
            appleSessionStatus: MockAppleSessionStatus(),
            ciPushSubscriptions: ci, appStorePush: appStorePush, googlePlayRevenue: nil
        ) { [weak self] event in self?.events.append(event) }
    }

    private var plan: AccountDeletionPlan? {
        events.compactMap { event -> AccountDeletionPlan? in
            if case .planned(let plan) = event { return plan }
            return nil
        }.first
    }

    private var stepEvents: [String] {
        events.compactMap { event -> String? in
            if case .step(let step, let state) = event { return "\(step.rawValue).\(state.rawValue)" }
            return nil
        }
    }

    private func seedApple(_ account: AccountModel, apps: Int, versionsPerApp: Int) async throws {
        try await storage.save(account, id: account.id)
        keychain.setObject(AppleCredentials(issuerID: "i", privateKeyID: "k", privateKey: "p"), forKey: "credentials.\(account.id)")
        for appIndex in 0..<apps {
            let app = AppModel(id: "app\(appIndex)", name: "App", bundleId: "com.app\(appIndex)", accountId: account.id)
            try await storage.save(app, id: "\(account.id).\(app.id)")
            for versionIndex in 0..<versionsPerApp {
                let version = AppStoreVersionModel(id: "v\(appIndex)-\(versionIndex)", appId: app.id)
                try await storage.save(version, id: "version.\(version.id)")
            }
        }
    }

    // MARK: - Plan per provider

    func testAppStoreConnectPlanCountsAppsAndVersionsWithoutPush() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await seedApple(account, apps: 2, versionsPerApp: 3)

        let result = try await delete(account)

        XCTAssertEqual(plan?.steps, [.preparing, .removingItems, .clearingCache, .unlinkingProjects, .removingAccount, .deletingCredentials])
        XCTAssertEqual(plan?.itemCount, 2)
        XCTAssertEqual(plan?.versionCount, 6)
        XCTAssertNil(plan?.signOut)
        XCTAssertEqual(result.itemCount, 2)
        XCTAssertTrue(result.credentialsDeleted)
        XCTAssertTrue(result.leftovers.isEmpty)
    }

    func testAppStoreConnectWithPushWebhooksTurnsThemOff() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await seedApple(account, apps: 1, versionsPerApp: 0)
        let push = MockAppStorePushService()
        push.items = [.fixture(hookId: "a", accountId: account.id), .fixture(hookId: "b", accountId: account.id, appId: "app-2"),
                      .fixture(hookId: "c", accountId: "other")]

        let result = try await delete(account, appStorePush: push)

        XCTAssertEqual(plan?.steps.contains(.turningOffPush), true)
        XCTAssertEqual(plan?.pushTargetCount, 2)
        XCTAssertEqual(result.webhookCount, 2)
        XCTAssertEqual(result.webhooksRemoved, 2)
    }

    func testCodeHostWithoutPushHasNoPushStep() async throws {
        let github = AccountModel(name: "Octo", providerType: .github)
        try await storage.save(github, id: github.id)

        try await delete(github, ci: MockCIPushSubscriptionService())

        XCTAssertEqual(plan?.steps, [.preparing, .removingItems, .clearingCache, .unlinkingProjects, .removingAccount, .deletingCredentials])
    }

    func testCodeHostWithPushReportsALeftoverWebhookAsAWarning() async throws {
        let github = AccountModel(name: "Octo", providerType: .github)
        try await storage.save(github, id: github.id)
        let ci = MockCIPushSubscriptionService()
        ci.items = [.fixture(accountId: github.id, path: "acme/one", hookId: "h1"),
                    .fixture(accountId: github.id, path: "acme/two", hookId: "h2")]
        let leftover = AccountDeletionLeftover(name: "acme/two", settingsURL: URL(string: "https://github.com/acme/two/settings/hooks"),
                                               isDisconnected: true)
        ci.removalReport = PushHookRemovalReport(total: 2, leftovers: [leftover])

        let result = try await delete(github, ci: ci)

        XCTAssertEqual(plan?.steps, [.preparing, .removingItems, .clearingCache, .unlinkingProjects, .turningOffPush,
                                     .removingAccount, .deletingCredentials])
        XCTAssertEqual(plan?.pushTargetCount, 2)
        XCTAssertTrue(stepEvents.contains("turningOffPush.warning"))
        XCTAssertEqual(result.leftovers, [leftover])
        XCTAssertEqual(result.webhooksRemoved, 1)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertTrue(accounts.isEmpty, "A leftover webhook never stops the deletion")
    }

    func testGooglePlayWithAGoogleLoginSignsOutWhenNoOtherAccountUsesIt() async throws {
        let account = AccountModel(name: "Play", providerType: .googlePlay, authMethod: .googleSignIn)
        try await storage.save(account, id: account.id)
        keychain.setObject(GooglePlayCredentials(googleLoginId: "user-1"), forKey: "credentials.\(account.id)")
        try await storage.save([GooglePlayAppItem(id: "com.a", packageName: "com.a", title: nil, isManuallyAdded: true),
                                GooglePlayAppItem(id: "com.b", packageName: "com.b", title: nil, isManuallyAdded: true)],
                               id: GooglePlayAppItem.cacheKey(accountId: account.id))
        let googleAuth = MockGoogleAuthService()

        try await delete(account, googleAuth: googleAuth)

        XCTAssertEqual(plan?.steps, [.preparing, .removingItems, .clearingCache, .unlinkingProjects, .removingAccount,
                                     .deletingCredentials, .signingOut])
        XCTAssertEqual(plan?.signOut, .google)
        XCTAssertEqual(plan?.itemCount, 2)
        XCTAssertEqual(googleAuth.signOutCalls, ["user-1"])
    }

    func testAGoogleLoginStillUsedByAnotherAccountIsNotPlannedForSignOut() async throws {
        let account = AccountModel(name: "Play", providerType: .googlePlay, authMethod: .googleSignIn)
        let other = AccountModel(name: "Fire", providerType: .firebase, authMethod: .googleSignIn)
        try await storage.save(account, id: account.id)
        try await storage.save(other, id: other.id)
        keychain.setObject(GooglePlayCredentials(googleLoginId: "user-1"), forKey: "credentials.\(account.id)")
        keychain.setObject(FirebaseCredentials(googleLoginId: "user-1"), forKey: "credentials.\(other.id)")

        try await delete(account, googleAuth: MockGoogleAuthService())

        XCTAssertNil(plan?.signOut)
        XCTAssertEqual(plan?.steps.contains(.signingOut), false)
    }

    func testFirebaseHasNoItemsStep() async throws {
        let account = AccountModel(name: "Fire", providerType: .firebase)
        try await storage.save(account, id: account.id)

        try await delete(account)

        XCTAssertEqual(plan?.steps, [.preparing, .clearingCache, .unlinkingProjects, .removingAccount, .deletingCredentials])
    }

    // MARK: - Order and states

    func testStepsRunInOrderEachActiveThenDone() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await seedApple(account, apps: 1, versionsPerApp: 1)

        try await delete(account)

        XCTAssertEqual(stepEvents, [
            "preparing.active", "preparing.done",
            "removingItems.active", "removingItems.done",
            "clearingCache.active", "clearingCache.done",
            "unlinkingProjects.active", "unlinkingProjects.done",
            "turningOffPush.active", "turningOffPush.done",
            "removingAccount.active", "removingAccount.done",
            "deletingCredentials.active", "deletingCredentials.done",
            "signingOut.active", "signingOut.done"
        ])
        // The plan comes once the reads are done, before anything is deleted.
        let planIndex = events.firstIndex { if case .planned = $0 { return true } else { return false } }
        let preparingDone = events.firstIndex(of: .step(.preparing, .done))
        XCTAssertNotNil(planIndex)
        XCTAssertLessThan(planIndex ?? .max, preparingDone ?? .min)
    }

    /// Regression guard: the existing error semantics are kept, and the
    /// failing step is reported.
    func testAFailedAccountDeleteReportsTheStepFailedAndKeepsTheCredentials() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await seedApple(account, apps: 1, versionsPerApp: 0)
        await storage.failDelete(AccountModel.self, id: account.id)

        do {
            try await delete(account)
            XCTFail("The account delete failure propagates")
        } catch {}

        XCTAssertEqual(stepEvents.suffix(2), ["removingAccount.active", "removingAccount.failed"])
        let credentials: AppleCredentials? = keychain.object(forKey: "credentials.\(account.id)")
        XCTAssertNotNil(credentials)
    }

    func testAFailedReadReportsPreparingFailedBeforeAnythingIsDeleted() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await seedApple(account, apps: 1, versionsPerApp: 0)
        await storage.failFetchAll(AppModel.self)

        do {
            try await delete(account)
            XCTFail("A read failure propagates")
        } catch {}

        XCTAssertEqual(stepEvents, ["preparing.active", "preparing.failed"])
        XCTAssertNil(plan)
        let accounts = try await storage.fetchAll(AccountModel.self)
        XCTAssertEqual(accounts.count, 1)
    }

    func testProjectLinksRemovedAreCounted() async throws {
        let account = AccountModel(name: "Team", providerType: .apple)
        try await seedApple(account, apps: 0, versionsPerApp: 0)
        let store = StackProjectStore.store(for: storage, notificationCenter: NotificationCenter())
        _ = try await store.create(name: "One", items: [.appStoreApp(accountId: account.id, appId: "a"),
                                                       .appStoreApp(accountId: account.id, appId: "b")])

        let result = try await delete(account)

        XCTAssertEqual(result.projectLinksRemoved, 2)
    }

    // MARK: - Webhook settings pages

    func testWebhookSettingsPagesPerHost() {
        func repository(_ host: CodeHostKind, _ web: String) -> CodeRepository {
            CodeRepository(host: host, externalId: "1", fullPath: "acme/app", name: "app", defaultBranch: "main",
                           webURL: URL(string: web), visibility: .private)
        }
        XCTAssertEqual(CodeHostKind.github.webhookSettingsURL(for: repository(.github, "https://github.com/acme/app"))?.absoluteString,
                       "https://github.com/acme/app/settings/hooks")
        XCTAssertEqual(CodeHostKind.gitlab.webhookSettingsURL(for: repository(.gitlab, "https://gitlab.com/acme/app"))?.absoluteString,
                       "https://gitlab.com/acme/app/-/hooks")
        XCTAssertEqual(CodeHostKind.azureDevOps.webhookSettingsURL(
            for: repository(.azureDevOps, "https://dev.azure.com/org/Project/_git/app"))?.absoluteString,
                       "https://dev.azure.com/org/Project/_settings/serviceHooks")
        XCTAssertNil(CodeHostKind.github.webhookSettingsURL(
            for: CodeRepository(host: .github, externalId: "1", fullPath: "a/b", name: "b", visibility: .private)))
    }
}
