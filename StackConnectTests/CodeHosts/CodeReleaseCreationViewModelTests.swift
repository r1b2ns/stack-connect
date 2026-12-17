import XCTest
import StackProtocols
@testable import StackConnect

// MARK: - Mocks

/// A provider that creates tags and releases: scripted answers, recorded
/// drafts. Its `CodeHostProviding` part answers empty.
final class MockReleaseWriter: CodeHostProviding, CodeTagCreating, CodeReleaseCreating, @unchecked Sendable {

    let host: CodeHostKind
    var tagError: Error?
    var releaseError: Error?
    var notesResult: Result<String, Error> = .success("## What's Changed")
    var milestonesResult: Result<[String], Error> = .success([])

    private let lock = NSLock()
    private var _tagDrafts: [CodeTagDraft] = []
    private var _releaseDrafts: [CodeReleaseDraft] = []
    private var _notesRequests: [CodeReleaseNotesRequest] = []

    var tagDrafts: [CodeTagDraft] { lock.withLock { _tagDrafts } }
    var releaseDrafts: [CodeReleaseDraft] { lock.withLock { _releaseDrafts } }
    var notesRequests: [CodeReleaseNotesRequest] { lock.withLock { _notesRequests } }

    init(host: CodeHostKind) {
        self.host = host
    }

    func createTag(_ draft: CodeTagDraft, in repository: CodeRepository) async throws -> CodeTag {
        lock.withLock { _tagDrafts.append(draft) }
        if let tagError { throw tagError }
        return CodeTag(name: draft.name, commitSHA: draft.commitSHA, date: nil, message: draft.message, hasRelease: false)
    }

    func createRelease(_ draft: CodeReleaseDraft, in repository: CodeRepository) async throws -> CodeRelease {
        lock.withLock { _releaseDrafts.append(draft) }
        if let releaseError { throw releaseError }
        return CodeRelease(id: "77", tagName: draft.tagName, name: draft.name, body: draft.notes, isPrerelease: draft.isPrerelease,
                           isDraft: draft.isDraft)
    }

    func generateReleaseNotes(_ request: CodeReleaseNotesRequest, in repository: CodeRepository) async throws -> String {
        lock.withLock { _notesRequests.append(request) }
        return try notesResult.get()
    }

    func releaseMilestones(in repository: CodeRepository) async throws -> [String] {
        try milestonesResult.get()
    }

    // MARK: CodeHostProviding (unused)

    func currentUser() async throws -> CodeHostUser { CodeHostUser(login: "octocat", displayName: "The Octocat") }
    func repositories() async throws -> [CodeRepository] { [] }
    func latestPipelineRun(in repository: CodeRepository, branch: String?) async throws -> CodePipelineRun? { nil }
    func openPullRequests(in repository: CodeRepository) async throws -> [CodePullRequest] { [] }
    func openPullRequestCount(in repository: CodeRepository) async throws -> CodePullRequestCount { .page(count: 0) }
    func tags(in repository: CodeRepository) async throws -> [CodeTag] { [] }
    func commits(in repository: CodeRepository, since sinceTag: String?, until untilTag: String?) async throws -> [CodeCommit] { [] }
    func recentPipelineRuns(in repository: CodeRepository, since: Date) async throws -> [CodePipelineRun] { [] }
    func pipelineRun(id: String, in repository: CodeRepository) async throws -> CodePipelineRun? { nil }
    func pipelineJobs(of run: CodePipelineRun, in repository: CodeRepository) async throws -> [CodePipelineJob] { [] }
    func failingLogExcerpt(of job: CodePipelineJob, in repository: CodeRepository) async throws -> String? { nil }
    func pullRequestComments(in repository: CodeRepository, since: Date, pullRequests: [CodePullRequest]) async throws -> [CodeComment] { [] }
    func activity(in repository: CodeRepository, since: Date) async throws -> [CodeActivityEvent] { [] }
}

/// Hands out `writer` as the provider and `browser` for any credentials.
final class MockReleaseProviderFactory: CodeHostProviderMaking, @unchecked Sendable {
    let writer: any CodeHostProviding
    let browser: MockCodeHostBrowser

    init(writer: any CodeHostProviding, browser: MockCodeHostBrowser) {
        self.writer = writer
        self.browser = browser
    }

    func makeProvider(credentials: CodeHostCredentials) -> any CodeHostProviding {
        writer
    }

    func makeBrowser(credentials: CodeHostCredentials) -> (any CodeHostBrowsing)? {
        browser
    }
}

/// New Tag and the New Release wizard: loading the tags and branches,
/// the name rules and version chips, the source and kind, step navigation,
/// GitHub's draft / pre-release / latest rules, GitLab's date, milestones and
/// links, the payload sent, the error mapping (a rule inline, a taken name in
/// an alert, a 403 → read-only), analytics and the lists' refresh.
@MainActor
final class CodeReleaseCreationViewModelTests: XCTestCase {

    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!
    private var notifications: NotificationCenter!
    private var accessCache: CodeHostWriteAccessCache!
    private var browser: MockCodeHostBrowser!

    private let sha = "e81c2d4a1b2c3d4e5f60718293a4b5c6d7e8f901"

    override func setUp() async throws {
        try await super.setUp()
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
        notifications = NotificationCenter()
        accessCache = CodeHostWriteAccessCache(notificationCenter: notifications)
        browser = MockCodeHostBrowser()
        browser.tagsResult = .success([
            CodeTag(name: "v2.6.0", commitSHA: "a", date: nil, hasRelease: true),
            CodeTag(name: "v2.5.0", commitSHA: "b", date: nil, hasRelease: false),
            CodeTag(name: "nightly", commitSHA: "c", date: nil, hasRelease: false)
        ])
        browser.branchesResult = .success([
            CodeBrowsingFixtures.branch("main", sha: sha, isDefault: true),
            CodeBrowsingFixtures.branch("develop", sha: "d00d")
        ])
    }

    override func tearDown() async throws {
        keychain = nil
        analytics = nil
        notifications = nil
        accessCache = nil
        browser = nil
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
        CodeHostFixtures.repository(host, path: "octocat/hello", id: "1", branch: "main")
    }

    private func makeTag(_ writer: MockReleaseWriter, kind: CodeTagKind = .annotated) -> CodeNewTagViewModel {
        CodeNewTagViewModel(repository: repository(writer.host), account: account(writer.host), kind: kind, keychain: keychain,
                            analytics: analytics, providers: MockReleaseProviderFactory(writer: writer, browser: browser),
                            accessCache: accessCache, notificationCenter: notifications)
    }

    private func makeRelease(_ writer: MockReleaseWriter, prefilledTag: String? = nil) -> CodeNewReleaseViewModel {
        CodeNewReleaseViewModel(repository: repository(writer.host), account: account(writer.host), prefilledTag: prefilledTag,
                                keychain: keychain, analytics: analytics,
                                providers: MockReleaseProviderFactory(writer: writer, browser: browser),
                                accessCache: accessCache, notificationCenter: notifications)
    }

    private func actions(_ name: AnalyticsAction) -> [AnalyticsEvent] {
        analytics.trackedEvents.filter { $0.parameters[AnalyticsParameterKey.actionName] == .string(name.rawValue) }
    }

    private func changes() -> XCTestExpectation {
        expectation(forNotification: .codeReleasesDidChange, object: nil, notificationCenter: notifications)
    }

    // MARK: - New Tag: loading and name

    func testLoadSuggestsThePatchVersionAndTheAutoMessage() async {
        let viewModel = makeTag(MockReleaseWriter(host: .github))

        await viewModel.load()

        XCTAssertTrue(viewModel.uiState.hasLoaded)
        XCTAssertEqual(viewModel.uiState.form.name, "v2.6.1")
        XCTAssertEqual(viewModel.uiState.form.suggestions.map(\.name), ["v2.6.1", "v2.7.0", "v3.0.0"])
        XCTAssertEqual(viewModel.uiState.message, "Release v2.6.1")
        XCTAssertEqual(viewModel.uiState.branch, "main")
        XCTAssertEqual(viewModel.uiState.targetDescription, "main (e81c2d4)")
        XCTAssertTrue(viewModel.uiState.canCreate)
    }

    func testATakenOrInvalidNameBlocksCreate() async {
        let viewModel = makeTag(MockReleaseWriter(host: .github))
        await viewModel.load()

        viewModel.setName("v2.5.0")
        XCTAssertEqual(viewModel.uiState.nameIssue, .exists)
        XCTAssertFalse(viewModel.uiState.canCreate)

        viewModel.setName("v2..6")
        XCTAssertEqual(viewModel.uiState.nameIssue, .invalid)
        XCTAssertFalse(viewModel.uiState.canCreate)

        viewModel.pick(viewModel.uiState.form.suggestions[1])
        XCTAssertEqual(viewModel.uiState.form.name, "v2.7.0")
        XCTAssertEqual(viewModel.uiState.message, "Release v2.7.0", "The message follows the name")
        XCTAssertTrue(viewModel.uiState.canCreate)
    }

    func testATypedMessageStopsFollowingTheNameAndAnEmptyOneBlocksAnAnnotatedTag() async {
        let viewModel = makeTag(MockReleaseWriter(host: .github))
        await viewModel.load()

        viewModel.setMessage("  ")
        viewModel.setName("v2.6.2")
        XCTAssertEqual(viewModel.uiState.message, "  ")
        XCTAssertFalse(viewModel.uiState.canCreate, "Annotated needs a message")

        viewModel.setKind(.lightweight)
        XCTAssertTrue(viewModel.uiState.canCreate)
        XCTAssertNil(viewModel.uiState.draft?.message)
    }

    func testTheCommitSourceOffersTheBranchsRecentCommits() async {
        browser.commitPages[MockCodeHostBrowser.pageKey(branch: "develop", cursor: nil)] =
            .success(CodePage(items: CodeBrowsingFixtures.commits(0..<14), nextCursor: "2"))
        let viewModel = makeTag(MockReleaseWriter(host: .github))
        await viewModel.load()

        await viewModel.selectBranch("develop")
        await viewModel.setSource(.commit)

        XCTAssertEqual(viewModel.uiState.commits.count, CodeNewTagViewModel.recentCommits)
        XCTAssertEqual(viewModel.uiState.selectedCommitSHA, CodeBrowsingFixtures.commit(0).sha)
        viewModel.selectCommit(CodeBrowsingFixtures.commit(3).sha)
        XCTAssertEqual(viewModel.uiState.targetSHA, CodeBrowsingFixtures.commit(3).sha)
        XCTAssertEqual(viewModel.uiState.targetDescription, String(CodeBrowsingFixtures.commit(3).sha.prefix(7)))
    }

    // MARK: - New Tag: create

    func testCreateSendsTheDraftAndTellsTheLists() async {
        let writer = MockReleaseWriter(host: .gitlab)
        let viewModel = makeTag(writer)
        await viewModel.load()
        let changed = changes()

        await viewModel.create()

        await fulfillment(of: [changed], timeout: 1)
        XCTAssertEqual(writer.tagDrafts, [CodeTagDraft(name: "v2.6.1", commitSHA: sha, message: "Release v2.6.1")])
        XCTAssertEqual(viewModel.uiState.created?.name, "v2.6.1")
        XCTAssertEqual(viewModel.uiState.createdTarget, "main (e81c2d4)")
        XCTAssertTrue(viewModel.uiState.offersRelease)
        XCTAssertFalse(viewModel.uiState.canCreate, "Once")
        let event = actions(.createTag).last
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.result], .string("success"))
        XCTAssertEqual(event?.parameters[AnalyticsParameterKey.mode], .string("annotated"))
    }

    func testALightweightTagOnAzureOffersNoRelease() async {
        let writer = MockReleaseWriter(host: .azureDevOps)
        let viewModel = makeTag(writer, kind: .lightweight)
        await viewModel.load()

        await viewModel.create()

        XCTAssertEqual(writer.tagDrafts.first?.message, nil)
        XCTAssertNotNil(viewModel.uiState.created)
        XCTAssertFalse(viewModel.uiState.offersRelease)
        XCTAssertEqual(actions(.createTag).last?.parameters[AnalyticsParameterKey.mode], .string("lightweight"))
    }

    func testARuleIsShownInlineUntilTheNameChanges() async {
        let writer = MockReleaseWriter(host: .github)
        writer.tagError = CodeRefWriteError.blocked(hostMessage: "Repository rule violations found")
        let viewModel = makeTag(writer)
        await viewModel.load()

        await viewModel.create()

        XCTAssertTrue(viewModel.uiState.isBlocked)
        XCTAssertNil(viewModel.uiState.errorMessage)
        XCTAssertFalse(viewModel.uiState.canCreate)
        XCTAssertEqual(actions(.createTag).last?.parameters[AnalyticsParameterKey.errorCode], .string("blocked"))
        viewModel.setName("v2.6.9")
        XCTAssertFalse(viewModel.uiState.isBlocked)
    }

    func testATakenNameIsAnAlert() async {
        let writer = MockReleaseWriter(host: .github)
        writer.tagError = CodeRefWriteError.alreadyExists
        let viewModel = makeTag(writer)
        await viewModel.load()

        await viewModel.create()

        XCTAssertEqual(viewModel.uiState.errorMessage, CodeReleaseCreationCopy.alreadyExists)
        XCTAssertNil(viewModel.uiState.created)
        viewModel.dismissError()
        XCTAssertNil(viewModel.uiState.errorMessage)
    }

    func testAMissingScopeMarksTheTokenReadOnlyForTheNextScreen() async {
        let writer = MockReleaseWriter(host: .github)
        writer.tagError = CodeHostError.missingScope
        let viewModel = makeTag(writer)
        await viewModel.load()

        await viewModel.create()

        XCTAssertTrue(viewModel.uiState.isReadOnly)
        XCTAssertFalse(viewModel.uiState.canCreate)
        let next = makeTag(MockReleaseWriter(host: .github))
        XCTAssertTrue(next.uiState.isReadOnly, "Known without a call")

        next.tokenUpdateDidFinish()
        XCTAssertFalse(next.uiState.isReadOnly)
        XCTAssertFalse(makeTag(MockReleaseWriter(host: .github)).uiState.isReadOnly)
    }

    func testAKnownReadOnlyTokenSendsNothing() async {
        let writer = MockReleaseWriter(host: .github)
        let viewModel = makeTag(writer)
        await viewModel.load()
        accessCache.markReadOnly(accountId: "acc-github")

        // canCreate stays on until the screen learns it; the runner refuses.
        await viewModel.create()

        XCTAssertTrue(writer.tagDrafts.isEmpty)
        XCTAssertTrue(viewModel.uiState.isReadOnly)
    }

    func testWithoutCredentialsTheLoadFails() async {
        let viewModel = CodeNewTagViewModel(repository: repository(.github), account: CodeHostFixtures.account(.github, id: "gone"),
                                            keychain: keychain, analytics: analytics,
                                            providers: MockReleaseProviderFactory(writer: MockReleaseWriter(host: .github), browser: browser),
                                            accessCache: accessCache, notificationCenter: notifications)

        await viewModel.load()

        XCTAssertNotNil(viewModel.uiState.loadError)
        XCTAssertFalse(viewModel.uiState.canCreate)
    }

    // MARK: - New Release: steps

    func testTheWizardWalksForwardAndBackAndTracksEachStep() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .github))
        await viewModel.load()
        XCTAssertEqual(viewModel.uiState.tagName, "v2.6.1")
        XCTAssertEqual(viewModel.uiState.title, "v2.6.1", "The title follows the tag")

        viewModel.next()
        XCTAssertEqual(viewModel.uiState.step, .notes)
        XCTAssertEqual(viewModel.uiState.previousTag, "v2.6.0")
        viewModel.next()
        viewModel.next()
        XCTAssertEqual(viewModel.uiState.step, .review)
        viewModel.next()
        XCTAssertEqual(viewModel.uiState.step, .review)
        viewModel.back()
        XCTAssertEqual(viewModel.uiState.step, .options)

        let steps = analytics.trackedEvents.compactMap { $0.parameters[AnalyticsParameterKey.step] }
        XCTAssertEqual(steps, [.string("2"), .string("3"), .string("4")])
    }

    func testATakenTagNameKeepsTheWizardOnTheFirstStep() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .github))
        await viewModel.load()

        viewModel.setTagName("v2.6.0")
        viewModel.next()

        XCTAssertFalse(viewModel.uiState.canContinueFromTag)
        XCTAssertEqual(viewModel.uiState.step, .tag)
    }

    func testAnExistingTagIsOneWithoutARelease() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .github))
        await viewModel.load()

        viewModel.setTagMode(.existing)

        XCTAssertEqual(viewModel.uiState.existingTags.map(\.name), ["v2.5.0", "nightly"])
        XCTAssertEqual(viewModel.uiState.selectedExistingTag, "v2.5.0")
        XCTAssertEqual(viewModel.uiState.title, "v2.5.0")
        XCTAssertTrue(viewModel.uiState.canContinueFromTag)
        viewModel.selectExistingTag("v2.6.0")
        XCTAssertFalse(viewModel.uiState.canContinueFromTag, "It has a release")
        viewModel.selectExistingTag("nightly")
        viewModel.next()
        XCTAssertEqual(viewModel.uiState.previousTag, "v2.6.0", "Not a version: the newest other tag")
        XCTAssertNil(viewModel.uiState.draft.newTagTarget)
    }

    func testAPrefilledTagStartsOnTheExistingTag() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .github), prefilledTag: "v2.5.0")
        await viewModel.load()

        XCTAssertEqual(viewModel.uiState.tagMode, .existing)
        XCTAssertEqual(viewModel.uiState.tagName, "v2.5.0")
        XCTAssertTrue(viewModel.uiState.canContinueFromTag)
    }

    func testAzureShowsTheEmptyStateAndLoadsNothing() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .azureDevOps))

        await viewModel.load()

        XCTAssertTrue(viewModel.uiState.isUnsupportedHost)
        XCTAssertTrue(viewModel.uiState.hasLoaded)
        XCTAssertEqual(browser.tagsCalls, 0)
    }

    // MARK: - New Release: notes

    func testGenerateNotesAsksForTheTagBranchAndPreviousTag() async {
        let writer = MockReleaseWriter(host: .github)
        let viewModel = makeRelease(writer)
        await viewModel.load()
        viewModel.next()
        viewModel.setPreview(true)

        await viewModel.generateNotes()

        XCTAssertEqual(writer.notesRequests, [CodeReleaseNotesRequest(tagName: "v2.6.1", target: "main", previousTag: "v2.6.0")])
        XCTAssertEqual(viewModel.uiState.notes, "## What's Changed")
        XCTAssertTrue(viewModel.uiState.notesGenerated)
        XCTAssertFalse(viewModel.uiState.isPreview)
        XCTAssertTrue(actions(.createRelease).isEmpty)
        XCTAssertEqual(actions(.generateReleaseNotes).count, 1)
    }

    func testAFailedGenerationIsAnAlertWithItsTitle() async {
        let writer = MockReleaseWriter(host: .github)
        writer.notesResult = .failure(CodeHostError.server(statusCode: 500))
        let viewModel = makeRelease(writer)
        await viewModel.load()

        await viewModel.generateNotes()

        XCTAssertEqual(viewModel.uiState.errorTitle, CodeReleaseCreationCopy.notesFailed)
        XCTAssertNotNil(viewModel.uiState.errorMessage)
        XCTAssertEqual(viewModel.uiState.notes, "")
    }

    // MARK: - New Release: GitHub options

    func testADraftOrAPrereleaseLocksLatestOff() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .github))
        await viewModel.load()
        XCTAssertTrue(viewModel.uiState.effectiveMakeLatest)

        viewModel.setDraft(true)
        XCTAssertTrue(viewModel.uiState.isLatestLocked)
        XCTAssertFalse(viewModel.uiState.effectiveMakeLatest)
        viewModel.setMakeLatest(false)
        XCTAssertTrue(viewModel.uiState.makeLatest, "Locked: ignored")
        XCTAssertEqual(viewModel.uiState.mode, "draft")

        viewModel.setDraft(false)
        viewModel.setPrerelease(true)
        XCTAssertFalse(viewModel.uiState.draft.makeLatest)
        XCTAssertEqual(viewModel.uiState.mode, "prerelease")

        viewModel.setPrerelease(false)
        viewModel.setMakeLatest(false)
        XCTAssertFalse(viewModel.uiState.draft.makeLatest)
        XCTAssertEqual(viewModel.uiState.mode, "published")
    }

    func testPublishOnGitHubSendsTheDraftAndTellsTheLists() async {
        let writer = MockReleaseWriter(host: .github)
        let viewModel = makeRelease(writer)
        await viewModel.load()
        viewModel.next()
        viewModel.setTitle("  Trails  ")
        viewModel.setNotes("## Notes\n")
        viewModel.next()
        viewModel.setDraft(true)
        XCTAssertFalse(viewModel.uiState.canPublish, "Only on Review")
        viewModel.next()
        let changed = changes()

        await viewModel.publish()

        await fulfillment(of: [changed], timeout: 1)
        var expected = CodeReleaseDraft(tagName: "v2.6.1", newTagTarget: "main", name: "Trails", notes: "## Notes")
        expected.isDraft = true
        expected.makeLatest = false
        XCTAssertEqual(writer.releaseDrafts, [expected])
        XCTAssertEqual(viewModel.uiState.published?.id, "77")
        XCTAssertEqual(viewModel.uiState.publishedDraft, expected)
        XCTAssertFalse(viewModel.uiState.canPublish)
        viewModel.back()
        XCTAssertEqual(viewModel.uiState.step, .review, "No way back once published")
        XCTAssertEqual(actions(.createRelease).last?.parameters[AnalyticsParameterKey.mode], .string("draft"))
    }

    func testAnEmptyTitleIsTheTagName() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .github))
        await viewModel.load()

        viewModel.setTitle(" ")

        XCTAssertEqual(viewModel.uiState.draft.name, "v2.6.1")
    }

    func testABlockedReleaseIsInlineAndAMissingScopeIsReadOnly() async {
        let writer = MockReleaseWriter(host: .github)
        writer.releaseError = CodeRefWriteError.blocked(hostMessage: nil)
        let viewModel = makeRelease(writer)
        await viewModel.load()
        viewModel.next(); viewModel.next(); viewModel.next()

        await viewModel.publish()
        XCTAssertTrue(viewModel.uiState.isBlocked)
        XCTAssertNil(viewModel.uiState.errorMessage)
        viewModel.back()
        XCTAssertFalse(viewModel.uiState.isBlocked)

        viewModel.next()
        writer.releaseError = CodeHostError.missingScope
        await viewModel.publish()
        XCTAssertTrue(viewModel.uiState.isReadOnly)
        XCTAssertFalse(viewModel.uiState.canPublish)
    }

    func testARejectedReleaseIsAnAlert() async {
        let writer = MockReleaseWriter(host: .github)
        writer.releaseError = CodeRefWriteError.rejected(hostMessage: "Validation Failed")
        let viewModel = makeRelease(writer)
        await viewModel.load()
        viewModel.next(); viewModel.next(); viewModel.next()

        await viewModel.publish()

        XCTAssertEqual(viewModel.uiState.errorTitle, CodeReleaseCreationCopy.publishFailed)
        XCTAssertEqual(viewModel.uiState.errorMessage, CodeReleaseCreationCopy.rejected(.github, hostMessage: "Validation Failed"))
        XCTAssertNil(viewModel.uiState.published)
    }

    // MARK: - New Release: GitLab options

    func testGitLabLoadsMilestonesAndSendsDateMilestonesLinksAndTagMessage() async {
        let writer = MockReleaseWriter(host: .gitlab)
        writer.milestonesResult = .success(["2.6.1", "2.7"])
        let viewModel = makeRelease(writer)
        await viewModel.load()
        XCTAssertEqual(viewModel.uiState.milestoneOptions, ["2.6.1", "2.7"])

        viewModel.setTagMessage(" Release 2.6.1 ")
        viewModel.next(); viewModel.next()
        viewModel.toggleMilestone("2.7")
        viewModel.toggleMilestone("2.6.1")
        viewModel.toggleMilestone("2.6.1")
        let date = Date(timeIntervalSince1970: 1_797_933_600)
        viewModel.setScheduled(true)
        viewModel.setReleaseDate(date)
        XCTAssertTrue(viewModel.uiState.isUpcoming)
        XCTAssertFalse(viewModel.addLink(name: "App", url: "http://example.com/App.ipa", type: .package), "https only")
        XCTAssertFalse(viewModel.addLink(name: "App", url: "not a url", type: .package))
        XCTAssertTrue(viewModel.addLink(name: " ", url: " https://example.com/App.ipa ", type: .package))
        XCTAssertEqual(viewModel.uiState.links.first?.name, "App.ipa", "No name: the file name")
        viewModel.next()

        await viewModel.publish()

        let sent = writer.releaseDrafts.first
        XCTAssertEqual(sent?.tagMessage, "Release 2.6.1")
        XCTAssertEqual(sent?.newTagTarget, "main")
        XCTAssertEqual(sent?.milestones, ["2.7"])
        XCTAssertEqual(sent?.releasedAt, date)
        XCTAssertEqual(sent?.links.map(\.url.absoluteString), ["https://example.com/App.ipa"])
        XCTAssertEqual(sent?.isDraft, false)
        XCTAssertEqual(actions(.createRelease).last?.parameters[AnalyticsParameterKey.mode], .string("scheduled"))
    }

    func testGitLabUnscheduledSendsNoDateAndAnExistingTagNoMessage() async {
        let writer = MockReleaseWriter(host: .gitlab)
        let viewModel = makeRelease(writer)
        await viewModel.load()
        viewModel.setTagMessage("Release")
        viewModel.setTagMode(.existing)

        let draft = viewModel.uiState.draft

        XCTAssertNil(draft.releasedAt)
        XCTAssertNil(draft.tagMessage)
        XCTAssertNil(draft.newTagTarget)
        XCTAssertEqual(viewModel.uiState.mode, "published")
    }

    func testRemovingALink() async {
        let viewModel = makeRelease(MockReleaseWriter(host: .gitlab))
        _ = viewModel.addLink(name: "A", url: "https://example.com/a", type: .other)
        _ = viewModel.addLink(name: "B", url: "https://example.com/b", type: .runbook)

        viewModel.removeLink(viewModel.uiState.links[0].id)

        XCTAssertEqual(viewModel.uiState.links.map(\.name), ["B"])
        XCTAssertEqual(analytics.trackedEvents.filter { $0.parameters[AnalyticsParameterKey.buttonName] == .string(AnalyticsButton.addReleaseLink.rawValue) }.count, 2)
    }
}
