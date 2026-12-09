import XCTest
import StackCore
@testable import StackConnect

/// Code hosts in projects (plan `projects.md` §9, phase 5b): repository links
/// resolved from the stored lists, the linking step's repository sections,
/// the suggestion engine's repository matching, the CI widget and the
/// timeline's code host source.
@MainActor
final class ProjectCodeHostTests: XCTestCase {

    private var storage: MockPersistentStorable!

    private let github = CodeHostFixtures.account(.github, id: "gh")
    private let gitlab = CodeHostFixtures.account(.gitlab, id: "gl")
    private let asc = AccountModel(id: "asc", name: "Acme Inc.", providerType: .apple)
    private let firebase = AccountModel(id: "fb", name: "Acme Firebase", providerType: .firebase)

    private lazy var trailheadIOS = CodeHostFixtures.repository(.github, path: "northwind/trailhead-ios", id: "1")
    private lazy var tokens = CodeHostFixtures.repository(.github, path: "northwind/design-tokens", id: "2", branch: nil)
    private lazy var trailheadAndroid = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/trailhead-android", id: "42")

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
    }

    override func tearDown() async throws {
        storage = nil
        try await super.tearDown()
    }

    // MARK: - Fixtures

    private func seed(_ account: AccountModel, repositories: [CodeRepository], summaries: [String: CodeRepositorySummary] = [:]) async throws {
        try await storage.save(account, id: account.id)
        let cache = CodeRepositoryListCache(accountId: account.id, repositories: repositories, summaries: summaries, fetchedAt: Date())
        try await storage.save(cache, id: CodeRepositoryListCache.storageId(accountId: account.id))
    }

    private func resolveOne(_ item: LinkedItemRef) async throws -> ProjectLinkInfo {
        let infos = await ProjectLinkResolver(storage: storage).resolve([ProjectLink(item: item)], firebase: .empty)
        return try XCTUnwrap(infos.first)
    }

    private func commit(_ sha: String, _ title: String, daysAgo: Double = 0) -> CodeCommit {
        CodeCommit(sha: sha, title: title, author: "octo", date: Date(timeIntervalSince1970: 1_700_000_000 - daysAgo * 86_400), webURL: nil)
    }

    // MARK: - Resolver

    func testAnAvailableRepositoryShowsItsNamePathBranchAndCI() async throws {
        let summary = CodeRepositorySummary(latestRun: CodeHostFixtures.run(.failed), openPullRequestCount: 2, loadedAt: Date())
        try await seed(github, repositories: [trailheadIOS], summaries: [trailheadIOS.id: summary])

        let info = try await resolveOne(trailheadIOS.linkedItemRef(accountId: "gh"))

        XCTAssertTrue(info.isAvailable)
        XCTAssertEqual(info.title, "trailhead-ios")
        XCTAssertEqual(info.subtitle, "GitHub · Octo", "Host badge and account name")
        XCTAssertEqual(info.detail, "northwind/trailhead-ios")
        XCTAssertEqual(info.service, .repository(.github))
        XCTAssertEqual(info.status?.text, "main · \(CodePipelineStatus.failed.title)")
        XCTAssertEqual(info.status?.color, .red)
    }

    func testARepositoryWithoutARunShowsItsDefaultBranch() async throws {
        try await seed(github, repositories: [trailheadIOS])

        let info = try await resolveOne(trailheadIOS.linkedItemRef(accountId: "gh"))

        XCTAssertEqual(info.status?.text, "main")
        XCTAssertEqual(info.status?.color, .gray)
    }

    func testARepositoryGoneFromTheListIsUnavailable() async throws {
        try await seed(github, repositories: [tokens])

        let info = try await resolveOne(.repository(accountId: "gh", host: .github, path: "northwind/trailhead-ios"))

        XCTAssertEqual(info.unavailability, .itemRemoved)
        XCTAssertEqual(info.title, "trailhead-ios", "The path's last component")
        XCTAssertEqual(info.detail, "northwind/trailhead-ios")
    }

    func testARepositoryOutOfTheAccountsScopeIsUnavailable() async throws {
        let scoped = CodeHostFixtures.account(.github, id: "gh", scope: ["northwind/design-tokens"])
        try await seed(scoped, repositories: [trailheadIOS, tokens])

        let info = try await resolveOne(trailheadIOS.linkedItemRef(accountId: "gh"))

        XCTAssertEqual(info.unavailability, .itemRemoved)
    }

    func testARepositoryOfARemovedAccountIsUnavailable() async throws {
        let info = try await resolveOne(trailheadIOS.linkedItemRef(accountId: "gone"))

        XCTAssertEqual(info.unavailability, .accountRemoved)
        XCTAssertEqual(info.subtitle, "GitHub")
        XCTAssertEqual(info.title, "trailhead-ios")
    }

    // MARK: - Candidates

    func testTheLinkingStepListsRepositoriesPerCodeHostAccountAfterFirebase() async throws {
        try await ProjectTestFixtures.seed(asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "1", name: "Trailhead", account: asc, in: storage)
        try await ProjectTestFixtures.seed(firebase, in: storage)
        try await seed(gitlab, repositories: [trailheadAndroid])
        try await seed(github, repositories: [trailheadIOS, tokens])

        let sections = await ProjectLinkCandidatesLoader(storage: storage).sections(firebase: .empty)

        XCTAssertEqual(sections.map(\.service), [.appStore, .firebase, .repository(.github), .repository(.gitlab)],
                       "GitHub before GitLab, both after the stores and Firebase")
        let githubSection = try XCTUnwrap(sections.first { $0.service == .repository(.github) })
        XCTAssertEqual(githubSection.title, "GitHub · Octo")
        XCTAssertEqual(githubSection.candidates.map(\.title), ["design-tokens", "trailhead-ios"], "By name")
        XCTAssertEqual(githubSection.candidates.map(\.detail), ["northwind/design-tokens", "northwind/trailhead-ios"])
        XCTAssertEqual(githubSection.candidates.last?.item, .repository(accountId: "gh", host: .github, path: "northwind/trailhead-ios"))
    }

    func testTheLinkingStepKeepsToTheAccountsScope() async throws {
        let scoped = CodeHostFixtures.account(.github, id: "gh", scope: ["northwind/trailhead-ios"])
        try await seed(scoped, repositories: [trailheadIOS, tokens])

        let sections = await ProjectLinkCandidatesLoader(storage: storage).sections(firebase: .empty)

        XCTAssertEqual(sections.first?.candidates.map(\.title), ["trailhead-ios"])
    }

    /// The code hosts only reach projects through a stored account: with no
    /// such account (the flags' OFF state on a fresh install), nothing of
    /// them shows; a stored account shows whatever its flag says.
    func testWithoutACodeHostAccountThereIsNoRepository() async throws {
        try await ProjectTestFixtures.seed(asc, in: storage)
        try await ProjectTestFixtures.seedApp(id: "1", name: "Trailhead", account: asc, in: storage)
        let loader = ProjectLinkCandidatesLoader(storage: storage)

        let sections = await loader.sections(firebase: .empty)
        let inventory = await loader.suggestionInventory()

        XCTAssertFalse(sections.contains { if case .repository = $0.service { return true } else { return false } })
        XCTAssertTrue(inventory.repositories.isEmpty)
    }

    func testTheSuggestionInventoryHoldsTheRepositories() async throws {
        try await seed(github, repositories: [trailheadIOS])

        let inventory = await ProjectLinkCandidatesLoader(storage: storage).suggestionInventory()

        XCTAssertEqual(inventory.repositories, [
            ProjectSuggestionInventory.Repository(accountId: "gh", host: .github, path: "northwind/trailhead-ios", name: "trailhead-ios")
        ])
    }

    // MARK: - Suggestions

    func testRepositoryMatching() {
        typealias Engine = ProjectSuggestionEngine
        XCTAssertEqual(Engine.repositoryMatch(repositoryNames: ["stack-connect"], appName: "StackConnect", identifiers: []), .exact,
                       "Separators and case don't count")
        XCTAssertEqual(Engine.repositoryMatch(repositoryNames: ["Trailhead"], appName: "Trailhead", identifiers: []), .exact)
        XCTAssertEqual(Engine.repositoryMatch(repositoryNames: ["trailhead-ios"], appName: "Trailhead", identifiers: []), .similar)
        XCTAssertEqual(Engine.repositoryMatch(repositoryNames: ["TrailheadiOS"], appName: "Trailhead", identifiers: []), .similar,
                       "The app's name plus a platform word")
        XCTAssertEqual(Engine.repositoryMatch(repositoryNames: ["stackconnect"], appName: "Stack Manager",
                                              identifiers: ["com.r1b2ns.stackconnect"]), .similar, "The bundle ID's last component")
        XCTAssertEqual(Engine.repositoryMatch(repositoryNames: ["stackconnect"], appName: "Stack Manager",
                                              identifiers: ["com.r1b2ns.stackconnect.hml"]), .similar, "Variant suffix stripped")
        XCTAssertNil(Engine.repositoryMatch(repositoryNames: ["design-tokens"], appName: "Trailhead", identifiers: ["com.acme.trailhead"]))
        XCTAssertNil(Engine.repositoryMatch(repositoryNames: ["app"], appName: "Trailhead", identifiers: ["com.acme.app"]),
                     "A last component shorter than 4 characters never matches")
    }

    func testRepositoriesAreSuggestedByNameAndOnlyAnExactNameIsChecked() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [AppModel(id: "1", name: "Trailhead", bundleId: "com.northwind.trailhead", accountId: "asc")]
        inventory.repositories = [
            .init(accountId: "gh", host: .github, path: "northwind/trailhead-ios", name: "trailhead-ios"),
            .init(accountId: "az", host: .azureDevOps, path: "northwind/Mobile/Trailhead", name: "Trailhead"),
            .init(accountId: "gh", host: .github, path: "northwind/design-tokens", name: "design-tokens")
        ]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "1"), in: inventory)

        let ios = LinkedItemRef.repository(accountId: "gh", host: .github, path: "northwind/trailhead-ios")
        let azure = LinkedItemRef.repository(accountId: "az", host: .azureDevOps, path: "northwind/Mobile/Trailhead")
        XCTAssertEqual(links.map(\.item), [.appStoreApp(accountId: "asc", appId: "1"), azure, ios], "Checked ones first")
        XCTAssertEqual(links.dropFirst().map(\.reason), [.repositoryName, .repositoryName])
        XCTAssertEqual(links.first { $0.item == azure }?.isPreselected, true)
        XCTAssertEqual(links.first { $0.item == ios }?.isPreselected, false)
        XCTAssertEqual(links.first { $0.item == ios }?.detail, "northwind/trailhead-ios")
    }

    func testAnAppWithARepositoryIsAnUnlinkedGroup() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [AppModel(id: "1", name: "Trailhead", bundleId: "com.northwind.trailhead", accountId: "asc")]
        inventory.repositories = [.init(accountId: "gh", host: .github, path: "northwind/trailhead-ios", name: "trailhead-ios")]

        let groups = ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: [])

        XCTAssertEqual(groups.count, 1, "A repository counts as a service")
        XCTAssertEqual(groups.first?.services, [.appStore, .repository(.github)])

        let project = ProjectModel(name: "Trailhead", links: [ProjectLink(item: .repository(accountId: "gh", host: .github, path: "northwind/trailhead-ios"))])
        XCTAssertTrue(ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: [project]).isEmpty,
                      "A linked repository isn't suggested again")
    }

    // MARK: - CI widget

    private func ciScope(_ items: [LinkedItemRef]) -> WidgetScope {
        .project(ProjectScope(projectId: UUID(), items: Set(items)))
    }

    func testTheCIWidgetIsProjectOnlyAndFedByTheCodeHosts() {
        XCTAssertTrue(HomeWidgetKind.codeCI.isProjectOnly)
        XCTAssertEqual(HomeWidgetKind.codeCI.feedingServices, [.repository(.github), .repository(.gitlab), .repository(.azureDevOps)])
        XCTAssertTrue(ciScope([.repository(accountId: "gl", host: .gitlab, path: "a/b")]).canFeed(.codeCI))
        XCTAssertFalse(ciScope([.appStoreApp(accountId: "asc", appId: "1")]).canFeed(.codeCI))
        XCTAssertFalse(WidgetScope.everything.canFeed(.codeCI))
    }

    func testANewProjectWithARepositoryStartsWithTheCIWidget() {
        let repository = LinkedItemRef.repository(accountId: "gh", host: .github, path: "o/r")
        let widgets = ProjectDashboardDefaults.configurations(for: [.appStoreApp(accountId: "asc", appId: "1"), repository])

        XCTAssertEqual(widgets.map(\.kind), [.inReview, .awaitingRelease, .recentReviews, .codeCI])
        XCTAssertEqual(widgets.last?.size, .expanded)
        XCTAssertEqual(ProjectDashboardDefaults.configurations(for: [repository]).map(\.kind), [.codeCI])
    }

    func testTheCIWidgetShowsEachLinkedRepositoryAndCachesTheAnswer() async throws {
        try await seed(github, repositories: [trailheadIOS, tokens])
        try await seed(gitlab, repositories: [trailheadAndroid])
        let service = MockCodeCISummaryFetcher()
        service.summaries[trailheadIOS.id] = CodeCISummary(latestRun: CodeHostFixtures.run(.succeeded), openPullRequestCount: 3)
        service.summaries[trailheadAndroid.id] = CodeCISummary(latestRun: CodeHostFixtures.run(nil, state: .running), openPullRequestCount: 1)
        let scope = ciScope([trailheadAndroid.linkedItemRef(accountId: "gl"), trailheadIOS.linkedItemRef(accountId: "gh"),
                             .appStoreApp(accountId: "asc", appId: "1")])

        let widget = CodeCIWidget(configuration: .init(kind: .codeCI), storage: storage, scope: scope, service: service)
        await widget.load()

        XCTAssertEqual(widget.rows.map(\.name), ["trailhead-ios", "trailhead-android"], "Repositories only, GitHub first")
        XCTAssertEqual(widget.rows.first?.state.value?.latestRun?.status, .succeeded)
        XCTAssertEqual(widget.rows.first?.state.value?.openPullRequestCount, 3)
        XCTAssertEqual(widget.overview, CodeCIOverview(status: .running, openPullRequestCount: 4, repositoryCount: 2),
                       "Compact: the most urgent run and the summed pull requests")

        // A second load within 15 minutes reads the cache only.
        let again = CodeCIWidget(configuration: .init(kind: .codeCI), storage: storage, scope: scope, service: service)
        await again.load()
        XCTAssertEqual(service.calls.count, 2)
        XCTAssertEqual(again.rows.last?.state.value?.openPullRequestCount, 1)
    }

    func testTheCIWidgetRefetchesAStaleCacheAndKeepsItOnFailure() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let scope = ciScope([trailheadIOS.linkedItemRef(accountId: "gh")])
        let service = MockCodeCISummaryFetcher()
        service.summaries[trailheadIOS.id] = CodeCISummary(latestRun: CodeHostFixtures.run(.failed), openPullRequestCount: 5)
        let first = CodeCIWidget(configuration: .init(kind: .codeCI), storage: storage, scope: scope, service: service,
                                 now: { Date(timeIntervalSinceNow: -3_600) })
        await first.load()

        service.error = CodeHostError.rateLimited(retryAfter: 60)
        let second = CodeCIWidget(configuration: .init(kind: .codeCI), storage: storage, scope: scope, service: service)
        await second.load()

        XCTAssertEqual(service.calls.count, 2, "An hour-old answer is fetched again")
        XCTAssertEqual(second.rows.first?.state.value?.openPullRequestCount, 5, "The cached answer stays")
    }

    func testTheCIWidgetMarksAGoneRepositoryUnavailableWithoutACall() async throws {
        try await seed(github, repositories: [tokens])
        let service = MockCodeCISummaryFetcher()
        let scope = ciScope([trailheadIOS.linkedItemRef(accountId: "gh"), .repository(accountId: "gone", host: .gitlab, path: "x/y")])

        let widget = CodeCIWidget(configuration: .init(kind: .codeCI), storage: storage, scope: scope, service: service)
        await widget.load()

        XCTAssertEqual(widget.rows.map(\.state), [.failed(.unavailable), .failed(.unavailable)])
        XCTAssertEqual(widget.rows.map(\.name), ["trailhead-ios", "y"])
        XCTAssertTrue(service.calls.isEmpty)
    }

    func testTheCIWidgetFailureWithoutCacheIsShown() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let service = MockCodeCISummaryFetcher()
        service.error = ProjectWidgetServiceError.noCredentials

        let widget = CodeCIWidget(configuration: .init(kind: .codeCI), storage: storage,
                                  scope: ciScope([trailheadIOS.linkedItemRef(accountId: "gh")]), service: service)
        await widget.load()

        XCTAssertEqual(widget.rows.first?.state, .failed(.noCredentials))
    }

    func testTheCISummaryServiceReadsTheRunAndThePullRequests() async throws {
        let provider = MockCodeHostProvider(host: .github)
        provider.runs[trailheadIOS.id] = .success(CodeHostFixtures.run(.succeeded))
        provider.pullRequests[trailheadIOS.id] = .success([CodeHostFixtures.pull(1), CodeHostFixtures.pull(2)])
        let resolver = MockCodeHostProviderResolver()
        resolver.providers["gh"] = provider
        let service = CodeCISummaryService(providers: resolver)

        let summary = try await service.summary(of: trailheadIOS, account: github)
        XCTAssertEqual(summary.latestRun?.status, .succeeded)
        XCTAssertEqual(summary.openPullRequestCount, 2)

        provider.runs[trailheadIOS.id] = .failure(.missingScope)
        let partial = try await service.summary(of: trailheadIOS, account: github)
        XCTAssertNil(partial.latestRun, "No CI access: the pull requests still count")
        XCTAssertEqual(partial.openPullRequestCount, 2)

        provider.pullRequests[trailheadIOS.id] = .failure(.rateLimited(retryAfter: nil))
        do {
            _ = try await service.summary(of: trailheadIOS, account: github)
            XCTFail("Both calls failed")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .missingScope)
        }

        do {
            _ = try await service.summary(of: trailheadIOS, account: gitlab)
            XCTFail("No credentials")
        } catch {
            XCTAssertEqual(error as? ProjectWidgetServiceError, .noCredentials)
        }
    }

    // MARK: - Timeline: tags

    func testTagVersionNormalization() {
        XCTAssertEqual(CodeTagVersion.version(of: "v2.6.0"), "2.6.0")
        XCTAssertEqual(CodeTagVersion.version(of: "2.6.0"), "2.6.0")
        XCTAssertEqual(CodeTagVersion.version(of: "release-2.6.0"), "2.6.0")
        XCTAssertEqual(CodeTagVersion.version(of: "Release/2.6"), "2.6")
        XCTAssertEqual(CodeTagVersion.version(of: "version-1.2.3.4"), "1.2.3.4")
        XCTAssertEqual(CodeTagVersion.version(of: "refs/tags/v3.1.0"), "3.1.0")
        XCTAssertNil(CodeTagVersion.version(of: "nightly"))
        XCTAssertNil(CodeTagVersion.version(of: "v3"), "A version has at least two components")
        XCTAssertNil(CodeTagVersion.version(of: "2.6.0-beta"))
        XCTAssertNil(CodeTagVersion.version(of: "android-2.6.0"))
        XCTAssertEqual(ProjectVersionString.normalized(CodeTagVersion.version(of: "release-2.6.0")),
                       ProjectVersionString.normalized("2.6"), "Matches the stores' 2.6")
    }

    func testReleasesPairEachVersionTagWithThePreviousOne() {
        let tags = ["v2.5.0", "nightly", "v2.10.0", "2.6.0", "v2.6", "v2.4.1"].map { CodeTag(name: $0) }

        let releases = CodeTagVersion.releases(in: tags, limit: 3)

        XCTAssertEqual(releases.map(\.tagged.tag.name), ["v2.10.0", "2.6.0", "v2.5.0"], "Newest versions first; one tag per version")
        XCTAssertEqual(releases.map(\.previous?.name), ["2.6.0", "v2.5.0", "v2.4.1"], "The previous comes from every version tag")
        XCTAssertNil(CodeTagVersion.releases(in: [CodeTag(name: "v1.0")], limit: 5).first?.previous, "The oldest has none")
    }

    func testMergedPullRequestsAreReadFromCommitTitles() {
        XCTAssertEqual(CodeMergedPullRequest.parse(commit("a", "Merge pull request #12 from acme/fix"))?.number, 12)
        XCTAssertNil(CodeMergedPullRequest.parse(commit("a", "Merge pull request #12 from acme/fix"))?.title)
        XCTAssertEqual(CodeMergedPullRequest.parse(commit("b", "Fix the crash (#45)"))?.title, "Fix the crash")
        XCTAssertEqual(CodeMergedPullRequest.parse(commit("b", "Fix the crash (#45)"))?.number, 45)
        XCTAssertEqual(CodeMergedPullRequest.parse(commit("c", "Merged PR 7: Release notes"))?.title, "Release notes")
        XCTAssertNil(CodeMergedPullRequest.parse(commit("d", "Merge branch 'feature' into 'main'")))
        XCTAssertNil(CodeMergedPullRequest.parse(commit("e", "Bump version")))
        XCTAssertEqual(CodeMergedPullRequest.parse([commit("a", "A (#1)"), commit("b", "Revert A (#1)")]).count, 1, "Each number once")
    }

    // MARK: - Timeline: source

    private func source(_ provider: MockCodeHostProvider, accountId: String = "gh") -> CodeHostReleaseEventSource {
        let resolver = MockCodeHostProviderResolver()
        resolver.providers[accountId] = provider
        return CodeHostReleaseEventSource(storage: storage, providers: resolver)
    }

    private func timelineScope(_ items: [LinkedItemRef]) -> ProjectScope {
        ProjectScope(projectId: UUID(), items: Set(items))
    }

    func testTheSourceListsTagsCommitsAndMergedPullRequestsPerVersion() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let provider = MockCodeHostProvider(host: .github)
        provider.tagsResult = .success([CodeTag(name: "v2.6.0"), CodeTag(name: "release-2.5.0"), CodeTag(name: "experiment")])
        provider.commitsByRange["release-2.5.0...v2.6.0"] = .success([
            commit("1", "Bump version", daysAgo: 0),
            commit("2", "Offline maps (#14)", daysAgo: 1),
            commit("3", "Merge pull request #13 from northwind/fix", daysAgo: 2),
            commit("4", "Widget (#12)", daysAgo: 3),
            commit("5", "Settings (#11)", daysAgo: 4)
        ])

        let fetchedEvents = await source(provider).fetchedEvents(in: timelineScope([trailheadIOS.linkedItemRef(accountId: "gh")]))
        let events = try XCTUnwrap(fetchedEvents)

        XCTAssertEqual(provider.commitsCalls, ["release-2.5.0...v2.6.0"], "No commits call for the oldest version tag")
        let v26 = ProjectReleaseTimelineBuilder.timeline(for: "2.6", in: events)
        XCTAssertEqual(v26.map(\.title).dropLast(), [
            "Tag v2.6.0", "5 commits", "Merged PR #14 · Offline maps", "Merged PR #13", "Merged PR #12 · Widget"
        ])
        XCTAssertTrue(v26.last?.title.hasPrefix("And 1 more merged pull request") == true, v26.last?.title ?? "")
        XCTAssertTrue(v26.allSatisfy { $0.badge == .repository(.github) })
        XCTAssertEqual(v26[0].target, .webURL(URL(string: "https://example.com/northwind/trailhead-ios/releases/tag/v2.6.0")!))
        XCTAssertEqual(v26[1].target, .webURL(URL(string: "https://example.com/northwind/trailhead-ios/compare/release-2.5.0...v2.6.0")!))
        XCTAssertEqual(v26[2].target, .webURL(URL(string: "https://example.com/northwind/trailhead-ios/pull/14")!))
        XCTAssertEqual(v26[0].date, commit("1", "", daysAgo: 0).date, "An undated tag takes its newest commit's date")

        let v25 = ProjectReleaseTimelineBuilder.timeline(for: "2.5", in: events)
        XCTAssertEqual(v25.map(\.title), ["Tag release-2.5.0"], "The oldest version: its tag only")
        XCTAssertEqual(ProjectReleaseTimelineBuilder.versions(in: events).map(\.display), ["2.6.0", "2.5.0"], "experiment is no version")
    }

    func testTagEventsMergeWithTheStoresEventsOfTheSameVersion() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let provider = MockCodeHostProvider(host: .github)
        provider.tagsResult = .success([CodeTag(name: "v2.6.0", date: Date(timeIntervalSince1970: 100))])
        let fetchedCode = await source(provider).fetchedEvents(in: timelineScope([trailheadIOS.linkedItemRef(accountId: "gh")]))
        let code = try XCTUnwrap(fetchedCode)
        let store = ProjectReleaseEvent(id: "asc", badge: .appStore, version: "2.6", title: "Ready for Sale",
                                        date: Date(timeIntervalSince1970: 200), dateKind: .created)

        let timeline = ProjectReleaseTimelineBuilder.timeline(for: "2.6", in: code + [store])

        XCTAssertEqual(timeline.map(\.title), ["Ready for Sale", "Tag v2.6.0"], "One version, newest first")
        XCTAssertEqual(timeline.last?.dateKind, .tagged)
    }

    func testATagsFailureSkipsTheRepository() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let provider = MockCodeHostProvider(host: .github)
        provider.tagsResult = .failure(.rateLimited(retryAfter: 120))

        let events = await source(provider).fetchedEvents(in: timelineScope([trailheadIOS.linkedItemRef(accountId: "gh")]))

        XCTAssertNil(events, "Nothing fetched: the stored events stay")
    }

    func testARateLimitStopsTheCommitCallsButKeepsTheTags() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let provider = MockCodeHostProvider(host: .github)
        provider.tagsResult = .success(["v4.0", "v3.0", "v2.0", "v1.0"].map { CodeTag(name: $0) })
        provider.commitsByRange["v3.0...v4.0"] = .failure(.rateLimited(retryAfter: nil))

        let fetchedEvents = await source(provider).fetchedEvents(in: timelineScope([trailheadIOS.linkedItemRef(accountId: "gh")]))
        let events = try XCTUnwrap(fetchedEvents)

        XCTAssertEqual(provider.commitsCalls, ["v3.0...v4.0"], "No more commit calls after a rate limit")
        XCTAssertEqual(events.map(\.title).sorted(), ["Tag v1.0", "Tag v2.0", "Tag v3.0", "Tag v4.0"])
    }

    func testAnOtherCommitsFailureSkipsOnlyThatRange() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let provider = MockCodeHostProvider(host: .github)
        provider.tagsResult = .success(["v3.0", "v2.0", "v1.0"].map { CodeTag(name: $0) })
        provider.commitsByRange["v2.0...v3.0"] = .failure(.server(statusCode: 500))
        provider.commitsByRange["v1.0...v2.0"] = .success([commit("1", "Fix")])

        let fetchedEvents = await source(provider).fetchedEvents(in: timelineScope([trailheadIOS.linkedItemRef(accountId: "gh")]))
        let events = try XCTUnwrap(fetchedEvents)

        XCTAssertEqual(provider.commitsCalls, ["v2.0...v3.0", "v1.0...v2.0"])
        XCTAssertTrue(events.contains { $0.title == "1 commits" || $0.title == "1 commit" })
    }

    func testTheSourceReadsAtMostTheNewestVersionTags() async throws {
        try await seed(github, repositories: [trailheadIOS])
        let provider = MockCodeHostProvider(host: .github)
        provider.tagsResult = .success((1...9).map { CodeTag(name: "v1.\($0)") })

        _ = await source(provider).fetchedEvents(in: timelineScope([trailheadIOS.linkedItemRef(accountId: "gh")]))

        XCTAssertEqual(provider.commitsCalls.count, CodeHostReleaseEventSource.maxVersionTags)
        XCTAssertEqual(provider.commitsCalls.first, "v1.8...v1.9")
    }

    func testTheSourceSkipsGoneRepositoriesAndProjectsWithoutOne() async throws {
        try await seed(github, repositories: [tokens])
        let provider = MockCodeHostProvider(host: .github)

        let none = await source(provider).fetchedEvents(in: timelineScope([.appStoreApp(accountId: "asc", appId: "1")]))
        let gone = await source(provider).fetchedEvents(in: timelineScope([trailheadIOS.linkedItemRef(accountId: "gh")]))

        XCTAssertNil(none)
        XCTAssertNil(gone)
        XCTAssertEqual(provider.tagsCalls, 0)
    }

    func testCommitCountsAboveTheFirstPageAreMarked() {
        XCTAssertEqual(CodeHostReleaseEventSource.commitsTitle(100, isCapped: true), "100+ commits")
        XCTAssertEqual(CodeHostReleaseEventSource.commitsTitle(12, isCapped: false), "12 commits")
    }

    func testWebLinksPerHost() {
        let gitlabRepo = CodeHostFixtures.repository(.gitlab, path: "g/s/app")
        let azureRepo = CodeHostFixtures.repository(.azureDevOps, path: "org/proj/app")
        XCTAssertEqual(CodeHostWebLinks.pullRequest(3, in: gitlabRepo)?.absoluteString, "https://example.com/g/s/app/-/merge_requests/3")
        XCTAssertEqual(CodeHostWebLinks.pullRequest(3, in: azureRepo)?.absoluteString, "https://example.com/org/proj/app/pullrequest/3")
        XCTAssertEqual(CodeHostWebLinks.tag("v1.0", in: azureRepo)?.absoluteString, "https://example.com/org/proj/app?version=GTv1.0")
        XCTAssertEqual(CodeHostWebLinks.compare("v1.0", "v2.0", in: gitlabRepo)?.absoluteString, "https://example.com/g/s/app/-/compare/v1.0...v2.0")
        XCTAssertEqual(CodeHostWebLinks.compare(nil, "v2.0", in: gitlabRepo)?.absoluteString, "https://example.com/g/s/app/-/tags/v2.0")
    }
}
