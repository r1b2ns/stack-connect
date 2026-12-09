import XCTest
@testable import StackConnect

/// Code navigation flags (`codeBrowsing`, `codeHostCIWrites` and the rule
/// that writes need browsing) and the browsing models: combined commit
/// status, run filters, workflow inputs, branch order, cached runs.
final class CodeNavigationModelTests: XCTestCase {

    // MARK: - Flags

    func testBothFlagsAreRemoteAndOffByDefault() {
        XCTAssertFalse(FeatureFlag.codeBrowsing.defaultValue)
        XCTAssertEqual(FeatureFlag.codeBrowsing.rawValue, "featureFlag.codeBrowsing")
        XCTAssertEqual(FeatureFlag.codeBrowsing.remoteConfigKey, "code_browsing_enabled")
        XCTAssertFalse(FeatureFlag.codeHostCIWrites.defaultValue)
        XCTAssertEqual(FeatureFlag.codeHostCIWrites.rawValue, "featureFlag.codeHostCIWrites")
        XCTAssertEqual(FeatureFlag.codeHostCIWrites.remoteConfigKey, "code_host_ci_writes_enabled")
        XCTAssertTrue(FeatureFlag.allCases.contains(.codeBrowsing))
        XCTAssertTrue(FeatureFlag.allCases.contains(.codeHostCIWrites))

        let flags = FeatureFlags.testing([:])
        XCTAssertFalse(flags.allowsCodeBrowsing)
        XCTAssertFalse(flags.allowsCodeHostCIWrites)
    }

    func testRemoteValuesTurnThemOn() {
        let suite = "CodeNavigationModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let remote = StubRemoteFeatureValues(values: ["code_browsing_enabled": true, "code_host_ci_writes_enabled": true])

        let flags = FeatureFlags(defaults: defaults, remoteValues: remote)

        XCTAssertTrue(flags.allowsCodeBrowsing)
        XCTAssertTrue(flags.allowsCodeHostCIWrites)
    }

    func testWritesNeedBrowsing() {
        XCTAssertFalse(FeatureFlags.testing([.codeBrowsing: false, .codeHostCIWrites: true]).allowsCodeHostCIWrites)
        XCTAssertFalse(FeatureFlags.testing([.codeBrowsing: true, .codeHostCIWrites: false]).allowsCodeHostCIWrites)
        XCTAssertTrue(FeatureFlags.testing([.codeBrowsing: true, .codeHostCIWrites: true]).allowsCodeHostCIWrites)
        XCTAssertTrue(FeatureFlags.testing([.codeBrowsing: true]).allowsCodeBrowsing)
    }

    // MARK: - Commit status

    func testCombinedStatusPrefersFailuresThenLiveRuns() {
        XCTAssertNil(CodePipelineStatus.combined([]))
        XCTAssertEqual(CodePipelineStatus.combined([.succeeded, .failed, .running]), .failed)
        XCTAssertEqual(CodePipelineStatus.combined([.succeeded, .queued]), .queued)
        XCTAssertEqual(CodePipelineStatus.combined([.succeeded, .running, .queued]), .running)
        XCTAssertEqual(CodePipelineStatus.combined([.succeeded, .skipped]), .succeeded)
        XCTAssertEqual(CodePipelineStatus.combined([.skipped]), .skipped)
    }

    func testPerCommitKeepsTheLatestRunOfEachWorkflow() {
        func run(_ id: String, sha: String, workflow: String, _ conclusion: CodePipelineConclusion, hour: Double) -> CodePipelineRun {
            CodePipelineRun(id: id, name: workflow, branch: "main", commitSHA: sha, state: .completed, conclusion: conclusion,
                            rawStatus: "", startedAt: Date(timeIntervalSince1970: hour * 3_600), finishedAt: nil, webURL: nil, workflowId: workflow)
        }
        let runs = [
            run("1", sha: "AAA", workflow: "ci", .failed, hour: 1),
            run("2", sha: "aaa", workflow: "ci", .succeeded, hour: 2),
            run("3", sha: "bbb", workflow: "ci", .succeeded, hour: 1),
            run("4", sha: "bbb", workflow: "lint", .failed, hour: 1)
        ]

        let statuses = CodePipelineStatus.perCommit(runs, shas: ["aaa", "bbb", "ccc"])

        XCTAssertEqual(statuses, ["aaa": .succeeded, "bbb": .failed], "A re-run that passed wins over the older failure")
    }

    // MARK: - Run filter

    func testRunFilterMatchesBranchStatusAndAuthor() {
        var run = CodeHostFixtures.run(.failed)
        run.author = "Octocat"
        let me = CodeHostUser(login: "octocat")

        XCTAssertTrue(CodeRunFilter.all.matches(run))
        XCTAssertTrue(CodeRunFilter(branch: "main", status: .failed, requestedBy: me).matches(run))
        XCTAssertFalse(CodeRunFilter(branch: "dev").matches(run))
        XCTAssertFalse(CodeRunFilter(status: .inProgress).matches(run))
        XCTAssertFalse(CodeRunFilter(requestedBy: CodeHostUser(login: "mona")).matches(run))
        XCTAssertTrue(CodeRunStatusFilter.inProgress.matches(.queued))
    }

    // MARK: - Workflow inputs

    func testInputsAcceptTheirValues() {
        let choice = CodeWorkflowInput(name: "white_label", kind: .choice, defaultValue: "amperia", options: ["amperia", "amperia-qa"], isRequired: true)
        XCTAssertTrue(choice.accepts(nil), "The default stands in")
        XCTAssertTrue(choice.accepts("amperia-qa"))
        XCTAssertFalse(choice.accepts("other"))

        let required = CodeWorkflowInput(name: "version", kind: .string, isRequired: true)
        XCTAssertFalse(required.accepts(""))
        XCTAssertTrue(required.accepts("2.6.0"))

        let flag = CodeWorkflowInput(name: "skip", kind: .boolean, defaultValue: "false", isRequired: false)
        XCTAssertTrue(flag.accepts("true"))
        XCTAssertFalse(flag.accepts("yes"))
        XCTAssertTrue(CodeWorkflowInput(name: "notes", kind: .string, isRequired: false).accepts(nil))
    }

    // MARK: - Branches and commits

    func testBranchesSortDefaultFirstThenNewest() {
        let old = CodeBranch(name: "b-old", isDefault: false, isProtected: false, lastCommitDate: Date(timeIntervalSince1970: 1))
        let new = CodeBranch(name: "a-new", isDefault: false, isProtected: false, lastCommitDate: Date(timeIntervalSince1970: 100))
        let main = CodeBranch(name: "main", isDefault: true, isProtected: true, lastCommitDate: Date(timeIntervalSince1970: 0))
        let undated = CodeBranch(name: "c", isDefault: false, isProtected: false)

        XCTAssertEqual(CodeBranch.sorted([undated, old, new, main]).map(\.name), ["main", "a-new", "b-old", "c"])
    }

    func testABranchIsYoursByLoginNameOrEmail() {
        let branch = CodeBranch(name: "x", isDefault: false, isProtected: false, lastCommitAuthor: "Rubens", lastCommitAuthorLogin: "r1b2ns")

        XCTAssertTrue(branch.isAuthored(by: CodeHostUser(login: "R1B2NS")))
        XCTAssertTrue(branch.isAuthored(by: CodeHostUser(login: "other", displayName: "Rubens")))
        XCTAssertFalse(branch.isAuthored(by: CodeHostUser(login: "mona", displayName: "Mona")))
    }

    func testCommitDetailBodyAndCounts() {
        let files = [
            CodeFileChange(path: "a/b/c.swift", kind: .modified, additions: 3, deletions: 1),
            CodeFileChange(path: "d.swift", kind: .added, additions: 2, deletions: 0)
        ]
        let detail = CodeCommitDetail(commit: CodeCommit(sha: "s", title: "Title"), message: "Title\n\n  Body line\n", parentSHAs: [], files: files)

        XCTAssertEqual(detail.body, "Body line")
        XCTAssertEqual(detail.additions, 5)
        XCTAssertEqual(detail.deletions, 1)
        XCTAssertTrue(detail.hasLineCounts)
        XCTAssertNil(CodeCommitDetail(commit: CodeCommit(sha: "s", title: "T"), message: "T", parentSHAs: [], files: []).body)
        XCTAssertEqual(files[0].fileName, "c.swift")
        XCTAssertEqual(files[0].directory, "a/b")
        XCTAssertEqual(files[1].directory, "")
        XCTAssertEqual(CodeFileChangeKind.renamed.letter, "R")
    }

    // MARK: - Cached runs

    func testRunsCachedBeforeRunNumbersStillDecode() throws {
        let json = #"{"id":"1","state":"completed","conclusion":"succeeded","rawStatus":"success","name":"CI"}"#

        let run = try JSONDecoder().decode(CodePipelineRun.self, from: Data(json.utf8))

        XCTAssertNil(run.runNumber)
        XCTAssertNil(run.trigger)
        var updated = run
        updated.runNumber = "812"
        updated.trigger = .pullRequest
        let roundTrip = try JSONDecoder().decode(CodePipelineRun.self, from: JSONEncoder().encode(updated))
        XCTAssertEqual(roundTrip, updated)
    }
}
