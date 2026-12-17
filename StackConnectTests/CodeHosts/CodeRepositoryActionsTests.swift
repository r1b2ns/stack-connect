import XCTest
import Combine
import StackProtocols
@testable import StackConnect

/// The repository home's actions (plan `code-repositories-and-feed.md`,
/// phase 4): optimistic star / watch with rollback, the read-only path, the
/// flags and Azure DevOps hiding Star / Watch, the fork sheet's states and
/// polling, Add to Project, the home handing its extras over, and the fake
/// data mode's writes. No network.
@MainActor
final class CodeRepositoryActionsTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var notifications: NotificationCenter!
    private var accessCache: CodeHostWriteAccessCache!
    private var flagChanges: PassthroughSubject<Void, Never>!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        notifications = NotificationCenter()
        accessCache = CodeHostWriteAccessCache(notificationCenter: notifications)
        flagChanges = PassthroughSubject()
        FakeCodeDiscoveryWriteStore.shared.reset()
    }

    override func tearDown() async throws {
        FakeCodeDiscoveryWriteStore.shared.reset()
        storage = nil
        keychain = nil
        analytics = nil
        notifications = nil
        accessCache = nil
        flagChanges = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func account(_ host: CodeHostKind) -> AccountModel {
        let provider: ProviderType
        switch host {
        case .github:      provider = .github
        case .gitlab:      provider = .gitlab
        case .azureDevOps: provider = .azureDevOps
        }
        let account = CodeHostFixtures.account(provider, id: "acc-\(host.rawValue)")
        CodeHostCredentials(host: host, token: "t", organization: host == .azureDevOps ? "org" : nil)
            .save(accountId: account.id, keychain: keychain)
        return account
    }

    private func repository(_ host: CodeHostKind) -> CodeRepository {
        switch host {
        case .azureDevOps:
            return CodeRepository(host: .azureDevOps, externalId: "repo-1", fullPath: "org/Mobile/Trailhead", name: "Trailhead",
                                  defaultBranch: "main", webURL: nil, visibility: .private, lastActivityAt: nil, summary: nil)
        case .github, .gitlab:
            return CodeHostFixtures.repository(host, path: "octocat/hello", id: "1", branch: "main")
        }
    }

    private func flags(discovery: Bool = true, projects: Bool = false) -> FeatureFlags {
        FeatureFlags.testing([.codeBrowsing: true, .codeDiscovery: discovery, .projects: projects])
    }

    private func makeRunner(_ host: CodeHostKind, writer: MockDiscoveryWriterProvider) -> CodeDiscoveryWriteRunner {
        CodeDiscoveryWriteRunner(account: account(host), repository: repository(host), keychain: keychain, analytics: analytics,
                                 providers: MockDiscoveryWriterFactory(provider: writer), accessCache: accessCache)
    }

    private func makeCenter(_ host: CodeHostKind = .github, writer: MockDiscoveryWriterProvider? = nil,
                            flags: FeatureFlags? = nil, projectStore: (any StackProjectStoring)? = nil) -> CodeRepositoryActionCenter {
        let writer = writer ?? MockDiscoveryWriterProvider(host: host)
        return CodeRepositoryActionCenter(runner: makeRunner(host, writer: writer), featureFlags: flags ?? self.flags(),
                                          projectStore: projectStore, notificationCenter: notifications, analytics: analytics,
                                          forkWaiter: CodeForkWaiter(delays: [.zero, .zero, .zero]),
                                          flagChanges: flagChanges.eraseToAnyPublisher())
    }

    private func actions(_ name: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.parameters[AnalyticsParameterKey.actionName] == .string(name.rawValue) }
    }

    private func destination(_ name: String, _ kind: CodeForkDestination.Kind = .organization, disabled: Bool = false,
                             source: Bool = false) -> CodeForkDestination {
        CodeForkDestination(id: name, name: name, kind: kind, isDisabled: disabled, isSource: source)
    }

    // MARK: - Visibility

    func testGitHubAndGitLabShowStarWatchForkAndAzureOnlyFork() {
        for host in [CodeHostKind.github, .gitlab] {
            let state = makeCenter(host).state
            XCTAssertTrue(state.canStar && state.canWatch && state.canFork, "\(host)")
            XCTAssertTrue(state.showsRow)
        }
        let azure = makeCenter(.azureDevOps).state
        XCTAssertFalse(azure.canStar, "No stars on Azure DevOps")
        XCTAssertFalse(azure.canWatch, "No watching on Azure DevOps")
        XCTAssertTrue(azure.canFork)
        XCTAssertTrue(azure.showsRow)
    }

    func testFlagOffHidesTheRowAndFollowsLiveChanges() {
        let flags = flags(discovery: false)
        let sut = makeCenter(flags: flags)
        XCTAssertFalse(sut.state.showsRow)
        sut.toggleStar()
        sut.requestFork()
        XCTAssertNil(sut.fork)
        XCTAssertNil(sut.writeTask, "Nothing sent with the flag OFF")

        flags.setEnabled(true, for: .codeDiscovery)
        flagChanges.send()
        XCTAssertTrue(sut.state.showsRow)
    }

    func testProjectButtonNeedsTheProjectsFlag() {
        XCTAssertFalse(makeCenter(flags: flags(projects: false)).state.showsProject)
        XCTAssertTrue(makeCenter(flags: flags(projects: true)).state.showsProject)
    }

    func testAzureStarAndWatchAreNoOps() async {
        let writer = MockDiscoveryWriterProvider(host: .azureDevOps)
        let sut = makeCenter(.azureDevOps, writer: writer)
        sut.toggleStar()
        sut.toggleWatch()
        XCTAssertNil(sut.writeTask)
        XCTAssertTrue(writer.calls.isEmpty)
    }

    // MARK: - Star / watch

    func testStarIsOptimisticKeptOnSuccessAndTellsTheList() async {
        let writer = MockDiscoveryWriterProvider(host: .github)
        let sut = makeCenter(writer: writer)
        await sut.apply(CodeRepositoryExtras(stars: 10, forks: 2, isStarred: false, isWatching: false))
        let posted = expectation(forNotification: .codeRepositoryDiscoveryDidChange, object: nil, notificationCenter: notifications) {
            ($0.object as? String) == "acc-github"
        }

        sut.toggleStar()

        XCTAssertEqual(sut.state.isStarred, true, "At once")
        XCTAssertEqual(sut.state.stars, 11)
        XCTAssertTrue(sut.state.isStarring)
        await sut.writeTask?.value
        await fulfillment(of: [posted], timeout: 1)
        XCTAssertEqual(sut.state.isStarred, true)
        XCTAssertEqual(sut.state.stars, 11)
        XCTAssertFalse(sut.state.isStarring)
        XCTAssertEqual(writer.calls, ["star:true"])
        XCTAssertEqual(sut.state.applied(to: CodeRepositoryExtras(stars: 10))?.stars, 11, "The header follows")
        let event = try? XCTUnwrap(actions(.starRepository).last)
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.enabled], .bool(true))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.kind], .string(ProviderType.github.rawValue))
    }

    func testUnstarFailureRollsBackAndShowsTheError() async {
        let writer = MockDiscoveryWriterProvider(host: .github)
        writer.starResult = .failure(.server(statusCode: 500))
        let sut = makeCenter(writer: writer)
        await sut.apply(CodeRepositoryExtras(stars: 10, isStarred: true))

        sut.toggleStar()
        XCTAssertEqual(sut.state.isStarred, false)
        XCTAssertEqual(sut.state.stars, 9)
        await sut.writeTask?.value

        XCTAssertEqual(sut.state.isStarred, true, "Rolled back")
        XCTAssertEqual(sut.state.stars, 10)
        XCTAssertNotNil(sut.state.errorMessage)
        XCTAssertFalse(sut.state.tokenFlow.isShowingSheet)
        XCTAssertEqual(actions(.starRepository).last?.parameters[AnalyticsParameterKey.result], .string("failure"))
        sut.dismissError()
        XCTAssertNil(sut.state.errorMessage)
    }

    func testAReadOnlyTokenRollsBackOpensTheSheetAndTheNextTapSkipsTheCall() async {
        let writer = MockDiscoveryWriterProvider(host: .github)
        writer.starResult = .failure(.missingScope)
        let sut = makeCenter(writer: writer)
        await sut.apply(CodeRepositoryExtras(stars: 3, isStarred: false))

        sut.toggleStar()
        await sut.writeTask?.value

        XCTAssertEqual(sut.state.isStarred, false, "Rolled back")
        XCTAssertEqual(sut.state.stars, 3)
        XCTAssertTrue(sut.state.tokenFlow.isShowingSheet, "This token only reads")
        XCTAssertNil(sut.state.errorMessage)
        sut.closeReadOnlySheet(updateToken: false)
        sut.readOnlySheetDidDismiss()

        sut.toggleWatch()
        sut.requestFork()
        XCTAssertEqual(writer.calls, ["star:true"], "Known read-only: no more calls")
        XCTAssertTrue(sut.state.tokenFlow.isShowingSheet)
        XCTAssertNil(sut.fork)
        XCTAssertEqual(sut.state.isWatching, nil, "Nothing changed")

        // A new token: the next tap asks the host again.
        sut.closeReadOnlySheet(updateToken: true)
        sut.readOnlySheetDidDismiss()
        XCTAssertTrue(sut.state.tokenFlow.isShowingTokenUpdate)
        sut.tokenUpdateDidFinish()
        writer.starResult = .success(())
        sut.toggleStar()
        await sut.writeTask?.value
        XCTAssertEqual(writer.calls, ["star:true", "star:true"])
        XCTAssertEqual(sut.state.isStarred, true)
    }

    func testWatchIsOptimisticShowsTheNoteAndRollsBack() async {
        let writer = MockDiscoveryWriterProvider(host: .gitlab)
        let sut = makeCenter(.gitlab, writer: writer)
        await sut.apply(CodeRepositoryExtras(isStarred: true, isWatching: false))

        sut.toggleWatch()
        XCTAssertEqual(sut.state.isWatching, true)
        XCTAssertTrue(sut.state.showsWatchNote, "What watching changes")
        await sut.writeTask?.value
        XCTAssertEqual(writer.calls, ["watch:true"])

        writer.watchResult = .failure(.offline)
        sut.toggleWatch()
        XCTAssertEqual(sut.state.isWatching, false)
        await sut.writeTask?.value
        XCTAssertEqual(sut.state.isWatching, true, "Rolled back")
        XCTAssertNotNil(sut.state.errorMessage)
        XCTAssertEqual(actions(.watchRepository).map { $0.parameters[AnalyticsParameterKey.result] },
                       [.string("success"), .string("failure")])
    }

    func testGitLabStarIsReadFromTheStarredListWhenTheProjectCantSay() async {
        let writer = MockDiscoveryWriterProvider(host: .gitlab)
        writer.starredResult = .success([CodeDiscoveredRepository(repository: repository(.gitlab), extras: .empty)])
        let sut = makeCenter(.gitlab, writer: writer)

        await sut.apply(CodeRepositoryExtras(stars: 4, isStarred: nil, isWatching: true))

        XCTAssertEqual(sut.state.isStarred, true)
        XCTAssertEqual(writer.calls, ["starred"])
    }

    func testGitLabStarStaysNeutralWhenTheStarredListFails() async {
        let writer = MockDiscoveryWriterProvider(host: .gitlab)
        writer.starredResult = .failure(.offline)
        let sut = makeCenter(.gitlab, writer: writer)

        await sut.apply(CodeRepositoryExtras(stars: 4, isStarred: nil))

        XCTAssertNil(sut.state.isStarred)
        sut.toggleStar()
        XCTAssertEqual(sut.state.isStarred, true, "Unknown stars")
        await sut.writeTask?.value
        XCTAssertEqual(writer.calls.last, "star:true")
    }

    // MARK: - Fork sheet

    func testForkSheetLoadsDestinationsAndSkipsTheDisabledOwner() async {
        let writer = MockDiscoveryWriterProvider(host: .github)
        writer.destinationsResult = .success([destination("octocat", .personal, disabled: true), destination("octo-org"),
                                              destination("other-org")])
        let sut = makeCenter(writer: writer)

        sut.requestFork()
        let fork = try? XCTUnwrap(sut.fork)
        await fork?.load()

        let state = fork?.uiState
        XCTAssertEqual(state?.selectedId, "octo-org", "The first one that takes the fork")
        XCTAssertEqual(state?.name, "hello")
        XCTAssertEqual(state?.forkPath, "octo-org/hello")
        XCTAssertTrue(state?.hasDisabledDestination ?? false)
        XCTAssertTrue(state?.supportsDefaultBranchOnly ?? false)
        XCTAssertTrue(state?.canCreate ?? false)
        fork?.select(destination("octocat", .personal, disabled: true))
        XCTAssertEqual(fork?.uiState.selectedId, "octo-org", "A disabled destination can't be picked")
    }

    func testForkCreatesPollsUntilReadyAndCountsTheFork() async {
        let writer = MockDiscoveryWriterProvider(host: .github)
        writer.destinationsResult = .success([destination("octocat", .personal, disabled: true), destination("octo-org")])
        let created = CodeHostFixtures.repository(.github, path: "octo-org/hello-copy", id: "77")
        writer.forkResult = .success(created)
        writer.readinessAnswers = [.success(.creating), .success(.creating), .success(.ready(created))]
        let sut = makeCenter(writer: writer)
        await sut.apply(CodeRepositoryExtras(forks: 2, isStarred: false))
        sut.requestFork()
        let fork = sut.fork!
        await fork.load()
        fork.setName("hello-copy")
        fork.setDefaultBranchOnly(false)

        fork.create()
        XCTAssertEqual(fork.uiState.phase, .creating)
        XCTAssertTrue(fork.uiState.isBusy)
        await fork.createTask?.value

        XCTAssertEqual(fork.uiState.phase, .done(created))
        XCTAssertEqual(writer.calls, ["destinations", "fork:octo-org|hello-copy|false", "readiness", "readiness", "readiness"])
        XCTAssertEqual(sut.state.forks, 3, "One more fork")
        XCTAssertEqual(actions(.forkRepository).last?.parameters[AnalyticsParameterKey.defaultBranchOnly], .bool(false))

        sut.openFork(created)
        XCTAssertNil(sut.fork, "The sheet closes")
        XCTAssertEqual(sut.forkToOpen, created, "The home opens it once the sheet is gone")
        sut.didOpenFork()
        XCTAssertNil(sut.forkToOpen)
    }

    func testForkFailureOffersTryAgainAndEdit() async {
        let writer = MockDiscoveryWriterProvider(host: .github)
        writer.destinationsResult = .success([destination("octo-org")])
        writer.forkResult = .failure(.actionRejected)
        let sut = makeCenter(writer: writer)
        sut.requestFork()
        let fork = sut.fork!
        await fork.load()

        fork.create()
        await fork.createTask?.value
        guard case .failed(let message) = fork.uiState.phase else { return XCTFail("Expected the failure") }
        XCTAssertFalse(message.isEmpty)

        fork.editAfterFailure()
        XCTAssertEqual(fork.uiState.phase, .form)

        writer.forkResult = nil
        fork.create()
        await fork.createTask?.value
        guard case .done = fork.uiState.phase else { return XCTFail("Try Again worked") }
    }

    func testForkFailedImportIsAFailure() async {
        let writer = MockDiscoveryWriterProvider(host: .gitlab)
        writer.destinationsResult = .success([destination("jordan", .personal)])
        writer.readinessAnswers = [.success(.creating), .success(.failed)]
        let sut = makeCenter(.gitlab, writer: writer)
        sut.requestFork()
        let fork = sut.fork!
        await fork.load()

        fork.create()
        await fork.createTask?.value

        guard case .failed = fork.uiState.phase else { return XCTFail("GitLab's failed import") }
    }

    func testForkWithAReadOnlyTokenGoesBackToTheFormWithTheSheet() async {
        let writer = MockDiscoveryWriterProvider(host: .github)
        writer.destinationsResult = .success([destination("octo-org")])
        writer.forkResult = .failure(.missingScope)
        let sut = makeCenter(writer: writer)
        sut.requestFork()
        let fork = sut.fork!
        await fork.load()

        fork.create()
        await fork.createTask?.value

        XCTAssertEqual(fork.uiState.phase, .form)
        XCTAssertTrue(fork.uiState.tokenFlow.isShowingSheet)
        fork.closeReadOnlySheet(updateToken: false)
        fork.readOnlySheetDidDismiss()
        fork.create()
        XCTAssertTrue(fork.uiState.tokenFlow.isShowingSheet, "Known read-only: the sheet at once")
        XCTAssertEqual(writer.calls.filter { $0.hasPrefix("fork:") }.count, 1)
    }

    func testForkDestinationsErrorAndRetry() async {
        let writer = MockDiscoveryWriterProvider(host: .azureDevOps)
        writer.destinationsResult = .failure(.offline)
        let sut = makeCenter(.azureDevOps, writer: writer)
        sut.requestFork()
        let fork = sut.fork!

        await fork.load()
        XCTAssertNotNil(fork.uiState.destinationsError)
        XCTAssertFalse(fork.uiState.canCreate)

        writer.destinationsResult = .success([destination("Mobile", .project, source: true), destination("Backend", .project)])
        await fork.load()
        XCTAssertNil(fork.uiState.destinationsError)
        XCTAssertEqual(fork.uiState.selectedId, "Mobile")
        XCTAssertEqual(fork.uiState.name, "Trailhead-fork", "Another name where the repository is")
        XCTAssertFalse(fork.uiState.supportsDefaultBranchOnly, "Azure DevOps copies every branch")
        XCTAssertEqual(fork.uiState.forkPath, "org/Mobile/Trailhead-fork")

        fork.select(destination("Backend", .project))
        XCTAssertEqual(fork.uiState.name, "Trailhead", "Suggested again while untouched")
        fork.setName("Mine")
        fork.select(destination("Mobile", .project, source: true))
        XCTAssertEqual(fork.uiState.name, "Mine", "A typed name stays")
        fork.setName("a/b")
        XCTAssertFalse(fork.uiState.canCreate, "No slash in a name")
    }

    // MARK: - Fork polling

    func testWaiterPollsUntilReadyRetriesReadErrorsAndStopsOnAFailure() async throws {
        let writer = MockDiscoveryWriterProvider(host: .github)
        let fork = CodeHostFixtures.repository(.github, path: "me/hello", id: "9")
        let ready = CodeHostFixtures.repository(.github, path: "me/hello", id: "9", branch: "dev")
        writer.readinessAnswers = [.success(.creating), .failure(.offline), .success(.ready(ready))]
        let waiter = CodeForkWaiter(delays: [.zero, .zero, .zero, .zero])

        let result = try await waiter.waitUntilReady(fork, writer: writer)

        XCTAssertEqual(result.defaultBranch, "dev")
        XCTAssertEqual(writer.calls, ["readiness", "readiness", "readiness"])

        let failing = MockDiscoveryWriterProvider(host: .gitlab)
        failing.readinessAnswers = [.success(.failed)]
        do {
            _ = try await waiter.waitUntilReady(fork, writer: failing)
            XCTFail("A failed import throws")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .actionRejected)
        }
    }

    func testWaiterHandsBackTheForkStillCreatingOnceTheDelaysRunOut() async throws {
        let writer = MockDiscoveryWriterProvider(host: .github)
        writer.readinessAnswers = [.success(.creating)]
        let fork = CodeHostFixtures.repository(.github, path: "me/hello", id: "9")

        let result = try await CodeForkWaiter(delays: [.zero, .zero]).waitUntilReady(fork, writer: writer)

        XCTAssertEqual(result, fork)
        XCTAssertEqual(writer.calls.count, 3, "The first read, then one per delay")
    }

    // MARK: - Projects

    func testAddToProjectLinksAndUnlinksTheRepository() async throws {
        let store = StackProjectStore(storage: storage, notificationCenter: notifications)
        let project = try await store.create(name: "Trailhead", items: [.appStoreApp(accountId: "asc", appId: "1")])
        _ = try await store.create(name: "Other", items: [])
        let sut = makeCenter(flags: flags(projects: true), projectStore: store)

        await sut.load()
        XCTAssertFalse(sut.state.isInProject)
        sut.showProjects()
        XCTAssertTrue(sut.state.isShowingProjects)
        XCTAssertEqual(sut.state.projects.map(\.name).sorted(), ["Other", "Trailhead"])

        sut.toggleProject(project.id)
        XCTAssertTrue(sut.state.isInProject, "At once")
        await sut.writeTask?.value
        let linked = try await store.project(id: project.id)
        XCTAssertEqual(linked?.items, [.appStoreApp(accountId: "asc", appId: "1"),
                                       .repository(accountId: "acc-github", host: .github, path: "octocat/hello")])
        XCTAssertEqual(actions(.linkRepositoryProject).last?.parameters[AnalyticsParameterKey.enabled], .bool(true))

        sut.toggleProject(project.id)
        await sut.writeTask?.value
        XCTAssertFalse(sut.state.isInProject)
        let unlinked = try await store.project(id: project.id)
        XCTAssertEqual(unlinked?.items, [.appStoreApp(accountId: "asc", appId: "1")], "Other items stay")
        sut.dismissProjects()
        XCTAssertFalse(sut.state.isShowingProjects)
    }

    /// Regression: a reload that read the store before a tap (the sheet's
    /// own load, or a change notification) landed after it, put the old
    /// link back, and the next tap linked again instead of unlinking.
    func testAReloadReadBeforeATapDoesNotUndoIt() async throws {
        let base = StackProjectStore(storage: storage, notificationCenter: notifications)
        let project = try await base.create(name: "Trailhead", items: [])
        let store = HeldReadProjectStore(base: base)
        let sut = makeCenter(flags: flags(projects: true), projectStore: store)
        await sut.load()
        XCTAssertEqual(sut.state.projects.map(\.isLinked), [false])

        store.holdNextRead()
        async let staleReload: Void = sut.loadProjects()
        await store.waitUntilReadIsHeld()
        sut.toggleProject(project.id)
        await sut.writeTask?.value
        store.releaseRead()
        await staleReload
        XCTAssertTrue(sut.state.isInProject, "The reload read before the tap is dropped")
        XCTAssertEqual(sut.state.projects.map(\.isLinked), [true])

        sut.toggleProject(project.id)
        await sut.writeTask?.value
        XCTAssertFalse(sut.state.isInProject, "The second tap unlinks")
        let stored = try await base.project(id: project.id)
        XCTAssertEqual(stored?.items, [])
    }

    /// Two quick taps: the writes run in order and the store ends as the
    /// last tap left it.
    func testQuickTapsWriteInOrder() async throws {
        let store = StackProjectStore(storage: storage, notificationCenter: notifications)
        let project = try await store.create(name: "Trailhead", items: [])
        let sut = makeCenter(flags: flags(projects: true), projectStore: store)
        await sut.load()

        sut.toggleProject(project.id)
        sut.toggleProject(project.id)
        sut.toggleProject(project.id)
        await sut.writeTask?.value

        XCTAssertTrue(sut.state.isInProject)
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [.repository(accountId: "acc-github", host: .github, path: "octocat/hello")])
        XCTAssertEqual(actions(.linkRepositoryProject).compactMap { $0.parameters[AnalyticsParameterKey.enabled] },
                       [.bool(true), .bool(false), .bool(true)])
    }

    func testAFailedLinkComesBackAsStoredWithTheError() async throws {
        let base = StackProjectStore(storage: storage, notificationCenter: notifications)
        let project = try await base.create(name: "Trailhead", items: [])
        let store = HeldReadProjectStore(base: base)
        store.failsWrites = true
        let sut = makeCenter(flags: flags(projects: true), projectStore: store)
        await sut.load()

        sut.toggleProject(project.id)
        XCTAssertTrue(sut.state.isInProject, "At once")
        await sut.writeTask?.value

        XCTAssertFalse(sut.state.isInProject)
        XCTAssertEqual(sut.state.projects.map(\.isLinked), [false])
        XCTAssertEqual(sut.state.errorMessage, CodeRepositoryActionsCopy.projectUpdateFailed)
    }

    // MARK: - Home

    func testTheHomeHandsItsExtrasToTheActions() async {
        let provider = MockCodeHostProvider(host: .github)
        provider.extrasResult = .success(CodeRepositoryExtras(stars: 128, forks: 14, isStarred: true, isWatching: false))
        let factory = MockCodeBrowsingProviderFactory(provider: provider, browser: MockCodeHostBrowser(host: .github))
        let sut = CodeRepositoryHomeViewModel(repository: repository(.github), account: account(.github), storage: storage,
                                              keychain: keychain, analytics: analytics, providers: factory, featureFlags: flags(),
                                              discoveryAccessCache: accessCache, notificationCenter: notifications)

        await sut.load()

        let state = sut.repositoryActions.state
        XCTAssertTrue(state.showsRow)
        XCTAssertEqual(state.isStarred, true)
        XCTAssertEqual(state.stars, 128)
        XCTAssertEqual(state.isWatching, false)
        XCTAssertEqual(state.forks, 14)
    }

    func testTheHomeWithTheFlagOffHasNoActionRow() async {
        let provider = MockCodeHostProvider(host: .github)
        let factory = MockCodeBrowsingProviderFactory(provider: provider, browser: MockCodeHostBrowser(host: .github))
        let sut = CodeRepositoryHomeViewModel(repository: repository(.github), account: account(.github), storage: storage,
                                              keychain: keychain, analytics: analytics, providers: factory,
                                              featureFlags: flags(discovery: false), notificationCenter: notifications)
        XCTAssertFalse(sut.repositoryActions.state.showsRow)
    }

    // MARK: - Fake data

    private func fakeProvider(_ host: CodeHostKind) -> FakeCodeHostProvider {
        FakeCodeHostProvider(host: host, clock: FakeClock(now: Date()))
    }

    func testFakeStarAndWatchChangeTheExtrasAndTheLists() async throws {
        let provider = fakeProvider(.github)
        let all = try await provider.repositories()
        let repository = try XCTUnwrap(all.first { $0.fullPath == "northwind-labs/ledger-pocket" })
        let before = try await provider.repositoryExtras(of: repository)
        XCTAssertEqual(before.isStarred, false)

        try await provider.setStarred(true, repository: repository)
        try await provider.setWatching(false, repository: repository)

        let after = try await provider.repositoryExtras(of: repository)
        XCTAssertEqual(after.isStarred, true)
        XCTAssertEqual(after.stars, (before.stars ?? 0) + 1)
        XCTAssertEqual(after.isWatching, false)
        let starred = try await provider.starredRepositories()
        XCTAssertTrue(starred.contains { $0.repository.id == repository.id })
        let watched = try await provider.watchedRepositories(among: [])
        XCTAssertFalse(watched.contains { $0.repository.id == repository.id })
    }

    func testFakeGitLabTokenOnlyReads() async throws {
        let provider = fakeProvider(.gitlab)
        let all = try await provider.repositories()
        let repository = try XCTUnwrap(all.first)
        do {
            try await provider.setStarred(true, repository: repository)
            XCTFail("GitLab's fake token only reads")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }
    }

    func testFakeForkIsListedOpensAndBecomesReady() async throws {
        let provider = fakeProvider(.github)
        let all = try await provider.repositories()
        let source = try XCTUnwrap(all.first { $0.fullPath == "northwind-labs/trailhead-ios" })
        let destinations = try await provider.forkDestinations(for: source)
        XCTAssertEqual(destinations.first?.isDisabled, true, "Your own account for your own repository")

        let fork = try await provider.fork(source, into: "trailhead-oss", name: "trailhead-ios", defaultBranchOnly: true)

        XCTAssertEqual(fork.fullPath, "trailhead-oss/trailhead-ios")
        let readiness = try await provider.forkReadiness(of: fork)
        XCTAssertEqual(readiness, .creating, "Takes a moment")
        XCTAssertNoThrow(try provider.entry(fork), "The fork's home has data")
        let listed = try await provider.repositories()
        XCTAssertTrue(listed.contains { $0.id == fork.id })
        do {
            _ = try await provider.fork(source, into: "trailhead-oss", name: "trailhead-ios", defaultBranchOnly: true)
            XCTFail("The name is taken now")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .actionRejected)
        }
    }

    func testFakeAzureForksIntoAProjectAndHasNoStars() async throws {
        let provider = fakeProvider(.azureDevOps)
        let all = try await provider.repositories()
        let source = try XCTUnwrap(all.first)
        let destinations = try await provider.forkDestinations(for: source)
        XCTAssertEqual(destinations.first?.name, "Mobile")
        XCTAssertEqual(destinations.first?.isSource, true)

        let fork = try await provider.fork(source, into: destinations[1].id, name: source.name, defaultBranchOnly: false)
        XCTAssertEqual(fork.fullPath, "northwind/\(destinations[1].name)/\(source.name)")

        do {
            try await provider.setStarred(true, repository: source)
            XCTFail("No stars on Azure DevOps")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .actionRejected)
        }
    }
}

// MARK: - Project store stub

/// A `StackProjectStore` whose next `projects()` read can be held once it
/// read the store (a reload landing late), and whose link writes can fail.
private final class HeldReadProjectStore: StackProjectStoring, @unchecked Sendable {

    private struct Failure: Error {}

    let base: StackProjectStore
    private let lock = NSLock()
    private var holdsNextRead = false
    private var writesFail = false
    private let held = AsyncStream.makeStream(of: Void.self)
    private let release = AsyncStream.makeStream(of: Void.self)

    init(base: StackProjectStore) {
        self.base = base
    }

    var failsWrites: Bool {
        get { lock.withLock { writesFail } }
        set { lock.withLock { writesFail = newValue } }
    }

    func holdNextRead() {
        lock.withLock { holdsNextRead = true }
    }

    func waitUntilReadIsHeld() async {
        var iterator = held.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func releaseRead() {
        release.continuation.yield()
    }

    func projects() async throws -> [StackProject] {
        let projects = try await base.projects()
        let holds = lock.withLock {
            defer { holdsNextRead = false }
            return holdsNextRead
        }
        if holds {
            held.continuation.yield()
            var iterator = release.stream.makeAsyncIterator()
            _ = await iterator.next()
        }
        return projects
    }

    func project(id: UUID) async throws -> StackProject? { try await base.project(id: id) }

    func create(name: String, description: String?, appearance: StackProjectAppearance, items: [StackProjectItem]) async throws -> StackProject {
        try await base.create(name: name, description: description, appearance: appearance, items: items)
    }

    func update(id: UUID, name: String, description: String?, items: [StackProjectItem],
                appearance: StackProjectAppearance?) async throws -> StackProject {
        try await base.update(id: id, name: name, description: description, items: items, appearance: appearance)
    }

    func updateItems(id: UUID, items: [StackProjectItem]) async throws -> StackProject {
        if failsWrites { throw Failure() }
        return try await base.updateItems(id: id, items: items)
    }

    func removeItem(_ item: StackProjectItem, fromProject id: UUID) async throws -> StackProject {
        try await base.removeItem(item, fromProject: id)
    }

    func setFavorite(_ item: StackProjectItem, isFavorite: Bool, inProject id: UUID) async throws -> StackProject {
        try await base.setFavorite(item, isFavorite: isFavorite, inProject: id)
    }

    func delete(id: UUID) async throws { try await base.delete(id: id) }
    func removeItems(ofAccount accountId: String) async throws -> Int { try await base.removeItems(ofAccount: accountId) }
    func removeItems(keepingAccounts accountIds: Set<String>) async throws -> Int {
        try await base.removeItems(keepingAccounts: accountIds)
    }

    func groups() async throws -> [StackProjectGroup] { try await base.groups() }
    func createGroup(name: String) async throws -> StackProjectGroup { try await base.createGroup(name: name) }
    func renameGroup(id: UUID, name: String) async throws -> StackProjectGroup { try await base.renameGroup(id: id, name: name) }
    func deleteGroup(id: UUID) async throws { try await base.deleteGroup(id: id) }
    func moveGroups(orderedIds: [UUID]) async throws { try await base.moveGroups(orderedIds: orderedIds) }
    func moveProject(id: UUID, toGroup groupId: UUID?) async throws -> StackProject {
        try await base.moveProject(id: id, toGroup: groupId)
    }
}
