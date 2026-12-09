import Foundation
import StackCore

// MARK: - Tag versions

/// Version tags of a repository (plan `projects.md` §7, phase 5b): "v2.6.0",
/// "2.6.0", "release-2.6.0", "release/2.6" and "version-2.6.0" all name
/// version 2.6.0. Anything else ("nightly", "2026-12-01", "v3") is not a
/// version tag.
enum CodeTagVersion {

    /// The version a tag names ("2.6.0" for "release-2.6.0"), `nil` when the
    /// tag doesn't name one.
    static func version(of tagName: String) -> String? {
        let value = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = value.wholeMatch(of: pattern) else { return nil }
        return String(match.output.1)
    }

    /// `[refs/tags/][release|rel|version|ver][-_/ ][v]1.2[.3[.4]]`.
    private static var pattern: Regex<(Substring, Substring)> {
        #/(?i)(?:refs\/tags\/)?(?:(?:release|rel|version|ver)[-_\/ ]?)?v?(\d+(?:\.\d+){1,3})/#
    }

    /// A tag with the version it names.
    struct Tagged: Hashable {
        let tag: CodeTag
        let version: String
    }

    /// The version tags of `tags`, newest version first. Several spellings
    /// of one version ("v2.6.0", "2.6") keep the first the host listed.
    static func versionTags(_ tags: [CodeTag]) -> [Tagged] {
        var seen = Set<String>()
        var tagged: [Tagged] = []
        for tag in tags {
            guard let version = version(of: tag.name),
                  let key = ProjectVersionString.normalized(version),
                  seen.insert(key).inserted else { continue }
            tagged.append(Tagged(tag: tag, version: version))
        }
        return tagged.sorted { ProjectVersionString.isNewer($0.version, than: $1.version) }
    }

    /// One release per version tag: the newest `limit` tags, each with the
    /// tag of the version just before it (`nil` for the oldest version).
    static func releases(in tags: [CodeTag], limit: Int) -> [(tagged: Tagged, previous: CodeTag?)] {
        let sorted = versionTags(tags)
        return sorted.prefix(limit).enumerated().map { index, tagged in
            (tagged, index + 1 < sorted.count ? sorted[index + 1].tag : nil)
        }
    }
}

// MARK: - Merged pull requests

/// A pull / merge request merged between two tags, read from a commit's
/// title (the hosts' merge and squash conventions). Neither host lists PRs
/// by tag, so the commits of the range are the one source.
struct CodeMergedPullRequest: Hashable, Sendable {
    let number: Int
    /// `nil` for a GitHub merge commit ("Merge pull request #12 from …").
    let title: String?
    let date: Date?

    /// - GitHub merge commit: "Merge pull request #123 from owner/branch".
    /// - GitHub squash merge: "Title (#123)".
    /// - Azure DevOps: "Merged PR 123: Title".
    ///
    /// GitLab merge commits ("Merge branch 'x' into 'main'") carry the merge
    /// request number in the message body only, which isn't read: none.
    static func parse(_ commit: CodeCommit) -> CodeMergedPullRequest? {
        let title = commit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = title.wholeMatch(of: #/Merge pull request #(\d+) from .+/#), let number = Int(match.output.1) {
            return CodeMergedPullRequest(number: number, title: nil, date: commit.date)
        }
        if let match = title.wholeMatch(of: #/Merged PR (\d+): (.+)/#), let number = Int(match.output.1) {
            return CodeMergedPullRequest(number: number, title: String(match.output.2), date: commit.date)
        }
        if let match = title.wholeMatch(of: #/(.+?) \(#(\d+)\)/#), let number = Int(match.output.2) {
            return CodeMergedPullRequest(number: number, title: String(match.output.1), date: commit.date)
        }
        return nil
    }

    /// The merged pull requests of `commits` (newest first), each once.
    static func parse(_ commits: [CodeCommit]) -> [CodeMergedPullRequest] {
        var seen = Set<Int>()
        return commits.compactMap(parse).filter { seen.insert($0.number).inserted }
    }
}

// MARK: - Web pages

/// The host's web pages of a repository's tags, ranges and pull requests.
enum CodeHostWebLinks {

    static func tag(_ tag: String, in repository: CodeRepository) -> URL? {
        guard let base = CodeHostWebURL.sanitized(repository.webURL) else { return nil }
        switch repository.host {
        case .github:      return base.appending(path: "releases/tag").appending(path: tag)
        case .gitlab:      return base.appending(path: "-/tags").appending(path: tag)
        case .azureDevOps: return base.appending(queryItems: [URLQueryItem(name: "version", value: "GT\(tag)")])
        }
    }

    /// The comparison of `previous` and `tag`; the tag alone without `previous`.
    static func compare(_ previous: String?, _ tag: String, in repository: CodeRepository) -> URL? {
        guard let previous else { return self.tag(tag, in: repository) }
        guard let base = CodeHostWebURL.sanitized(repository.webURL) else { return nil }
        switch repository.host {
        case .github:
            return base.appending(path: "compare").appending(path: "\(previous)...\(tag)")
        case .gitlab:
            return base.appending(path: "-/compare").appending(path: "\(previous)...\(tag)")
        case .azureDevOps:
            return base.appending(path: "branchCompare").appending(queryItems: [
                URLQueryItem(name: "baseVersion", value: "GT\(previous)"),
                URLQueryItem(name: "targetVersion", value: "GT\(tag)")
            ])
        }
    }

    static func pullRequest(_ number: Int, in repository: CodeRepository) -> URL? {
        guard let base = CodeHostWebURL.sanitized(repository.webURL) else { return nil }
        switch repository.host {
        case .github:      return base.appending(path: "pull/\(number)")
        case .gitlab:      return base.appending(path: "-/merge_requests/\(number)")
        case .azureDevOps: return base.appending(path: "pullrequest/\(number)")
        }
    }
}

// MARK: - Source

/// The code hosts' part of the release timeline (plan `projects.md` §7,
/// phase 5b): for each linked repository, its newest version tags, and for
/// each, the commits and merged pull requests since the previous version tag.
/// Events carry the tag's version, so the builder files them with the
/// stores' events of the same version. Fetched only (nothing is stored).
///
/// Bounded: `maxVersionTags` tags per repository (one tags call, one commits
/// call per tag); a failure skips that repository (tags) or that range
/// (commits); a rate limit stops the repository's remaining commit calls.
@MainActor
struct CodeHostReleaseEventSource: ProjectReleaseEventSource {

    /// Version tags per repository whose commits are read.
    static let maxVersionTags = 5
    /// Merged pull requests listed per version; the rest is "and N more".
    static let maxPullRequestEvents = 3
    /// A commits answer of this size is the hosts' first page: "100+".
    static let commitPageSize = 100

    let storage: PersistentStorable
    let providers: any CodeHostProviderResolving

    var name: String { "CodeHosts" }

    func storedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent] { [] }

    func fetchedEvents(in scope: ProjectScope) async -> [ProjectReleaseEvent]? {
        let entries = await ProjectRepositoryCatalog.entries(for: scope.items, storage: storage)
        guard !entries.isEmpty else { return nil }
        var events: [ProjectReleaseEvent] = []
        var fetchedAny = false
        for entry in entries {
            guard let account = entry.account, let repository = entry.repository, account.allowsRepository(repository),
                  let provider = providers.provider(for: account) else { continue }
            let tags: [CodeTag]
            do {
                tags = try await provider.tags(in: repository)
                fetchedAny = true
            } catch {
                Log.print.error("[ProjectReleases] Tags of a \(repository.host.rawValue, privacy: .public) repository failed: \(CodeHostError.from(error).category, privacy: .public)")
                continue
            }
            events += await releaseEvents(of: repository, accountId: entry.accountId, tags: tags, provider: provider)
        }
        return fetchedAny ? events : nil
    }

    private func releaseEvents(of repository: CodeRepository, accountId: String, tags: [CodeTag],
                               provider: any CodeHostProviding) async -> [ProjectReleaseEvent] {
        var events: [ProjectReleaseEvent] = []
        var isRateLimited = false
        for (tagged, previous) in CodeTagVersion.releases(in: tags, limit: Self.maxVersionTags) {
            var commits: [CodeCommit]?
            if let previous, !isRateLimited {
                do {
                    commits = try await provider.commits(in: repository, since: previous.name, until: tagged.tag.name)
                } catch {
                    let codeHostError = CodeHostError.from(error)
                    Log.print.error("[ProjectReleases] Commits of a \(repository.host.rawValue, privacy: .public) range failed: \(codeHostError.category, privacy: .public)")
                    if case .rateLimited = codeHostError { isRateLimited = true }
                }
            }
            events += Self.events(repository: repository, accountId: accountId, tagged: tagged, previous: previous, commits: commits)
        }
        return events
    }

    // MARK: Events

    /// The events of one version tag: the tag, then (with the range's
    /// commits) "N commits" and up to `maxPullRequestEvents` merged pull
    /// requests, plus "and N more". Same-date events keep that order (ids).
    static func events(
        repository: CodeRepository,
        accountId: String,
        tagged: CodeTagVersion.Tagged,
        previous: CodeTag?,
        commits: [CodeCommit]?
    ) -> [ProjectReleaseEvent] {
        let tag = tagged.tag.name
        let prefix = "code.\(repository.host.rawValue).\(accountId).\(repository.fullPath).\(tag)"
        let badge = ProjectReleaseEventBadge.repository(repository.host)
        let date = tagged.tag.date ?? commits?.compactMap(\.date).max()
        var events = [
            ProjectReleaseEvent(
                id: "\(prefix).a-tag",
                badge: badge,
                version: tagged.version,
                title: String(localized: "Tag \(tag)", comment: "Release timeline: a repository tag of the version, e.g. Tag v2.6.0."),
                detail: repository.name,
                date: date,
                dateKind: .tagged,
                statusColor: .blue,
                target: CodeHostWebLinks.tag(tag, in: repository).map(ProjectReleaseEventTarget.webURL)
            )
        ]
        guard let commits, let previous else { return events }

        let compareURL = CodeHostWebLinks.compare(previous.name, tag, in: repository).map(ProjectReleaseEventTarget.webURL)
        let isCapped = commits.count >= commitPageSize && repository.host != .gitlab
        let since = String(localized: "Since \(previous.name)", comment: "Release timeline: the commits of a version are counted from the previous tag, e.g. Since v2.5.0.")
        events.append(ProjectReleaseEvent(
            id: "\(prefix).b-commits",
            badge: badge,
            version: tagged.version,
            title: commitsTitle(commits.count, isCapped: isCapped),
            detail: [repository.name, since].joined(separator: " · "),
            date: date,
            dateKind: .committed,
            statusColor: .gray,
            target: compareURL
        ))

        let pulls = CodeMergedPullRequest.parse(commits)
        for pull in pulls.prefix(maxPullRequestEvents) {
            let title = pull.title.map {
                String(localized: "Merged PR #\(pull.number) · \($0)", comment: "Release timeline: a pull / merge request merged in the version, with its number and title.")
            } ?? String(localized: "Merged PR #\(pull.number)", comment: "Release timeline: a pull request merged in the version, with its number.")
            events.append(ProjectReleaseEvent(
                id: "\(prefix).c-pr.\(String(format: "%08d", pull.number))",
                badge: badge,
                version: tagged.version,
                title: title,
                detail: repository.name,
                date: pull.date,
                dateKind: .committed,
                statusColor: .green,
                target: CodeHostWebLinks.pullRequest(pull.number, in: repository).map(ProjectReleaseEventTarget.webURL)
            ))
        }
        if pulls.count > maxPullRequestEvents {
            let shown = pulls.prefix(maxPullRequestEvents)
            events.append(ProjectReleaseEvent(
                id: "\(prefix).d-more",
                badge: badge,
                version: tagged.version,
                title: String(localized: "And \(pulls.count - shown.count) more merged pull requests", comment: "Release timeline: merged pull requests of the version not listed one by one."),
                detail: repository.name,
                date: shown.compactMap(\.date).min(),
                dateKind: .committed,
                statusColor: .green,
                target: compareURL
            ))
        }
        return events
    }

    /// "12 commits", or "100+ commits" for a capped answer.
    static func commitsTitle(_ count: Int, isCapped: Bool) -> String {
        if isCapped {
            return String(localized: "\(count)+ commits", comment: "Release timeline: at least this many commits since the previous tag (the host's first page).")
        }
        return String(localized: "\(count) commits", comment: "Release timeline: the commits since the previous tag.")
    }
}
