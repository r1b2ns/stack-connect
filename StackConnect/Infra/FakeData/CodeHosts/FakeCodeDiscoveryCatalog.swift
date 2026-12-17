#if DEBUG
import Foundation

/// The fake data mode's discovery, issues and feed (plan
/// `code-repositories-and-feed.md`), per host, rich enough for every board
/// of the prototype: repository extras and READMEs, watched / starred
/// repositories, a public catalog to search, releases with assets (the
/// browsing tags that have a release), contributors, issues / work items
/// with labels, task lists, sub-issues and comments, Activity events of
/// every kind and inbox items of every reason. Azure DevOps has only what
/// it supports (`CodeHostKind.discoveryCapabilities`): README, work items,
/// Pending and pushes.
enum FakeCodeDiscoveryCatalog {

    /// The token user as the issue filters see it (assigned to me, mine).
    /// Azure DevOps names people by display name.
    static func viewer(for host: CodeHostKind) -> CodeHostUser {
        switch host {
        case .github, .gitlab: return FakeCodeHostProvider.user(for: host)
        case .azureDevOps:     return CodeHostUser(login: FakeCodeHostCatalog.azureOrganization, displayName: azureViewerName)
        }
    }

    static let azureViewerName = "Jordan Avery"

    /// The issue with the task list the issue detail board opens.
    static let taskIssueNumber = 117
    /// The pull request a "review requested" notification opens: Trailhead
    /// for iPhone's "Bump version to 3.2.0" (`FakeCodeHostCatalog`).
    static let reviewRequestedPullRequest = FakeCodeHostCatalog.commentedPullRequest

    // MARK: - Repository extras

    static func extras(for repository: CodeRepository) -> CodeRepositoryExtras {
        switch repository.host {
        case .github:
            let index = repository.fullPath.utf8.reduce(0) { ($0 &* 31 &+ Int($1)) & 0xFFFF } % 50
            let isTrailhead = repository.fullPath.hasSuffix("trailhead-ios")
            return CodeRepositoryExtras(
                stars: isTrailhead ? 128 : 12 + index,
                forks: isTrailhead ? 14 : index / 5,
                watchers: isTrailhead ? 9 : 3,
                license: repository.visibility == .public || isTrailhead ? "MIT" : nil,
                website: isTrailhead ? URL(string: "https://trailhead.fakedata.example") : nil,
                language: "Swift",
                openIssues: isTrailhead ? 4 : 1,
                isStarred: isTrailhead || repository.fullPath.hasSuffix("design-tokens"),
                isWatching: !repository.fullPath.hasSuffix("design-tokens")
            )
        case .gitlab:
            let isTrailhead = repository.fullPath.hasSuffix("trailhead-android")
            return CodeRepositoryExtras(
                stars: isTrailhead ? 42 : 7,
                forks: isTrailhead ? 5 : 1,
                license: isTrailhead ? "Apache License 2.0" : nil,
                openIssues: isTrailhead ? 4 : 0,
                isWatching: isTrailhead
            )
        case .azureDevOps:
            return .empty
        }
    }

    static func readme(for repository: CodeRepository) -> CodeReadme {
        let path = "README.md"
        let license = FakeMedia.badgeURL(label: "license", value: "MIT", color: "007EC6")
        let build = FakeMedia.badgeURL(label: "build", value: "passing", color: "44CC11")
        let swift = FakeMedia.badgeURL(label: "swift", value: "5.10", color: "F05138")
        let text = """
        # \(repository.name)

        [![license](\(license))](https://opensource.org/licenses/MIT) [![build](\(build))](\(repository.webURL?.absoluteString ?? "https://example.com")) ![swift](\(swift)) ![coverage](https://img.shields.io/badge/coverage-92%25-brightgreen.svg)

        \(repository.summary ?? "A Northwind Labs project.") See the [changelog](CHANGELOG.md) and the ~~old~~ new **offline maps**.

        <p align="center">
          <img src="docs/screenshot.png" width="220" alt="\(repository.name) on iPhone">
        </p>

        ## Getting started

        1. Clone the repository.
        2. Open the project and run the `\(repository.defaultBranch ?? "main")` scheme.
        3. Run the tests before opening a pull request.

        ## Contributing

        - [x] Read the code of conduct
        - [ ] Open an issue before a large change

        ```swift
        let app = Trailhead()
        app.start()
        ```

        ## Requirements

        | Platform | Minimum | Notes |
        |:---------|:-------:|------:|
        | iOS | 17.0 | iPhone and iPad |
        | macOS | 14.0 | Apple silicon |

        > Maps are cached on device: <b>no account</b> needed.<br>Works offline.

        <details>
        <summary>Troubleshooting</summary>

        Delete the app's cache in Settings.

        </details>
        """
        let web = CodeHostWebURL.sanitized(repository.webURL)
        let page: URL?
        switch repository.host {
        case .github:      page = web?.appendingPathComponent("blob/\(repository.defaultBranch ?? "main")/\(path)")
        case .gitlab:      page = web?.appendingPathComponent("-/blob/\(repository.defaultBranch ?? "main")/\(path)")
        case .azureDevOps: page = web.flatMap { URL(string: "\($0.absoluteString)?path=/\(path)") }
        }
        return CodeReadme(path: path, text: text, webURL: page)
    }

    // MARK: - Public repositories (search, starred, watched)

    private struct PublicRepository {
        let id: String
        let path: String
        let summary: String
        let stars: Int
        let forks: Int
        let language: String?
        let license: String?
        let updatedDaysAgo: Double
    }

    private static func publicRepositories(for host: CodeHostKind) -> [PublicRepository] {
        switch host {
        case .github:
            return [
                PublicRepository(id: "910001", path: "orbitkit/orbit-swift", summary: "Swift bindings for the Orbit wallet toolkit.",
                                 stars: 1_240, forks: 96, language: "Swift", license: "Apache-2.0", updatedDaysAgo: 0.1),
                PublicRepository(id: "910002", path: "orbitkit/orbit-ffi", summary: "Orbit's Rust core exposed over UniFFI.",
                                 stars: 3_870, forks: 210, language: "Rust", license: "MIT", updatedDaysAgo: 0.5),
                PublicRepository(id: "910003", path: "fjord-labs/tidewater", summary: "Tide tables and offline charts for Swift.",
                                 stars: 512, forks: 31, language: "Swift", license: "MIT", updatedDaysAgo: 3),
                PublicRepository(id: "910004", path: "swift-trails/trail-kit", summary: "GPX parsing and trail maps in SwiftUI.",
                                 stars: 2_150, forks: 140, language: "Swift", license: "MIT", updatedDaysAgo: 12),
                PublicRepository(id: "910005", path: "maplab/vector-tiles", summary: "Fast vector tile decoding.",
                                 stars: 8_900, forks: 640, language: "C++", license: "BSD-3-Clause", updatedDaysAgo: 1),
                PublicRepository(id: "910006", path: "northwind-labs/trail-assets", summary: "Icons and map styles for Trailhead.",
                                 stars: 18, forks: 2, language: nil, license: "CC-BY-4.0", updatedDaysAgo: 40),
                PublicRepository(id: "910007", path: "budgetly/ledger-core", summary: "Double entry ledger in Swift.",
                                 stars: 730, forks: 44, language: "Swift", license: "MIT", updatedDaysAgo: 6)
            ]
        case .gitlab:
            return [
                PublicRepository(id: "52001", path: "open-maps/tile-server", summary: "Self-hosted tile server.",
                                 stars: 640, forks: 88, language: "Go", license: "MIT", updatedDaysAgo: 2),
                PublicRepository(id: "52002", path: "open-maps/android-trails", summary: "Trail maps for Android in Compose.",
                                 stars: 215, forks: 19, language: "Kotlin", license: "Apache License 2.0", updatedDaysAgo: 9),
                PublicRepository(id: "52003", path: "fdroid/trail-companion", summary: "A trail companion app on F-Droid.",
                                 stars: 98, forks: 12, language: "Kotlin", license: "GNU GPLv3", updatedDaysAgo: 30)
            ]
        case .azureDevOps:
            return []
        }
    }

    private static func discovered(_ entry: PublicRepository, host: CodeHostKind, clock: FakeClock) -> CodeDiscoveredRepository {
        let web: URL?
        switch host {
        case .github:      web = URL(string: "https://github.com/\(entry.path)")
        case .gitlab:      web = FakeCodeHostCatalog.gitLabInstance.appendingPathComponent(entry.path)
        case .azureDevOps: web = nil
        }
        let repository = CodeRepository(host: host, externalId: entry.id, fullPath: entry.path,
                                        name: String(entry.path.split(separator: "/").last ?? ""), defaultBranch: "main", webURL: web,
                                        visibility: .public, lastActivityAt: clock.date(daysAgo: entry.updatedDaysAgo), summary: entry.summary)
        return CodeDiscoveredRepository(repository: repository, extras: CodeRepositoryExtras(
            stars: entry.stars, forks: entry.forks, license: entry.license, language: entry.language
        ))
    }

    private static func own(_ host: CodeHostKind, clock: FakeClock) -> [CodeDiscoveredRepository] {
        FakeCodeHostCatalog.repositories(for: host, clock: clock).map {
            CodeDiscoveredRepository(repository: $0.repository, extras: extras(for: $0.repository))
        }
    }

    static func starred(for host: CodeHostKind, clock: FakeClock) -> [CodeDiscoveredRepository] {
        let others = publicRepositories(for: host).map { discovered($0, host: host, clock: clock) }
        let wanted: Set<String>
        switch host {
        case .github:      wanted = ["orbitkit/orbit-swift", "fjord-labs/tidewater", "swift-trails/trail-kit", "northwind-labs/trailhead-ios", "northwind-labs/design-tokens"]
        case .gitlab:      wanted = ["open-maps/tile-server", "northwind/platform/api-gateway"]
        case .azureDevOps: return []
        }
        return (own(host, clock: clock) + others).filter { wanted.contains($0.repository.fullPath) }.map { item in
            var item = item
            item.extras.isStarred = true
            return item
        }
    }

    /// GitHub lists them; GitLab keeps only those of `known` (no list
    /// endpoint, like the real adapter).
    static func watched(for host: CodeHostKind, among known: [CodeRepository], clock: FakeClock) -> [CodeDiscoveredRepository] {
        switch host {
        case .github:
            let wanted: Set<String> = ["northwind-labs/trailhead-ios", "northwind-labs/ledger-pocket", "orbitkit/orbit-ffi"]
            let all = own(host, clock: clock) + publicRepositories(for: host).map { discovered($0, host: host, clock: clock) }
            return all.filter { wanted.contains($0.repository.fullPath) }.map { item in
                var item = item
                item.extras.isWatching = true
                return item
            }
        case .gitlab:
            return known.filter { $0.host == .gitlab && extras(for: $0).isWatching == true }.map {
                CodeDiscoveredRepository(repository: $0, extras: CodeRepositoryExtras(isWatching: true))
            }
        case .azureDevOps:
            return []
        }
    }

    /// Matches the path or the description, then sorts like the host.
    static func search(_ query: String, sort: CodeRepositorySearchSort, host: CodeHostKind, clock: FakeClock) -> [CodeDiscoveredRepository] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty, host != .azureDevOps else { return [] }
        let words = needle.split(separator: " ").map(String.init)
        let all = own(host, clock: clock).filter { $0.repository.visibility == .public }
            + publicRepositories(for: host).map { discovered($0, host: host, clock: clock) }
        let matches = all.filter { item in
            let text = "\(item.repository.fullPath) \(item.repository.summary ?? "")".lowercased()
            return words.contains { text.contains($0) }
        }
        switch sort {
        case .bestMatch:
            return matches.sorted { lhs, rhs in
                let left = lhs.repository.name.lowercased().contains(needle), right = rhs.repository.name.lowercased().contains(needle)
                if left != right { return left }
                return (lhs.extras.stars ?? 0) > (rhs.extras.stars ?? 0)
            }
        case .mostStars:
            return matches.sorted { ($0.extras.stars ?? 0) > ($1.extras.stars ?? 0) }
        case .recentlyUpdated:
            return matches.sorted { ($0.repository.lastActivityAt ?? .distantPast) > ($1.repository.lastActivityAt ?? .distantPast) }
        }
    }

    // MARK: - Releases and contributors

    /// The browsing tags that have a release, newest first, plus a
    /// prerelease on top; the first non prerelease is the latest.
    static func releases(for entry: FakeCodeHostCatalog.Repository, clock: FakeClock) -> [CodeRelease] {
        let repository = entry.repository
        guard repository.host != .azureDevOps else { return [] }
        let web = CodeHostWebURL.sanitized(repository.webURL)
        let isGitLab = repository.host == .gitlab
        func page(_ tag: String) -> URL? {
            web?.appendingPathComponent(isGitLab ? "-/releases/\(tag)" : "releases/tag/\(tag)")
        }
        func assets(_ tag: String, binary: Bool) -> [CodeReleaseAsset] {
            var assets: [CodeReleaseAsset] = []
            if binary {
                let name = isGitLab ? "\(repository.name)-\(tag).apk" : "\(repository.name)-\(tag).xcframework.zip"
                assets.append(CodeReleaseAsset(id: "\(tag).binary", name: name, size: isGitLab ? 31_457_280 : 50_331_648,
                                               downloadCount: 1_204, downloadURL: page(tag)?.appendingPathComponent(name)))
                assets.append(CodeReleaseAsset(id: "\(tag).dsym", name: "\(repository.name)-\(tag).dSYM.zip", size: 8_388_608,
                                               downloadCount: 37, downloadURL: page(tag)?.appendingPathComponent("dsym.zip")))
            }
            assets.append(CodeReleaseAsset(id: "\(tag).zip", name: "zip", downloadURL: web?.appendingPathComponent("archive/\(tag).zip"),
                                           isSourceArchive: true))
            assets.append(CodeReleaseAsset(id: "\(tag).tar.gz", name: "tar.gz", downloadURL: web?.appendingPathComponent("archive/\(tag).tar.gz"),
                                           isSourceArchive: true))
            return assets
        }
        let tagged = entry.browsing.tags.filter { $0.hasRelease == true }
        var releases = tagged.enumerated().map { index, tag in
            CodeRelease(
                id: "\(repository.externalId).release.\(tag.name)",
                tagName: tag.name,
                name: index == 0 ? "Trails, offline" : nil,
                body: """
                ## What's changed

                - Fix a crash when no network is reachable (#953)
                - Bump the map engine to 4.2
                - Update the framework checksum

                **Full changelog**: \(tagged.indices.contains(index + 1) ? tagged[index + 1].name : "v2.4.0")...\(tag.name)
                """,
                author: index == 0 ? "mateus-r" : FakeCodeHostProvider.user(for: repository.host).login,
                publishedAt: tag.date ?? clock.date(daysAgo: Double(index) * 20 + 1),
                commitSHA: tag.commitSHA,
                assets: assets(tag.name, binary: index == 0),
                webURL: page(tag.name)
            )
        }
        let beta = "v2.7.0-beta.1"
        releases.insert(CodeRelease(id: "\(repository.externalId).release.\(beta)", tagName: beta, name: "2.7 beta",
                                    body: "Try the new trail recorder before it ships.\n\n- [ ] Known issue: widgets may lag",
                                    author: "lukas-k", publishedAt: clock.date(hoursAgo: 2), isPrerelease: true,
                                    commitSHA: entry.browsing.commitsByBranch[repository.defaultBranch ?? "main"]?.first?.sha,
                                    assets: assets(beta, binary: false), webURL: page(beta)), at: 0)
        return CodeRelease.markingLatest(releases)
    }

    static func contributors(for repository: CodeRepository) -> [CodeContributor] {
        guard repository.host != .azureDevOps else { return [] }
        let me = FakeCodeHostProvider.user(for: repository.host).login
        let web = repository.host == .github ? URL(string: "https://github.com") : FakeCodeHostCatalog.gitLabInstance
        return [(me, 412), ("mateus-r", 238), ("lukas-k", 97), ("avery-j", 61), ("dev-ana", 12)].map { login, count in
            CodeContributor(login: login, displayName: nil, contributions: count, avatarURL: nil,
                            webURL: web?.appendingPathComponent(login))
        }
    }

    // MARK: - Issues

    private struct IssueSeed {
        let number: Int
        let title: String
        let open: Bool
        let author: String
        var labels: [CodeLabel] = []
        var assignees: [String] = []
        let daysAgo: Double
        var comments: Int = 0
        var body: String = ""
        var subIssues: [CodeIssueReference] = []
        var workItem: CodeWorkItemFields?
        var closeReason: CodeIssueCloseReason?
    }

    static let taskListBody = """
    ## Summary

    Investigate whether Trailhead can show the trail closure notices the park service publishes, like the winter closures due Jan 31.

    ## Proposed scope

    - [ ] Check whether the public API exposes these notices.
    - [ ] If not, capture the web app requests and test the session.
    - [ ] Record what each notice carries: title, message, deadline, scope, link.
    - [ ] Write the findings and a go / no-go in docs/plans/.
    - [ ] If go: propose the UI (map banner, Today card, local notification).

    ## Open questions

    - Are these notices per park, per trail, or both?
    - Is the closure status readable, or only the banner text?
    """

    static func issues(for repository: CodeRepository, clock: FakeClock) -> [CodeIssue] {
        let host = repository.host
        let me = viewer(for: host)
        let meName = host == .azureDevOps ? azureViewerName : me.login
        let isPrimary = repository.fullPath.hasSuffix("trailhead-ios") || repository.fullPath.hasSuffix("trailhead-android")
            || repository.fullPath.hasSuffix("/Trailhead")
        let enhancement = CodeLabel(name: "enhancement", colorHex: "30b0c7")
        let helpWanted = CodeLabel(name: "help wanted", colorHex: "34c759")
        let goodFirst = CodeLabel(name: "good first issue", colorHex: "5856d6")
        let translation = CodeLabel(name: "translation", colorHex: "007aff")
        let bug = CodeLabel(name: "bug", colorHex: "ff3b30")

        var seeds: [IssueSeed]
        if host == .azureDevOps {
            func fields(_ type: String, _ state: String) -> CodeWorkItemFields {
                CodeWorkItemFields(type: type, processState: state, areaPath: "Mobile\\Trailhead", iterationPath: "Mobile\\Sprint 24")
            }
            func tag(_ name: String) -> CodeLabel { CodeLabel(name: name, colorHex: nil) }
            seeds = [
                IssueSeed(number: 4821, title: "Crash when opening an archived repository", open: true, author: meName,
                          labels: [tag("ios"), tag("crash")], assignees: [meName], daysAgo: 1, comments: 2,
                          body: "Steps:\n1. Archive a repository\n2. Open it from Favorites\n\nThe app closes.",
                          workItem: fields("Bug", "Active")),
                IssueSeed(number: 4790, title: "Show trail closures on the map", open: true, author: "Mateus Rocha",
                          labels: [tag("map")], assignees: [meName], daysAgo: 3, comments: 1, body: taskListBody,
                          subIssues: [CodeIssueReference(number: 4791, title: "Read closures from the park API", state: .closed),
                                      CodeIssueReference(number: 4792, title: "Closure banner on the map", state: .open)],
                          workItem: fields("User Story", "Active")),
                IssueSeed(number: 4791, title: "Read closures from the park API", open: false, author: meName,
                          assignees: [meName], daysAgo: 6, workItem: fields("Task", "Closed")),
                IssueSeed(number: 4792, title: "Closure banner on the map", open: true, author: meName,
                          assignees: ["Lukas Klein"], daysAgo: 2, workItem: fields("Task", "New")),
                IssueSeed(number: 4700, title: "Offline maps for every region", open: true, author: "Avery Johnson",
                          labels: [tag("roadmap")], daysAgo: 40, workItem: fields("Feature", "New")),
                // Resolved: still open on Azure DevOps (waits for someone to
                // close it), under the Resolved chip, not Assigned to Me.
                IssueSeed(number: 4655, title: "Sync toast stays on screen", open: true, author: meName,
                          assignees: [meName], daysAgo: 8, workItem: fields("Bug", "Resolved")),
                IssueSeed(number: 4650, title: "Sign in with passkeys", open: false, author: "Avery Johnson",
                          daysAgo: 60, workItem: fields("User Story", "Closed"))
            ]
        } else {
            seeds = [
                IssueSeed(number: taskIssueNumber, title: "Investigate showing trail closure notices in the app", open: true, author: me.login,
                          labels: [], assignees: [me.login], daysAgo: 3, comments: 1, body: taskListBody,
                          subIssues: [CodeIssueReference(number: 118, title: "Spike: park service API", state: .closed),
                                      CodeIssueReference(number: 119, title: "Closure banner design", state: .open)]),
                IssueSeed(number: 112, title: "Help complete the translations", open: true, author: me.login,
                          labels: [helpWanted, goodFirst, translation], daysAgo: 17,
                          body: "Missing strings in de, fr and ja. See `Localizable.xcstrings`."),
                IssueSeed(number: 101, title: "Group sent invitations at the top of Users", open: true, author: "dev-ana",
                          daysAgo: 150, comments: 2, body: "Sent invitations are mixed with members."),
                IssueSeed(number: 97, title: "Add photo upload and reordering on trail notes", open: true, author: "dev-ana",
                          labels: [enhancement, helpWanted], assignees: ["lukas-k"], daysAgo: 155),
                IssueSeed(number: 90, title: "Crash when opening an archived repository", open: false, author: me.login,
                          labels: [bug], daysAgo: 180, comments: 3, body: "Closed by #91.", closeReason: .completed),
                IssueSeed(number: 85, title: "Dark mode map style", open: false, author: "avery-j",
                          labels: [enhancement], daysAgo: 200, closeReason: .notPlanned)
            ]
            if !isPrimary {
                seeds = Array(seeds.suffix(3))
            }
        }
        return seeds.map { seed in
            let page = issueWebURL(seed.number, repository: repository)
            return CodeIssue(number: seed.number, title: seed.title, state: seed.open ? .open : .closed, closeReason: seed.closeReason,
                             author: seed.author, labels: seed.labels, assignees: seed.assignees,
                             createdAt: clock.date(daysAgo: seed.daysAgo), updatedAt: clock.date(daysAgo: seed.daysAgo / 2),
                             closedAt: seed.open ? nil : clock.date(daysAgo: seed.daysAgo / 2), commentCount: seed.comments,
                             body: seed.body.isEmpty ? nil : seed.body, subIssues: seed.subIssues,
                             subIssueProgress: seed.subIssues.isEmpty ? nil
                                : CodeTaskProgress(completed: seed.subIssues.filter { $0.state == .closed }.count, total: seed.subIssues.count),
                             webURL: page, workItem: seed.workItem)
        }
    }

    /// The labels a new issue can take (`CodeIssueWriting.issueLabels`):
    /// none on Azure DevOps (free-text tags).
    static func labelOptions(for host: CodeHostKind) -> [CodeLabel] {
        guard host != .azureDevOps else { return [] }
        return [CodeLabel(name: "bug", colorHex: "ff3b30"), CodeLabel(name: "enhancement", colorHex: "30b0c7"),
                CodeLabel(name: "good first issue", colorHex: "5856d6"), CodeLabel(name: "help wanted", colorHex: "34c759"),
                CodeLabel(name: "translation", colorHex: "007aff")]
    }

    /// The host's page of issue `number`.
    static func issueWebURL(_ number: Int, repository: CodeRepository) -> URL? {
        let web = CodeHostWebURL.sanitized(repository.webURL)
        switch repository.host {
        case .github:      return web?.appendingPathComponent("issues/\(number)")
        case .gitlab:      return web?.appendingPathComponent("-/issues/\(number)")
        case .azureDevOps: return AzureDevOpsCodeHostProvider.workItemWebURL(number, repository: repository)
        }
    }

    /// The body of a sub-issue the catalog only names.
    static func subIssueBody(parent: CodeIssue) -> String {
        "Part of #\(parent.number).\n\n- [ ] Investigate\n- [ ] Write it down"
    }

    static func comments(on issue: CodeIssue, host: CodeHostKind, clock: FakeClock) -> [CodeIssueComment] {
        let count = issue.commentCount ?? 0
        let people = host == .azureDevOps ? ["Mateus Rocha", azureViewerName, "Lukas Klein"] : ["mateus-r", viewer(for: host).login, "lukas-k"]
        let bodies = [
            "I can take the first two items this week.",
            "Sounds good. Let's keep the banner behind a flag until we test it on device.",
            "Added a screenshot of the closure page to the design doc."
        ]
        return (0..<count).map { index in
            CodeIssueComment(id: "\(issue.number).comment.\(index)", author: people[index % people.count],
                             body: bodies[index % bodies.count], createdAt: clock.date(hoursAgo: Double(count - index) * 5),
                             webURL: issue.webURL)
        }
    }

    // MARK: - Activity

    static func activity(for host: CodeHostKind, clock: FakeClock) -> [CodeFeedEvent] {
        guard host != .azureDevOps else { return [] }
        let repositories = FakeCodeHostCatalog.repositories(for: host, clock: clock)
        guard let primary = repositories.first else { return [] }
        let primaryPath = primary.repository.fullPath
        let secondaryPath = repositories.dropFirst().first?.repository.fullPath ?? primaryPath
        let pull = host == .github ? "#" : "!"
        let me = FakeCodeHostProvider.user(for: host).login
        let branch = primary.repository.defaultBranch ?? "main"
        let headCommits = primary.browsing.commitsByBranch[branch] ?? []
        let push = CodePushReference(branch: branch, beforeSHA: headCommits.dropFirst(3).first?.sha, headSHA: headCommits.first?.sha,
                                     actor: "mateus-r", date: clock.date(hoursAgo: 4), commitCount: 3)
        let releaseTag = primary.browsing.tags.first { $0.hasRelease == true }?.name ?? FakeCodeBrowsingCatalog.releaseTag
        func event(_ id: String, _ kind: CodeFeedEventKind, actor: String, repository: String = primaryPath, subject: String?,
                   excerpt: String?, hoursAgo: Double, target: CodeFeedTarget) -> CodeFeedEvent {
            CodeFeedEvent(id: "\(host.rawValue).feed.\(id)", kind: kind, actor: actor, repositoryPath: repository, subject: subject,
                          excerpt: excerpt, date: clock.date(hoursAgo: hoursAgo), target: target,
                          webURL: primary.repository.webURL)
        }
        var events = [
            event("merged", .pullRequestMerged, actor: "lukas-k", subject: "\(pull)40", excerpt: "Map style picker",
                  hoursAgo: 0.4, target: .pullRequest(number: 40)),
            event("opened", .pullRequestOpened, actor: "avery-j", subject: "\(pull)\(reviewRequestedPullRequest)",
                  excerpt: "Bump version to 3.2.0", hoursAgo: 1, target: .pullRequest(number: reviewRequestedPullRequest)),
            event("comment", .pullRequestComment, actor: "mateus-r", subject: "\(pull)\(reviewRequestedPullRequest)",
                  excerpt: "Can we bump the build number in the widget target too?", hoursAgo: 1.5,
                  target: .pullRequest(number: reviewRequestedPullRequest, commentId: "issue.9002")),
            event("release", .releasePublished, actor: me, subject: releaseTag, excerpt: "Trails, offline", hoursAgo: 2,
                  target: .release(tag: releaseTag)),
            event("push", .push, actor: "mateus-r", subject: branch, excerpt: headCommits.first?.title, hoursAgo: 4, target: .push(push)),
            event("issue", .issueOpened, actor: "dev-ana", subject: "#\(taskIssueNumber)",
                  excerpt: "Investigate showing trail closure notices in the app", hoursAgo: 26, target: .issue(number: taskIssueNumber)),
            event("issue-comment", .issueComment, actor: "lukas-k", subject: "#\(taskIssueNumber)",
                  excerpt: "I can take the first two items this week.", hoursAgo: 27,
                  target: .issue(number: taskIssueNumber, commentId: "\(taskIssueNumber).comment.0")),
            event("review", .pullRequestReview, actor: "lukas-k", repository: secondaryPath, subject: "\(pull)41",
                  excerpt: "Fix currency rounding on export", hoursAgo: 29, target: .pullRequest(number: 41)),
            event("closed", .pullRequestClosed, actor: "avery-j", repository: secondaryPath, subject: "\(pull)38",
                  excerpt: "Experiment: Metal map renderer", hoursAgo: 30, target: .pullRequest(number: 38)),
            event("issue-closed", .issueClosed, actor: me, subject: "#90", excerpt: "Crash when opening an archived repository",
                  hoursAgo: 50, target: .issue(number: 90)),
            event("branch", .branchCreated, actor: "lukas-k", subject: "feature/trail-recorder", excerpt: nil, hoursAgo: 52,
                  target: .repository(path: primaryPath)),
            event("tag", .tagCreated, actor: me, subject: FakeCodeHostCatalog.newTag, excerpt: nil, hoursAgo: 54,
                  target: .release(tag: FakeCodeHostCatalog.newTag))
        ]
        if host == .github {
            events += [
                event("star", .star, actor: "octo-hiker", subject: nil, excerpt: nil, hoursAgo: 3, target: .repository(path: primaryPath)),
                event("fork", .fork, actor: "trail-dev", subject: "trail-dev/trailhead-ios", excerpt: nil, hoursAgo: 75,
                      target: .repository(path: "trail-dev/trailhead-ios"))
            ]
        }
        return events.sorted { $0.date > $1.date }
    }

    // MARK: - Inbox

    static func inbox(for host: CodeHostKind, clock: FakeClock) -> [CodeInboxItem] {
        let repositories = FakeCodeHostCatalog.repositories(for: host, clock: clock)
        guard let primary = repositories.first?.repository else { return [] }
        let secondary = repositories.dropFirst().first?.repository ?? primary
        func item(_ id: String, _ repository: CodeRepository, _ title: String, _ reason: CodeInboxReason, _ kind: CodeInboxSubjectKind,
                  unread: Bool, hoursAgo: Double, target: CodeFeedTarget) -> CodeInboxItem {
            CodeInboxItem(id: "\(host.rawValue).inbox.\(id)", repositoryPath: repository.fullPath, title: title, reason: reason,
                          subjectKind: kind, isUnread: unread, updatedAt: clock.date(hoursAgo: hoursAgo), target: target,
                          webURL: repository.webURL, canMarkRead: host != .azureDevOps)
        }
        let review = reviewRequestedPullRequest
        switch host {
        case .github:
            return [
                item("review", primary, "Bump version to 3.2.0", .reviewRequested, .pullRequest, unread: true, hoursAgo: 0.5,
                     target: .pullRequest(number: review, opensReview: true)),
                item("ci", secondary, "Tests workflow run failed for main", .ciFailed, .run, unread: true, hoursAgo: 1,
                     target: .run(runId: FakeCodeHostCatalog.failedRunId, jobId: FakeCodeHostCatalog.failedJobId)),
                item("mention", primary, "Offline tile cache: evict by region", .mention, .pullRequest, unread: true, hoursAgo: 2,
                     target: .pullRequest(number: 43, commentId: "fake-comment-2")),
                item("release", primary, "Trails, offline", .watching, .release, unread: true, hoursAgo: 3,
                     target: .release(tag: FakeCodeBrowsingCatalog.releaseTag)),
                item("assigned", primary, "Investigate showing trail closure notices in the app", .assigned, .issue, unread: false,
                     hoursAgo: 20, target: .issue(number: taskIssueNumber)),
                item("author", secondary, "Fix currency rounding on export", .author, .pullRequest, unread: false, hoursAgo: 28,
                     target: .pullRequest(number: 41)),
                item("comment", primary, "Group sent invitations at the top of Users", .comment, .issue, unread: false, hoursAgo: 40,
                     target: .issue(number: 101, commentId: "101.comment.1")),
                item("state", primary, "Crash when opening an archived repository", .stateChange, .issue, unread: false, hoursAgo: 70,
                     target: .issue(number: 90))
            ]
        case .gitlab:
            return [
                item("review", primary, "Material 3 map controls", .reviewRequested, .pullRequest, unread: true, hoursAgo: 0.5,
                     target: .pullRequest(number: 41, opensReview: true)),
                item("ci", primary, "Pipeline failed on main", .ciFailed, .run, unread: true, hoursAgo: 1,
                     target: .run(runId: nil)),
                item("mention", primary, "Investigate showing trail closure notices in the app", .mention, .issue, unread: true,
                     hoursAgo: 4, target: .issue(number: taskIssueNumber, commentId: "\(taskIssueNumber).comment.0")),
                item("approval", primary, "Material 3 map controls", .approvalRequired, .pullRequest, unread: true, hoursAgo: 6,
                     target: .pullRequest(number: 41)),
                item("assigned", primary, "Investigate showing trail closure notices in the app", .assigned, .issue, unread: false,
                     hoursAgo: 30, target: .issue(number: taskIssueNumber))
            ]
        case .azureDevOps:
            return [
                item("review", primary, "Release notes for 3.2.0", .reviewRequested, .pullRequest, unread: true, hoursAgo: 0.5,
                     target: .pullRequest(number: 41, opensReview: true)),
                item("author", primary, "Release notes for 3.2.0", .author, .pullRequest, unread: true, hoursAgo: 0.6,
                     target: .pullRequest(number: 41)),
                item("workitem", primary, "Crash when opening an archived repository", .assigned, .issue, unread: true, hoursAgo: 24,
                     target: .issue(number: 4821)),
                item("build", secondary, "Mosaic-CI #90", .ciFailed, .run, unread: true, hoursAgo: 90, target: .run(runId: nil))
            ]
        }
    }
}
#endif
