import XCTest
@testable import StackConnect

/// The pure parts of tag and release creation: git's tag name rules, the
/// semantic version chips, the tag name form, GitHub's `make_latest`, the
/// notes built from commits (GitLab) and the tag the notes compare with.
final class CodeReleaseCreationModelTests: XCTestCase {

    // MARK: - Tag name

    func testValidTagNames() {
        for name in ["v2.6.1", "2.6.1", "release/2026-12", "v1.0.0-beta.1", "build+42", "a"] {
            XCTAssertTrue(CodeTagName.isValid(name), name)
        }
    }

    func testInvalidTagNamesFollowGitRefRules() {
        for name in ["", "@", "v 1", "v1~", "v^1", "a:b", "a?", "a*", "a[b", "a\\b", "a..b", "a@{1}", "-v1", "/v1", "v1/", "v1.",
                     "a//b", "a/.b", ".a", "a.lock", "a/b.lock", "v1\t", "v\u{7}1"] {
            XCTAssertFalse(CodeTagName.isValid(name), name.debugDescription)
        }
    }

    func testIssueOrderIsEmptyThenInvalidThenTaken() {
        XCTAssertEqual(CodeTagName.issue(of: "", existing: ["v1"]), .empty)
        XCTAssertEqual(CodeTagName.issue(of: "v 1", existing: ["v 1"]), .invalid)
        XCTAssertEqual(CodeTagName.issue(of: "v1", existing: ["v1"]), .exists)
        XCTAssertNil(CodeTagName.issue(of: "v2", existing: ["v1"]))
    }

    func testTagDraftTrimsTheMessageAndAnEmptyOneIsLightweight() {
        XCTAssertEqual(CodeTagDraft(name: "v1", commitSHA: "a", message: "  Release\n").message, "Release")
        XCTAssertTrue(CodeTagDraft(name: "v1", commitSHA: "a", message: "m").isAnnotated)
        XCTAssertFalse(CodeTagDraft(name: "v1", commitSHA: "a", message: " \n ").isAnnotated)
        XCTAssertFalse(CodeTagDraft(name: "v1", commitSHA: "a").isAnnotated)
    }

    // MARK: - Semantic version

    func testParsingKeepsThePrefixAndThePrerelease() throws {
        let version = try XCTUnwrap(CodeSemanticVersion("v2.6.0-rc.1+build.5"))
        XCTAssertEqual(version.prefix, "v")
        XCTAssertEqual([version.major, version.minor, version.patch], [2, 6, 0])
        XCTAssertEqual(version.prerelease, "rc.1")
        XCTAssertFalse(version.isStable)
        XCTAssertEqual(CodeSemanticVersion("2.6.0")?.prefix, "")
        for name in ["v2.6", "release-2", "02.1.0", "v2.6.0.1", "latest"] {
            XCTAssertNil(CodeSemanticVersion(name), name)
        }
    }

    func testBumpsResetTheLowerNumbersAndKeepThePrefix() throws {
        let version = try XCTUnwrap(CodeSemanticVersion("v2.6.3"))
        XCTAssertEqual(version.bumped(.patch).name, "v2.6.4")
        XCTAssertEqual(version.bumped(.minor).name, "v2.7.0")
        XCTAssertEqual(version.bumped(.major).name, "v3.0.0")
        XCTAssertEqual(CodeSemanticVersion("1.9.9")?.bumped(.minor).name, "1.10.0")
    }

    func testOrderingIsNumericAndAPrereleaseComesBeforeItsVersion() throws {
        func version(_ name: String) throws -> CodeSemanticVersion { try XCTUnwrap(CodeSemanticVersion(name)) }
        XCTAssertLessThan(try version("v2.9.0"), try version("v2.10.0"))
        XCTAssertLessThan(try version("v2.6.0-rc.1"), try version("v2.6.0"))
        XCTAssertLessThan(try version("v2.6.0-rc.2"), try version("v2.6.0-rc.10"))
    }

    func testLatestStableIgnoresPrereleasesAndOtherNames() {
        XCTAssertEqual(CodeSemanticVersion.latestStable(in: ["v2.6.0", "v2.10.0", "v3.0.0-beta.1", "nightly", "v2.9.9"])?.name, "v2.10.0")
        XCTAssertNil(CodeSemanticVersion.latestStable(in: ["nightly", "v3.0.0-beta.1"]))
    }

    func testSuggestionsArePatchMinorMajorOfTheLatest() {
        let suggested = CodeVersionSuggestion.suggestions(from: ["v2.5.9", "v2.6.0", "v2.7.0-rc.1"])
        XCTAssertEqual(suggested.latest?.name, "v2.6.0")
        XCTAssertEqual(suggested.suggestions.map(\.bump), [.patch, .minor, .major])
        XCTAssertEqual(suggested.suggestions.map(\.name), ["v2.6.1", "v2.7.0", "v3.0.0"])
        XCTAssertTrue(CodeVersionSuggestion.suggestions(from: ["nightly"]).suggestions.isEmpty)
    }

    // MARK: - Tag name form

    func testTheFormStartsWithThePatchSuggestionAndChecksTakenNames() {
        var form = CodeTagNameForm()
        form.setTags(["v2.6.0", "v2.5.0"])
        XCTAssertEqual(form.name, "v2.6.1")
        XCTAssertNil(form.issue)
        XCTAssertTrue(form.isSelected(form.suggestions[0]))

        form.setName("  v2.6.0 ")
        XCTAssertEqual(form.name, "v2.6.0", "Trimmed")
        XCTAssertEqual(form.issue, .exists)
        XCTAssertFalse(form.isSelected(form.suggestions[0]))
    }

    func testTheFormKeepsATypedNameAndHasNoChipsWithoutVersions() {
        var form = CodeTagNameForm()
        form.setName("hotfix")
        form.setTags(["v1.0.0"])
        XCTAssertEqual(form.name, "hotfix")

        var plain = CodeTagNameForm()
        plain.setTags(["nightly"])
        XCTAssertEqual(plain.name, "")
        XCTAssertEqual(plain.issue, .empty)
        XCTAssertTrue(plain.suggestions.isEmpty)
    }

    func testDescribeShowsTheShortSHA() {
        XCTAssertEqual(CodeTagSources.describe(branch: "main", sha: "e81c2d4a1b2c"), "main (e81c2d4)")
        XCTAssertEqual(CodeTagSources.describe(branch: "main", sha: nil), "main")
    }

    // MARK: - Release draft

    func testGitHubMakeLatestIsFalseForADraftOrAPrerelease() {
        var draft = CodeReleaseDraft(tagName: "v1", newTagTarget: nil, name: "v1", notes: "")
        XCTAssertEqual(draft.gitHubMakeLatest, "true")
        draft.makeLatest = false
        XCTAssertEqual(draft.gitHubMakeLatest, "false")
        draft.makeLatest = true
        draft.isDraft = true
        XCTAssertEqual(draft.gitHubMakeLatest, "false")
        draft.isDraft = false
        draft.isPrerelease = true
        XCTAssertEqual(draft.gitHubMakeLatest, "false")
    }

    func testRefWriteErrorCategories() {
        XCTAssertEqual(CodeRefWriteError.alreadyExists.category, "already_exists")
        XCTAssertEqual(CodeRefWriteError.blocked(hostMessage: "x").category, "blocked")
        XCTAssertEqual(CodeRefWriteError.rejected(hostMessage: nil).category, "action_rejected")
    }

    // MARK: - Notes builder

    func testNotesListTheCommitsNewestFirstWithShortSHAs() {
        let commits = [CodeCommit(sha: "7d2e1f3bbbbbbb", title: "Add watchOS slice", author: nil, date: nil, webURL: nil),
                       CodeCommit(sha: "a41c9e0aaaaaaa", title: "Fix Kyoto panic", author: nil, date: nil, webURL: nil)]

        XCTAssertEqual(CodeReleaseNotesBuilder.notes(commits: commits, since: "v2.6.0"),
                       "## Changes since v2.6.0\n\n- Add watchOS slice (7d2e1f3)\n- Fix Kyoto panic (a41c9e0)")
        XCTAssertEqual(CodeReleaseNotesBuilder.notes(commits: [], since: nil), "## Changes\n\n- No changes")
    }

    func testNotesCountTheCommitsPastTheCap() {
        let commits = (0..<33).map { CodeCommit(sha: String(format: "%040d", $0), title: "C\($0)", author: nil, date: nil, webURL: nil) }

        let lines = CodeReleaseNotesBuilder.notes(commits: commits, since: nil).components(separatedBy: "\n")

        XCTAssertEqual(lines.count, 2 + CodeReleaseNotesBuilder.maxCommits + 1)
        XCTAssertEqual(lines.last, "- 3 more commits")
        let one = (0..<31).map { CodeCommit(sha: "\($0)", title: "C", author: nil, date: nil, webURL: nil) }
        XCTAssertTrue(CodeReleaseNotesBuilder.notes(commits: one, since: nil).hasSuffix("- 1 more commit"))
    }

    // MARK: - Previous tag

    func testThePreviousTagIsTheHighestStableVersionBelowTheRelease() {
        let tags = ["v2.7.0", "v2.6.1-rc.1", "v2.6.0", "v2.5.0", "nightly"]
        XCTAssertEqual(CodeNewReleaseUiState.suggestedPreviousTag(for: "v2.6.1", among: tags), "v2.6.0")
        XCTAssertEqual(CodeNewReleaseUiState.suggestedPreviousTag(for: "v2.6.0", among: tags), "v2.5.0")
    }

    func testWithoutALowerVersionThePreviousTagIsTheNewestOther() {
        XCTAssertEqual(CodeNewReleaseUiState.suggestedPreviousTag(for: "hotfix", among: ["nightly", "v1.0.0"]), "nightly")
        XCTAssertEqual(CodeNewReleaseUiState.suggestedPreviousTag(for: "v0.1.0", among: ["v0.1.0", "v1.0.0"]), "v1.0.0")
        XCTAssertNil(CodeNewReleaseUiState.suggestedPreviousTag(for: "v1.0.0", among: ["v1.0.0"]))
    }

    func testTheDefaultReleaseDateIsTomorrowAtTen() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 15, minute: 42)))

        let date = CodeNewReleaseUiState.defaultReleaseDate(after: now, calendar: calendar)

        XCTAssertEqual(calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date),
                       DateComponents(year: 2026, month: 12, day: 17, hour: 10, minute: 0))
    }
}
