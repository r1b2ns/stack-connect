#if DEBUG
import Foundation

/// Pull request reviews in the fake data mode (plan `pull-request-reviews.md`,
/// "Fake data"): the detail, reviewers, conversation, changed files (with
/// patches; Azure DevOps with contents, diffed on device) and checks of the
/// pull requests of the fake repositories. The same story on the Trailhead
/// repository of each host, after the prototype boards:
///
/// - #48 "feat(code): select tags like branches" by ana-lima: your review
///   pending, diego-s approved, marina-k requested changes; UI Tests failed
///   (merge blocked; on GitHub you may bypass the rules); 4 files (+35 −3)
///   and a 2-comment thread on `CodeTagsView.swift` line 42;
///
/// Every story pull request's checks are runs of its own head commit
/// (`Check`, added to the repository's runs): the checks card opens them,
/// the Runs list scoped to the head lists them and the pull request list
/// shows their CI dot. #46's head is the tip of `feature/projects` (its
/// running "Build & Test"), GitHub #42's the release run's commit.
/// - #47 "fix(today): pull request card opens the detail": yours, approved,
///   green, can be merged (Approve / Request changes not offered);
/// - #46 "refactor(projects): one column on iPhone" by diego-s: changes
///   requested, threads on two files, your review pending;
/// - #45 "chore: update appstoreconnect-swift-sdk": yours, conflicts;
/// - a draft (GitHub's "WIP: Apple Watch route preview", #44 "feat(ai):
///   assistant draft" elsewhere);
/// - the catalog's own pull requests: GitHub #43 approved and green (merge
///   allowed, squash preselected), #42 "Bump version to 3.2.0" waiting for
///   your review with its release run still running and Today's comments as
///   its conversation; GitLab #41 and Azure DevOps #41 approved and green.
///
/// Other repositories' pull requests get a plain detail
/// (`plainPullRequest`). Write access is the browsing one: GitHub can
/// write, GitLab only reads, Azure DevOps can't tell. What this session
/// sends is kept by `FakeReviewStore`.
enum FakeCodePullRequestCatalog {

    struct PullRequest: Sendable {
        var detail: CodePullRequestDetail
        var reviewers: [CodePullRequestReviewer]
        /// Oldest first.
        var threads: [CodeReviewThread]
        var files: [CodeFileChange]
        /// Azure DevOps: the files' contents at the base / head, by
        /// `FakeCodeBrowsingCatalog.contentKey(sha: headSHA, path:, side:)`.
        var contents: [String: String] = [:]
        /// Ids of runs of the repository's browsing runs (the run detail
        /// opens them, CI writes move them).
        var checkRunIds: [String] = []
    }

    /// A CI run of a pull request's head, added to the repository's runs.
    struct Check: Sendable {
        /// The run number (its id is `<externalId>-run-<number>`).
        let number: Int
        let name: String
        let workflowId: String
        let status: CodePipelineStatus
        /// How long it ran (a finished run).
        var minutes: Double = 5
    }

    // MARK: - Names the screens and tests rely on

    static let tagsPullRequest = 48
    static let ownApprovedPullRequest = 47
    static let changesRequestedPullRequest = 46
    static let conflictsPullRequest = 45
    static let draftPullRequest = 44
    static let tagsPullRequestTitle = "feat(code): select tags like branches"
    static let tagsViewPath = "StackConnect/Modules/CodeTags/CodeTagsView.swift"
    /// The line of `tagsViewPath` with marina-k's thread.
    static let tagsThreadLine = 42
    /// The Trailhead repository of each host: the full story.
    static let storyRepositories: Set<String> = ["northwind-labs/trailhead-ios", "northwind/mobile/trailhead-android", "northwind/Mobile/Trailhead"]

    // MARK: - Building

    /// `entry` with its pull requests' review data; the story's new pull
    /// requests join `entry.pullRequests` (newest first), so the repository
    /// list, the counts and Today see them too.
    static func addReviewData(to entry: FakeCodeHostCatalog.Repository, clock: FakeClock) -> FakeCodeHostCatalog.Repository {
        var entry = entry
        let repository = entry.repository
        var builder = Builder(entry: entry, clock: clock)
        if storyRepositories.contains(repository.fullPath) {
            builder.addStory()
        }
        for pull in builder.entry.pullRequests where builder.reviews[pull.number] == nil {
            builder.reviews[pull.number] = builder.plainPullRequest(pull)
        }
        entry = builder.entry
        entry.pullRequests = entry.pullRequests.map { pull in
            var pull = pull
            if pull.headSHA == nil { pull.headSHA = builder.reviews[pull.number]?.detail.headSHA }
            return pull
        }.sorted { $0.number > $1.number }
        entry.reviews = builder.reviews
        return entry
    }

    /// Builds one repository's pull requests.
    private struct Builder {
        var entry: FakeCodeHostCatalog.Repository
        let clock: FakeClock
        var reviews: [Int: PullRequest] = [:]

        var repository: CodeRepository { entry.repository }
        var host: CodeHostKind { repository.host }
        var me: CodeHostUser { FakeCodeHostProvider.user(for: host) }
        var defaultBranch: String { repository.defaultBranch ?? "main" }

        init(entry: FakeCodeHostCatalog.Repository, clock: FakeClock) {
            self.entry = entry
            self.clock = clock
        }

        // MARK: People

        /// The name a host shows: logins on GitHub / GitLab, display names on
        /// Azure DevOps.
        func person(_ login: String) -> String {
            guard host == .azureDevOps else { return login }
            let names = ["ana-lima": "Ana Lima", "diego-s": "Diego Santos", "marina-k": "Marina Kato",
                         "lukas-k": "Lukas Kramer", "mateus-r": "Mateus Rocha", "avery-j": "Jordan Avery"]
            return names[login] ?? login
        }

        /// The viewer's id as a reviewer (Azure DevOps keys reviewers by
        /// identity id; the fake user has none, its login stands for it).
        var viewerId: String { me.id ?? me.login }

        func reviewer(_ login: String, _ verdict: CodeReviewVerdict, required: Bool = false) -> CodePullRequestReviewer {
            let name = person(login)
            return CodePullRequestReviewer(id: host == .azureDevOps ? "id-\(login)" : login, login: login,
                                           displayName: host == .azureDevOps ? name : nil, verdict: verdict, isRequired: required)
        }

        func you(_ verdict: CodeReviewVerdict) -> CodePullRequestReviewer {
            CodePullRequestReviewer(id: viewerId, login: me.login, displayName: me.displayName, verdict: verdict, isViewer: true)
        }

        // MARK: Pieces

        func headSHA(_ number: Int) -> String { FakeCodeHostCatalog.sha("\(repository.fullPath)#pr\(number)", 1) }

        var baseSHA: String {
            entry.browsing.commitsByBranch[defaultBranch]?.first?.sha ?? FakeCodeHostCatalog.sha(repository.fullPath, 0)
        }

        func webURL(_ number: Int) -> URL? {
            let web = CodeHostWebURL.sanitized(repository.webURL)
            switch host {
            case .github:      return web?.appendingPathComponent("pull/\(number)")
            case .gitlab:      return web?.appendingPathComponent("-/merge_requests/\(number)")
            case .azureDevOps: return web?.appendingPathComponent("pullrequest/\(number)")
            }
        }

        func runId(_ number: Int) -> String { "\(repository.externalId)-run-\(number)" }

        /// `checks` as runs of `head` on `branch`, started `hoursAgo`, added
        /// to the repository's runs (newest first) when it has CI; the
        /// failed ones get the jobs and logs of the default branch's failed
        /// UI Tests run, so the run detail shows its failing step. Returns
        /// their ids.
        mutating func addCheckRuns(_ checks: [Check], head: String, branch: String, title: String, author: String,
                                   hoursAgo: Double) -> [String] {
            guard !checks.isEmpty, !entry.browsing.runs.isEmpty else { return [] }
            let template = FakeCodeBrowsingCatalog.failedUITestsRunId(repository)
            var ids: [String] = []
            for (index, check) in checks.enumerated() {
                let id = runId(check.number)
                let startedHoursAgo = hoursAgo - Double(index) * 0.01
                let state: CodePipelineState = check.status == .running ? .running : (check.status == .queued ? .queued : .completed)
                let conclusion: CodePipelineConclusion? = state == .completed ? CodePipelineConclusion(rawValue: check.status.rawValue) : nil
                let run = CodePipelineRun(
                    id: id, name: check.name, branch: branch, commitSHA: head, state: state, conclusion: conclusion,
                    rawStatus: check.status.rawValue, startedAt: clock.date(hoursAgo: startedHoursAgo),
                    finishedAt: state == .completed ? clock.date(hoursAgo: startedHoursAgo - check.minutes / 60) : nil,
                    webURL: FakeCodeBrowsingCatalog.runURL(repository, id: id), workflowId: check.workflowId, title: title,
                    author: author, runNumber: String(check.number), trigger: .pullRequest
                )
                entry.browsing.runs.append(run)
                if check.status == .failed, let jobs = entry.jobs[template] {
                    entry.jobs[id] = jobs.map { job in
                        let suffix = job.id.hasPrefix(template) ? String(job.id.dropFirst(template.count)) : "-\(job.id)"
                        if let excerpt = entry.excerpts[job.id] { entry.excerpts[id + suffix] = excerpt }
                        return CodePipelineJob(id: id + suffix, runId: id, name: job.name, stage: job.stage, state: job.state,
                                               conclusion: job.conclusion, rawStatus: job.rawStatus, startedAt: job.startedAt,
                                               finishedAt: job.finishedAt, webURL: run.webURL, steps: job.steps, hold: job.hold)
                    }
                }
                ids.append(id)
            }
            entry.browsing.runs.sort { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
            return ids
        }

        var allowedMethods: [CodeMergeMethod] {
            switch host {
            case .github:      return [.merge, .squash, .rebase]
            case .gitlab:      return [.squash, .merge]
            case .azureDevOps: return [.merge, .squash, .rebase, .rebaseMerge]
            }
        }

        func comment(_ id: String, _ login: String, _ body: String, hoursAgo: Double, verdict: CodeReviewVerdict? = nil) -> CodeReviewComment {
            let isMe = login == me.login
            return CodeReviewComment(id: id, author: isMe ? me.login : person(login), body: body,
                                     createdAt: clock.date(hoursAgo: hoursAgo), verdict: verdict, isViewer: isMe)
        }

        /// A general comment (GitHub: answered with a new comment).
        func general(_ id: String, _ login: String, _ body: String, hoursAgo: Double) -> CodeReviewThread {
            CodeReviewThread(id: id, kind: .general, position: nil, comments: [comment(id, login, body, hoursAgo: hoursAgo)],
                             isResolved: host == .github ? nil : false, canReply: host != .github)
        }

        /// A review's summary with its verdict.
        func review(_ id: String, _ login: String, _ body: String, _ verdict: CodeReviewVerdict, hoursAgo: Double) -> CodeReviewThread {
            CodeReviewThread(id: id, kind: host == .github ? .review : .general, position: nil,
                             comments: [comment(id, login, body, hoursAgo: hoursAgo, verdict: verdict)],
                             isResolved: host == .github ? nil : false, canReply: host != .github)
        }

        /// A line thread on the new side of `path`.
        func lineThread(_ id: String, path: String, line: Int, _ comments: [CodeReviewComment], resolved: Bool = false) -> CodeReviewThread {
            CodeReviewThread(id: id, kind: .line, position: CodeReviewLinePosition(path: path, oldLine: nil, newLine: line, side: .new),
                             comments: comments, isResolved: host == .github ? nil : resolved, canReply: true)
        }

        /// Files with their patch (GitHub, GitLab) or without, their contents
        /// at the base and head (Azure DevOps).
        func files(_ items: [(CodeFileChangeKind, String, String)], head: String) -> ([CodeFileChange], [String: String]) {
            var contents: [String: String] = [:]
            let files = items.enumerated().map { index, item -> CodeFileChange in
                let (kind, path, patch) = item
                let counts = CodeUnifiedDiffParser.lineCounts(patch)
                if host == .azureDevOps {
                    let sides = FakeCodeBrowsingCatalog.sides(of: patch)
                    if kind != .added { contents[FakeCodeBrowsingCatalog.contentKey(sha: head, path: path, side: .old)] = sides.old }
                    if kind != .deleted { contents[FakeCodeBrowsingCatalog.contentKey(sha: head, path: path, side: .new)] = sides.new }
                    var file = CodeFileChange(path: path, kind: kind, additions: nil, deletions: nil, patch: nil)
                    file.changeTrackingId = index + 1
                    return file
                }
                return CodeFileChange(path: path, kind: kind, additions: counts.additions, deletions: counts.deletions, patch: patch)
            }
            return (files, contents)
        }

        // MARK: Pull requests

        /// One pull request of the story, added to the list when new.
        // swiftlint:disable:next function_parameter_count
        mutating func add(_ number: Int, title: String, author: String, hoursAgo: Double, source: String, state: CodePullRequestState = .open,
                          body: String, reviewers: [CodePullRequestReviewer], threads: [CodeReviewThread],
                          files items: [(CodeFileChangeKind, String, String)], head: String? = nil, checks: [String] = [],
                          checkRuns: [Check] = [], mergeability: CodePullRequestMergeability) {
            let head = head ?? headSHA(number)
            let isMine = author == me.login
            let checks = checks + addCheckRuns(checkRuns, head: head, branch: source, title: title,
                                               author: isMine ? me.login : person(author), hoursAgo: max(0.1, hoursAgo - 0.5))
            let (changes, contents) = files(items, head: head)
            let detail = CodePullRequestDetail(
                number: number, title: title, body: body, author: isMine ? me.login : person(author),
                authorDisplayName: nil, state: state, sourceBranch: source, targetBranch: defaultBranch,
                headSHA: head, baseSHA: baseSHA, startSHA: host == .gitlab ? baseSHA : nil,
                latestIterationId: host == .azureDevOps ? 2 : nil,
                createdAt: clock.date(hoursAgo: hoursAgo), webURL: webURL(number),
                isOwnedByTokenUser: isMine, mergeability: mergeability,
                allowedMergeMethods: allowedMethods, defaultMergeMethod: .squash,
                deletesSourceBranchByDefault: host != .azureDevOps,
                changedFilesCount: host == .azureDevOps ? nil : changes.count,
                additions: host == .azureDevOps ? nil : changes.compactMap(\.additions).reduce(0, +),
                deletions: host == .azureDevOps ? nil : changes.compactMap(\.deletions).reduce(0, +)
            )
            let liveChecks = checks.filter { id in entry.browsing.runs.contains { $0.id == id } }
            reviews[number] = PullRequest(detail: detail, reviewers: reviewers, threads: threads.sorted {
                ($0.startedAt ?? .distantPast, $0.id) < ($1.startedAt ?? .distantPast, $1.id)
            }, files: changes, contents: contents, checkRunIds: liveChecks)
            let requested = reviewers.filter { $0.verdict == .pending && !$0.isTeam }.map(\.id)
            if let index = entry.pullRequests.firstIndex(where: { $0.number == number }) {
                entry.pullRequests[index].headSHA = head
                if entry.pullRequests[index].requestedReviewers?.isEmpty ?? true {
                    entry.pullRequests[index].requestedReviewers = requested
                }
            } else {
                entry.pullRequests.append(CodePullRequest(
                    number: number, title: title, author: detail.author, createdAt: detail.createdAt, webURL: detail.webURL,
                    isDraft: state == .draft, sourceBranch: source, targetBranch: defaultBranch,
                    requestedReviewers: requested, headSHA: head
                ))
            }
        }

        mutating func addStory() {
            let tagsThread = lineThread("thread-48-1", path: FakeCodePullRequestCatalog.tagsViewPath, line: FakeCodePullRequestCatalog.tagsThreadLine, [
                comment("48-c2", "marina-k", "This list doesn't page: repositories with 500 tags will freeze.", hoursAgo: 0.67,
                        verdict: .changesRequested),
                comment("48-c3", "ana-lima", "Good catch! I'll use the same nextCursor as the commits.", hoursAgo: 0.2)
            ])
            add(FakeCodePullRequestCatalog.tagsPullRequest, title: FakeCodePullRequestCatalog.tagsPullRequestTitle, author: "ana-lima",
                hoursAgo: 2, source: "feature/tags",
                body: "Lets you pick a tag on the repository screen, as we already do with branches. Commits and runs follow the chosen tag.",
                reviewers: [you(.pending), reviewer("diego-s", .approved), reviewer("marina-k", .changesRequested)],
                threads: [review("review-48-1", "diego-s", "Looks good. Just confirm the tag name in the screen title.", .approved, hoursAgo: 1),
                          tagsThread],
                files: [(.modified, FakeCodePullRequestCatalog.tagsViewPath, Patches.tagsView),
                        (.modified, "StackConnect/Modules/CodeTags/CodeTagsViewModel.swift", Patches.tagsViewModel),
                        (.modified, "StackConnect/Modules/CodeRepositoryHome/CodeRepositoryHomeView.swift", Patches.repositoryHome),
                        (.modified, "StackConnectTests/CodeHosts/CodeTagsViewModelTests.swift", Patches.tagsTests)],
                checkRuns: [Check(number: 481, name: "UI Tests", workflowId: "wf-ui", status: .failed, minutes: 14),
                            Check(number: 482, name: "Lint", workflowId: "wf-lint", status: .succeeded, minutes: 2)],
                mergeability: .blocked([.checksFailing, .changesRequested]))
            if host == .github {
                // You may bypass this branch's rules: the merge sheet offers
                // "merge without waiting for requirements" (Azure DevOps
                // offers it on any policy-blocked pull request).
                reviews[FakeCodePullRequestCatalog.tagsPullRequest]?.detail.bypassesMergeRules = true
            }

            add(FakeCodePullRequestCatalog.ownApprovedPullRequest, title: "fix(today): pull request card opens the detail", author: me.login,
                hoursAgo: 5, source: "fix/today-pr-card",
                body: "Today's pull request card now opens the pull request detail instead of the comments screen.",
                reviewers: [reviewer("diego-s", .approved)],
                threads: [review("review-47-1", "diego-s", "Nice and small.", .approved, hoursAgo: 3)],
                files: [(.modified, "StackConnect/Modules/Today/Components/TodayPullRequestCard.swift", Patches.todayCard)],
                checkRuns: [Check(number: 471, name: "Build & Test", workflowId: "wf-build", status: .succeeded, minutes: 9)],
                mergeability: .mergeable)

            add(FakeCodePullRequestCatalog.changesRequestedPullRequest, title: "refactor(projects): one column on iPhone", author: "diego-s",
                hoursAgo: 26, source: FakeCodeBrowsingCatalog.featureBranch,
                body: "The dashboard used two columns on every width, so compact widgets were cut on iPhone. Regular width keeps two.",
                reviewers: [you(.pending), reviewer("marina-k", .changesRequested), reviewer("lukas-k", .commented)],
                threads: [
                    review("review-46-1", "marina-k", "A couple of things before this goes in.", .changesRequested, hoursAgo: 20),
                    lineThread("thread-46-1", path: "StackConnect/Modules/Projects/ProjectHome/ProjectHomeViewModel.swift", line: 43, [
                        comment("46-c1", "marina-k", "Name it after the size class, not the device: iPads in Split View are compact too.", hoursAgo: 20),
                        comment("46-c2", "diego-s", "Fair, renaming to columns(for:).", hoursAgo: 18)
                    ]),
                    lineThread("thread-46-2", path: "StackConnect/Modules/Projects/ProjectHome/ProjectHomeView.swift", line: 31, [
                        comment("46-c3", "marina-k", "onChange(of:) with one parameter is deprecated on iOS 17; use the two-parameter form.", hoursAgo: 20),
                        comment("46-c4", "diego-s", "Will do.", hoursAgo: 18)
                    ]),
                    general("issue-46-1", "lukas-k", "Tested on an iPhone SE: one column, nothing cut.", hoursAgo: 16)
                ],
                files: [(.modified, "StackConnect/Modules/Projects/ProjectHome/ProjectHomeViewModel.swift", FakeCodeBrowsingCatalog.viewModelPatch),
                        (.modified, "StackConnect/Modules/Projects/ProjectHome/ProjectHomeView.swift", FakeCodeBrowsingCatalog.viewPatch),
                        (.added, "StackConnectTests/Projects/ProjectDashboardLayoutTests.swift", FakeCodeBrowsingCatalog.testsPatch),
                        (.modified, "StackConnect/Resources/Localizable.xcstrings", FakeCodeBrowsingCatalog.stringsPatch)],
                head: entry.browsing.commitsByBranch[FakeCodeBrowsingCatalog.featureBranch]?.first?.sha,
                checks: [runId(812)],
                mergeability: .blocked([.changesRequested]))

            add(FakeCodePullRequestCatalog.conflictsPullRequest, title: "chore: update appstoreconnect-swift-sdk", author: me.login,
                hoursAgo: 28, source: "chore/asc-sdk",
                body: "Moves to the SDK's latest master.",
                reviewers: [reviewer("marina-k", .pending)],
                threads: [],
                files: [(.modified, "StackConnect.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", Patches.packageResolved)],
                mergeability: .blocked([.conflicts]))

            let hasDraft = entry.pullRequests.contains(where: \.isDraft)
            if !hasDraft {
                add(FakeCodePullRequestCatalog.draftPullRequest, title: "feat(ai): assistant draft", author: "ana-lima",
                    hoursAgo: 72, source: "feature/ai-assistant", state: .draft,
                    body: "Work in progress: the chat screen only.",
                    reviewers: [], threads: [],
                    files: [(.added, "StackConnect/Modules/Assistant/AssistantView.swift", Patches.assistantView)],
                    checkRuns: [Check(number: 441, name: "Build & Test", workflowId: "wf-build", status: .succeeded, minutes: 8)],
                    mergeability: .blocked([.draft]))
            }

            // The catalog's own pull requests.
            for pull in entry.pullRequests where reviews[pull.number] == nil {
                let author = pull.author ?? "mateus-r"
                if pull.isDraft {
                    add(pull.number, title: pull.title, author: author, hoursAgo: hoursAgo(of: pull), source: pull.sourceBranch ?? "feature/\(pull.number)",
                        state: .draft, body: "Not ready for review yet.", reviewers: [], threads: [],
                        files: [(.added, "TrailheadWatch/RoutePreviewView.swift", Patches.assistantView)],
                        mergeability: .blocked([.draft]))
                } else if pull.number == FakeCodeHostCatalog.commentedPullRequest && host == .github {
                    addBumpVersion(pull)
                } else {
                    addApproved(pull)
                }
            }
        }

        func hoursAgo(of pull: CodePullRequest) -> Double {
            (pull.createdAt.map { clock.now.timeIntervalSince($0) } ?? 3_600) / 3_600
        }

        /// GitHub #42: waiting for your review, the release run still
        /// running, Today's comments as its conversation.
        mutating func addBumpVersion(_ pull: CodePullRequest) {
            let comments = entry.comments.filter { $0.pullRequestNumber == pull.number }
            let threads = comments.map { item -> CodeReviewThread in
                let body = comment(item.id, item.author ?? "mateus-r", item.body, hoursAgo: clock.now.timeIntervalSince(item.createdAt) / 3_600)
                if let path = item.filePath, let line = item.line {
                    return lineThread(item.id, path: path, line: line, [body])
                }
                return CodeReviewThread(id: item.id, kind: .general, position: nil, comments: [body], isResolved: nil, canReply: false)
            }
            add(pull.number, title: pull.title, author: pull.author ?? "avery-j", hoursAgo: hoursAgo(of: pull),
                source: pull.sourceBranch ?? "release/3.2", body: "Version 3.2.0 (build 4210) for the App Store.",
                reviewers: [you(.pending), reviewer("mateus-r", .commented)],
                threads: threads,
                files: [(.modified, "TrailheadWidget/Info.plist", Patches.widgetPlist),
                        (.modified, "Trailhead/Info.plist", Patches.appPlist)],
                head: entry.browsing.runs.first { $0.id == FakeCodeHostCatalog.runningRunId }?.commitSHA,
                checks: [FakeCodeHostCatalog.runningRunId],
                mergeability: .blocked([.checksPending]))
        }

        /// Approved and green, merge allowed (squash preselected).
        mutating func addApproved(_ pull: CodePullRequest) {
            let author = pull.author ?? ""
            let approvers: [String] = ["avery-j", "lukas-k"].filter { $0 != author }
            var reviewers = approvers.map { reviewer($0, .approved) }
            if pull.requestedReviewers?.isEmpty == false {
                reviewers.insert(you(.pending), at: 0)
            }
            add(pull.number, title: pull.title, author: pull.author ?? "mateus-r", hoursAgo: hoursAgo(of: pull),
                source: pull.sourceBranch ?? "feature/\(pull.number)", body: "\(pull.title).",
                reviewers: reviewers,
                threads: [review("review-\(pull.number)-1", approvers.first ?? "avery-j", "Looks good to me.", .approved, hoursAgo: 0.5)],
                files: [(.modified, "Trailhead/Maps/TileCache.swift", Patches.tileCache)],
                checkRuns: [Check(number: pull.number * 10 + 1, name: "Build & Test", workflowId: "wf-build", status: .succeeded, minutes: 9)],
                mergeability: .mergeable)
        }

        /// A pull request outside the story: no reviewers yet, one file,
        /// Today's comments as its conversation, the host decides the merge.
        func plainPullRequest(_ pull: CodePullRequest) -> PullRequest {
            let head = headSHA(pull.number)
            let (changes, contents) = files([(.modified, "Sources/App/Change.swift", Patches.plain)], head: head)
            let threads = entry.comments.filter { $0.pullRequestNumber == pull.number }.map { item in
                general(item.id, item.author ?? "lukas-k", item.body, hoursAgo: clock.now.timeIntervalSince(item.createdAt) / 3_600)
            }
            let detail = CodePullRequestDetail(
                number: pull.number, title: pull.title, body: "", author: pull.author, authorDisplayName: nil,
                state: pull.isDraft ? .draft : .open, sourceBranch: pull.sourceBranch ?? "feature/\(pull.number)",
                targetBranch: pull.targetBranch ?? defaultBranch, headSHA: head, baseSHA: baseSHA,
                startSHA: host == .gitlab ? baseSHA : nil, latestIterationId: host == .azureDevOps ? 1 : nil,
                createdAt: pull.createdAt, webURL: pull.webURL, isOwnedByTokenUser: pull.author == me.login,
                mergeability: pull.isDraft ? .blocked([.draft]) : .unknown, allowedMergeMethods: allowedMethods,
                defaultMergeMethod: allowedMethods.first, deletesSourceBranchByDefault: false,
                changedFilesCount: host == .azureDevOps ? nil : 1,
                additions: changes.first?.additions, deletions: changes.first?.deletions
            )
            let requested = (pull.requestedReviewers ?? []).map { id in
                id.lowercased() == me.login.lowercased() ? you(.pending) : reviewer(id, .pending)
            }
            return PullRequest(detail: detail, reviewers: requested, threads: threads, files: changes, contents: contents)
        }
    }

    // MARK: - Patches (after the prototype's Files board)

    enum Patches {
        static let tagsView = """
        @@ -36,9 +36,28 @@ struct CodeTagsView
         struct CodeTagsView<ViewModel: CodeTagsViewModelProtocol>: View {
             @ObservedObject var viewModel: ViewModel
        +    let selection: CodeRefSelection

             var body: some View {
        -        List(viewModel.tags, id: \\.name) { Text($0.name) }
        +        List(viewModel.uiState.tags) { tag in
        +            CodeTagRow(tag: tag)
        +                .contentShape(Rectangle())
        +                .accessibilityIdentifier("codeTag.row")
        +                .onTapGesture { selection.pick(tag) }
        +                .swipeActions { buildSwipeActions(for: tag) }
        +        }
        +        .searchable(text: $viewModel.query)
        +        .overlay { buildEmptyState() }
        +        .refreshable { await viewModel.refresh() }
        +        .navigationTitle(viewModel.uiState.title)
             }
        +
        +    @ViewBuilder
        +    private func buildEmptyState() -> some View {
        +        if viewModel.uiState.tags.isEmpty {
        +            ContentUnavailableView(viewModel.uiState.emptyTitle, systemImage: "tag")
        +                .accessibilityIdentifier("codeTags.empty")
        +        }
        +    }

             private func buildSwipeActions(for tag: CodeTag) -> some View {
                 Button("View Commits") { viewModel.openCommits(of: tag) }
        """

        static let tagsViewModel = """
        @@ -18,8 +18,15 @@ final class CodeTagsViewModel
             @Published var uiState = CodeTagsUiState()
             private let browser: any CodeHostBrowsing
             private let repository: CodeRepository

             func load() async {
        -        uiState.tags = (try? await browser.tagList(in: repository)) ?? []
        +        uiState.isLoading = true
        +        defer { uiState.isLoading = false }
        +        do {
        +            uiState.tags = CodeTag.sorted(try await browser.tagList(in: repository))
        +        } catch {
        +            uiState.error = CodeHostError.from(error)
        +            Log.print.error("[CodeTags] Load failed: \\(CodeHostError.from(error).category, privacy: .public)")
        +        }
             }
         }
        """

        static let repositoryHome = """
        @@ -88,6 +88,9 @@ struct CodeRepositoryHomeView
                 Section {
                     buildRefRow()
        -            CodeRepositoryMenuRow(item: .tags, value: nil)
        +            CodeRepositoryMenuRow(item: .tags, value: viewModel.uiState.tagCount.map(String.init))
        +                .onTapGesture {
        +                    coordinator.navigateToCodeTags(repository: repository, account: account, selection: selection)
        +                }
                     CodeRepositoryMenuRow(item: .commits, value: nil)
                 }

        """

        static let tagsTests = """
        @@ -40,3 +40,6 @@ final class CodeTagsViewModelTests
                 XCTAssertEqual(sut.uiState.tags.map(\\.name), ["v2.6.0", "v2.5.1"])
             }
        +
        +    func testATagIsPickedLikeABranch() async { await assertPicks(.tag("v2.6.0")) }
        +    // Selection goes through CodeRefSelection, like branches.
         }
        """

        static let todayCard = """
        @@ -12,7 +12,11 @@ struct TodayPullRequestCard: View {
             let target: TodayPullRequestTarget

             var body: some View {
        -        Button { openComments(target) } label: { buildLabel() }
        +        Button {
        +            CodePullRequestTapAction(target: target).perform()
        +        } label: {
        +            buildLabel()
        +        }
                 .buttonStyle(.plain)
             }
         }
        """

        static let packageResolved = """
        @@ -5,8 +5,8 @@
               "kind" : "remoteSourceControl",
               "location" : "https://github.com/AvdLee/appstoreconnect-swift-sdk",
               "state" : {
                 "branch" : "master",
        -        "revision" : "4f1c2a9e0b7d3e5a6c8f9b1d2e3f4a5b6c7d8e9f"
        +        "revision" : "9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a0b"
               }
             },
             {
        """

        static let assistantView = """
        @@ -0,0 +1,8 @@
        +import SwiftUI
        +
        +struct AssistantView: View {
        +    var body: some View {
        +        Text("Assistant")
        +            .navigationTitle("Assistant")
        +    }
        +}
        """

        static let widgetPlist = """
        @@ -19,7 +19,7 @@
         	<key>CFBundlePackageType</key>
         	<string>$(PRODUCT_BUNDLE_PACKAGE_TYPE)</string>
         	<key>CFBundleShortVersionString</key>
        -	<string>3.1.1</string>
        +	<string>3.2.0</string>
         	<key>CFBundleVersion</key>
         	<string>4210</string>
         	<key>NSExtension</key>
        """

        static let appPlist = """
        @@ -19,7 +19,7 @@
         	<key>CFBundlePackageType</key>
         	<string>$(PRODUCT_BUNDLE_PACKAGE_TYPE)</string>
         	<key>CFBundleShortVersionString</key>
        -	<string>3.1.1</string>
        +	<string>3.2.0</string>
         	<key>CFBundleVersion</key>
         	<string>4210</string>
         	<key>LSRequiresIPhoneOS</key>
        """

        static let tileCache = """
        @@ -30,6 +30,11 @@ final class TileCache {
             private var entries: [TileKey: Entry] = [:]

        -    func evict() { entries.removeAll() }
        +    /// Drops the tiles of `region` only, oldest first, until the cache
        +    /// fits its budget again.
        +    func evict(region: Region) {
        +        let keys = entries.keys.filter { region.contains($0) }.sorted { entries[$0]!.lastUse < entries[$1]!.lastUse }
        +        for key in keys where size > budget { remove(key) }
        +    }

             func insert(_ tile: Tile, for key: TileKey) {
                 entries[key] = Entry(tile: tile, lastUse: Date())
        """

        static let plain = """
        @@ -10,5 +10,6 @@ import Foundation

         struct Change {
        -    var enabled = false
        +    var enabled = true
        +    var reason = "See the pull request"
         }

        """
    }
}
#endif
