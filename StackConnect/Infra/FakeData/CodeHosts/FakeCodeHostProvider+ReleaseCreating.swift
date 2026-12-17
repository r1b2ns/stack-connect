#if DEBUG
import Foundation

/// Tag and release creation in the fake data mode, kept in memory for the
/// session by `FakeCodeReleaseWriteStore`: a new tag joins the Tags list
/// (newest first), a new release the Releases list (and marks its tag as
/// released). Unlike the other fake writes, GitLab's read-only token is
/// ignored here, so every host can show the whole flow; the read-only banner
/// is covered by unit tests. A tag name starting with `release/` is refused
/// by a rule (GitHub ruleset, GitLab protected tag, Azure DevOps "Create
/// tag" permission), to show that error.
extension FakeCodeHostProvider: CodeTagCreating, CodeReleaseCreating {

    /// The protected pattern of the fake repositories.
    static let protectedTagPrefix = "release/"

    func createTag(_ draft: CodeTagDraft, in repository: CodeRepository) async throws -> CodeTag {
        let entry = try entry(repository)
        try await Task.sleep(for: .milliseconds(300))
        try checkTagName(draft.name, in: entry)
        let commit = entry.browsing.commitsByBranch.values.lazy.compactMap { $0.first { $0.sha == draft.commitSHA } }.first
        let tag = CodeTag(name: draft.name, commitSHA: draft.commitSHA, date: Date(), commitTitle: commit?.title,
                          commitAuthor: commit?.author, message: host == .gitlab ? draft.message : nil,
                          hasRelease: host == .azureDevOps ? nil : false, webURL: Self.tagWebURL(draft.name, repository: repository))
        FakeCodeReleaseWriteStore.shared.add(tag, in: repository)
        return tag
    }

    func createRelease(_ draft: CodeReleaseDraft, in repository: CodeRepository) async throws -> CodeRelease {
        guard host != .azureDevOps else { throw CodeHostError.notFound }
        let entry = try entry(repository)
        try await Task.sleep(for: .milliseconds(400))
        let store = FakeCodeReleaseWriteStore.shared
        var sha = entry.browsing.tags.first { $0.name == draft.tagName }?.commitSHA
            ?? store.tags(in: repository).first { $0.name == draft.tagName }?.commitSHA
        if let target = draft.newTagTarget {
            try checkTagName(draft.tagName, in: entry)
            sha = entry.browsing.commitsByBranch[target]?.first?.sha ?? target
            // A GitHub draft doesn't create its tag until it's published.
            if !(host == .github && draft.isDraft), let sha {
                _ = try await createTag(CodeTagDraft(name: draft.tagName, commitSHA: sha, message: draft.tagMessage), in: repository)
            }
        }
        let now = Date()
        let isUpcoming = host == .gitlab && (draft.releasedAt.map { $0 > now } ?? false)
        let release = CodeRelease(
            id: "\(repository.externalId).release.session.\(draft.tagName)",
            tagName: draft.tagName,
            name: draft.name.isEmpty ? nil : draft.name,
            body: draft.notes.isEmpty ? nil : draft.notes,
            author: FakeCodeDiscoveryCatalog.viewer(for: host).login,
            publishedAt: draft.isDraft ? nil : (draft.releasedAt ?? now),
            isPrerelease: host == .github ? draft.isPrerelease : isUpcoming,
            isDraft: host == .github && draft.isDraft,
            isLatest: host == .github ? draft.gitHubMakeLatest == "true" : !isUpcoming,
            commitSHA: sha,
            assets: draft.links.map { CodeReleaseAsset(id: $0.id.uuidString, name: $0.name, downloadURL: $0.url) },
            webURL: CodeHostWebURL.sanitized(repository.webURL)?
                .appendingPathComponent(host == .gitlab ? "-/releases/\(draft.tagName)" : "releases/tag/\(draft.tagName)")
        )
        store.add(release, in: repository)
        return release
    }

    /// GitHub-style "What's Changed" from the target's commits, or the app's
    /// own list on GitLab (`CodeReleaseNotesBuilder`).
    func generateReleaseNotes(_ request: CodeReleaseNotesRequest, in repository: CodeRepository) async throws -> String {
        let entry = try entry(repository)
        try await Task.sleep(for: .milliseconds(300))
        let branch = request.target ?? entry.browsing.defaultBranch
        let commits = Array((entry.browsing.commitsByBranch[branch] ?? []).prefix(12))
        guard host == .github else {
            return CodeReleaseNotesBuilder.notes(commits: commits, since: request.previousTag)
        }
        let people = ["mateus-r", "lukas-k", "avery-j", "dev-ana"]
        var lines = ["## What's Changed"]
        for (index, commit) in commits.prefix(4).enumerated() {
            lines.append("* \(commit.title) by @\(people[index % people.count]) in #\(961 - index * 3)")
        }
        lines += ["", "## New Contributors", "* @dev-ana made their first contribution in #955", ""]
        lines.append("**Full Changelog**: \(request.previousTag ?? entry.browsing.tags.first?.name ?? "v2.6.0")...\(request.tagName)")
        return lines.joined(separator: "\n")
    }

    func releaseMilestones(in repository: CodeRepository) async throws -> [String] {
        host == .gitlab ? ["2.6.1", "2.7"] : []
    }

    private func checkTagName(_ name: String, in entry: FakeCodeHostCatalog.Repository) throws {
        let existing = entry.browsing.tags.map(\.name) + FakeCodeReleaseWriteStore.shared.tags(in: entry.repository).map(\.name)
        if existing.contains(name) { throw CodeRefWriteError.alreadyExists }
        if name.hasPrefix(Self.protectedTagPrefix) { throw CodeRefWriteError.blocked(hostMessage: nil) }
    }

    static func tagWebURL(_ name: String, repository: CodeRepository) -> URL? {
        let web = CodeHostWebURL.sanitized(repository.webURL)
        switch repository.host {
        case .github:      return web?.appendingPathComponent("tree/\(name)")
        case .gitlab:      return web?.appendingPathComponent("-/tags/\(name)")
        case .azureDevOps: return web.flatMap { URL(string: "\($0.absoluteString)?version=GT\(name)") }
        }
    }
}

// MARK: - Store

/// The session's new tags and releases of the fake data mode, by repository
/// id. A lock rather than an actor: the reads apply it synchronously.
final class FakeCodeReleaseWriteStore: @unchecked Sendable {

    static let shared = FakeCodeReleaseWriteStore()

    private let lock = NSLock()
    /// Created this session, newest last.
    private var createdTags: [String: [CodeTag]] = [:]
    private var createdReleases: [String: [CodeRelease]] = [:]

    func add(_ tag: CodeTag, in repository: CodeRepository) {
        lock.withLock { createdTags[repository.id, default: []].append(tag) }
    }

    func add(_ release: CodeRelease, in repository: CodeRepository) {
        lock.withLock { createdReleases[repository.id, default: []].append(release) }
    }

    func tags(in repository: CodeRepository) -> [CodeTag] {
        lock.withLock { createdTags[repository.id] ?? [] }
    }

    func releases(in repository: CodeRepository) -> [CodeRelease] {
        lock.withLock { createdReleases[repository.id] ?? [] }
    }

    /// `catalog` with this session's tags, a tag with a new release marked
    /// as released; newest first (`CodeTag.sorted`).
    func appliedTags(to catalog: [CodeTag], in repository: CodeRepository) -> [CodeTag] {
        let released = Set(releases(in: repository).filter { !$0.isDraft }.map(\.tagName))
        let tags = (catalog + tags(in: repository)).map { tag -> CodeTag in
            var tag = tag
            if released.contains(tag.name), tag.hasRelease != nil { tag.hasRelease = true }
            return tag
        }
        return CodeTag.sorted(tags)
    }

    /// The session's releases (newest first) before `catalog`. A new release
    /// marked latest takes the mark from the catalog's.
    func appliedReleases(to catalog: [CodeRelease], in repository: CodeRepository) -> [CodeRelease] {
        let created = Array(releases(in: repository).reversed())
        guard !created.isEmpty else { return catalog }
        let newLatest = created.contains(where: \.isLatest)
        let older = catalog.map { release -> CodeRelease in
            var release = release
            if newLatest { release.isLatest = false }
            return release
        }
        var seenLatest = false
        let newest = created.map { release -> CodeRelease in
            var release = release
            release.isLatest = release.isLatest && !seenLatest
            if release.isLatest { seenLatest = true }
            return release
        }
        return newest + older
    }

    /// Forgets everything (tests).
    func reset() {
        lock.withLock {
            createdTags = [:]
            createdReleases = [:]
        }
    }
}
#endif
