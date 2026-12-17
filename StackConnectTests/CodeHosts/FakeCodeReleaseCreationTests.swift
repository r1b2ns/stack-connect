#if DEBUG
import XCTest
@testable import StackConnect

/// Tag and release creation in the fake data mode
/// (`FakeCodeReleaseWriteStore`): a new tag joins the Tags list, a new
/// release the Releases list and marks its tag, a taken name and the
/// `release/` rule are refused, a GitHub draft doesn't create its tag and
/// Azure DevOps has no releases.
final class FakeCodeReleaseCreationTests: XCTestCase {

    /// Now: a created tag is dated `Date()`, so the catalog must be dated
    /// before it for "newest first".
    private let clock = FakeClock(now: Date())

    override func setUp() async throws {
        try await super.setUp()
        FakeCodeReleaseWriteStore.shared.reset()
    }

    override func tearDown() async throws {
        FakeCodeReleaseWriteStore.shared.reset()
        try await super.tearDown()
    }

    private func trailhead(_ host: CodeHostKind) throws -> FakeCodeHostCatalog.Repository {
        let path: String
        switch host {
        case .github:      path = "northwind-labs/trailhead-ios"
        case .gitlab:      path = "northwind/mobile/trailhead-android"
        case .azureDevOps: path = "northwind/Mobile/Trailhead"
        }
        return try XCTUnwrap(FakeCodeHostCatalog.repositories(for: host, clock: clock).first { $0.repository.fullPath == path })
    }

    private func tip(of entry: FakeCodeHostCatalog.Repository) throws -> String {
        try XCTUnwrap(entry.browsing.commitsByBranch[entry.browsing.defaultBranch]?.first?.sha)
    }

    func testANewTagJoinsTheTagsListOnEveryHost() async throws {
        for host in CodeHostKind.allCases {
            let entry = try trailhead(host)
            let sut = FakeCodeHostProvider(host: host, clock: clock)

            let tag = try await sut.createTag(CodeTagDraft(name: "v9.9.9", commitSHA: try tip(of: entry), message: "Release"),
                                              in: entry.repository)

            XCTAssertEqual(tag.name, "v9.9.9", "\(host)")
            let names = try await sut.tagList(in: entry.repository).map(\.name)
            XCTAssertEqual(names.first, "v9.9.9", "\(host): newest first")
        }
    }

    func testATakenNameAndTheProtectedPatternAreRefused() async throws {
        let entry = try trailhead(.github)
        let sut = FakeCodeHostProvider(host: .github, clock: clock)
        let existing = try XCTUnwrap(entry.browsing.tags.first?.name)
        let sha = try tip(of: entry)

        do {
            _ = try await sut.createTag(CodeTagDraft(name: existing, commitSHA: sha), in: entry.repository)
            XCTFail("Expected a taken name")
        } catch let error as CodeRefWriteError {
            XCTAssertEqual(error, .alreadyExists)
        }
        do {
            _ = try await sut.createTag(CodeTagDraft(name: "release/2026-12", commitSHA: sha), in: entry.repository)
            XCTFail("Expected a rule")
        } catch let error as CodeRefWriteError {
            XCTAssertEqual(error, .blocked(hostMessage: nil))
        }
    }

    func testAGitHubReleaseWithANewTagCreatesBothAndBecomesTheLatest() async throws {
        let entry = try trailhead(.github)
        let sut = FakeCodeHostProvider(host: .github, clock: clock)

        let release = try await sut.createRelease(CodeReleaseDraft(tagName: "v9.9.9", newTagTarget: entry.browsing.defaultBranch,
                                                                   name: "Trails", notes: "## Notes"), in: entry.repository)

        XCTAssertTrue(release.isLatest)
        let releases = try await sut.releases(in: entry.repository, cursor: nil).items
        XCTAssertEqual(releases.first?.tagName, "v9.9.9")
        XCTAssertEqual(releases.filter(\.isLatest).map(\.tagName), ["v9.9.9"], "The latest mark moved")
        let tag = try await sut.tagList(in: entry.repository).first { $0.name == "v9.9.9" }
        XCTAssertEqual(tag?.hasRelease, true)
    }

    func testAGitHubDraftDoesNotCreateItsTag() async throws {
        let entry = try trailhead(.github)
        let sut = FakeCodeHostProvider(host: .github, clock: clock)
        var draft = CodeReleaseDraft(tagName: "v9.9.9", newTagTarget: entry.browsing.defaultBranch, name: "v9.9.9", notes: "")
        draft.isDraft = true

        let release = try await sut.createRelease(draft, in: entry.repository)

        XCTAssertTrue(release.isDraft)
        XCTAssertFalse(release.isLatest)
        let names = try await sut.tagList(in: entry.repository).map(\.name)
        XCTAssertFalse(names.contains("v9.9.9"))
    }

    func testAScheduledGitLabReleaseIsUpcoming() async throws {
        let entry = try trailhead(.gitlab)
        let sut = FakeCodeHostProvider(host: .gitlab, clock: clock)
        var draft = CodeReleaseDraft(tagName: "v9.9.9", newTagTarget: entry.browsing.defaultBranch, name: "v9.9.9", notes: "")
        draft.releasedAt = Date().addingTimeInterval(86_400)

        let release = try await sut.createRelease(draft, in: entry.repository)

        XCTAssertTrue(release.isPrerelease, "Upcoming")
        XCTAssertFalse(release.isLatest)
        let milestones = try await sut.releaseMilestones(in: entry.repository)
        XCTAssertEqual(milestones, ["2.6.1", "2.7"])
    }

    func testAzureHasNoReleases() async throws {
        let entry = try trailhead(.azureDevOps)
        let sut = FakeCodeHostProvider(host: .azureDevOps, clock: clock)

        do {
            _ = try await sut.createRelease(CodeReleaseDraft(tagName: "v9", newTagTarget: nil, name: "v9", notes: ""), in: entry.repository)
            XCTFail("Expected no releases")
        } catch {
            XCTAssertEqual(error as? CodeHostError, .notFound)
        }
    }
}
#endif
