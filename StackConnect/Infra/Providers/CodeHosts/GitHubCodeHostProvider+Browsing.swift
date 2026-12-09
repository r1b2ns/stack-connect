import Foundation

/// GitHub REST v3 browsing (plan `code-navigation.md`, API table): branches
/// (`/branches`, tip commits of the first `branchDetails`), commits of a
/// branch (`/commits?sha=`, `Link` paging), a commit with its files and
/// patches (`/commits/{sha}`), Actions runs (`/actions/runs`, filters
/// `branch`, `actor`, `status`), tags (`/tags` + tip commits + `/releases`).
/// A tag's name works wherever a branch's does (`sha=`, `branch=`).
extension GitHubCodeHostProvider: CodeHostBrowsing {

    func branches(in repository: CodeRepository) async throws -> [CodeBranch] {
        let listURL = try url("/repos/\(repository.fullPath)/branches", query: [("per_page", "100")])
        var limited = client
        limited.maxPages = CodeHostBrowsingLimits.branchPages
        let web = CodeHostWebURL.sanitized(repository.webURL)
        var branches = try await limited.getAllPages([GitHubBranch].self, from: listURL).map { branch in
            CodeBranch(
                name: branch.name,
                commitSHA: branch.commit?.sha,
                isDefault: branch.name == repository.defaultBranch,
                isProtected: branch.protected ?? false,
                webURL: web?.appendingPathComponent("tree/\(branch.name)")
            )
        }
        // The list has no commit details: the tip commit of the branches
        // shown first (default, protected, then GitHub's order), best effort.
        let picked = Self.branchesNeedingDetails(branches)
        let tips = await withTaskGroup(of: (String, GitHubCommit?).self) { group in
            for branch in picked {
                guard let sha = branch.commitSHA else { continue }
                group.addTask { (branch.name, try? await self.tipCommit(sha: sha, in: repository)) }
            }
            var tips: [String: GitHubCommit] = [:]
            for await (name, commit) in group {
                if let commit { tips[name] = commit }
            }
            return tips
        }
        for index in branches.indices {
            guard let tip = tips[branches[index].name] else { continue }
            branches[index].lastCommitAuthor = tip.commit.author?.name ?? tip.author?.login
            branches[index].lastCommitAuthorLogin = tip.author?.login
            branches[index].lastCommitDate = CodeHostDate.parse(tip.commit.author?.date)
            branches[index].lastCommitTitle = tip.commit.message.firstLine
        }
        return CodeBranch.sorted(branches)
    }

    /// Default first, then protected, then the rest in order, at most
    /// `branchDetails`.
    static func branchesNeedingDetails(_ branches: [CodeBranch]) -> [CodeBranch] {
        let ordered = branches.filter(\.isDefault)
            + branches.filter { !$0.isDefault && $0.isProtected }
            + branches.filter { !$0.isDefault && !$0.isProtected }
        return Array(ordered.prefix(CodeHostBrowsingLimits.branchDetails))
    }

    /// One commit without its files: the first of the list starting at it.
    private func tipCommit(sha: String, in repository: CodeRepository) async throws -> GitHubCommit? {
        let (commits, _) = try await client.get([GitHubCommit].self, from: try url("/repos/\(repository.fullPath)/commits", query: [
            ("sha", sha), ("per_page", "1")
        ]))
        return commits.first
    }

    /// `/tags` (no dates, no messages), the tip commit of the first
    /// `tagDetails` tags (highest versions first) and one page of
    /// `/releases` to tell which have a release (best effort: unknown when
    /// it fails).
    func tagList(in repository: CodeRepository) async throws -> [CodeTag] {
        let listURL = try url("/repos/\(repository.fullPath)/tags", query: [("per_page", "100")])
        var limited = client
        limited.maxPages = CodeHostBrowsingLimits.tagPages
        let web = CodeHostWebURL.sanitized(repository.webURL)
        async let releaseNames = releaseTagNames(in: repository)
        var tags = CodeTag.sorted(try await limited.getAllPages([GitHubTag].self, from: listURL).map { tag in
            CodeTag(name: tag.name, commitSHA: tag.commit?.sha, webURL: web?.appendingPathComponent("tree/\(tag.name)"))
        })
        let picked = tags.prefix(CodeHostBrowsingLimits.tagDetails)
        let tips = await withTaskGroup(of: (String, GitHubCommit?).self) { group in
            for tag in picked {
                guard let sha = tag.commitSHA else { continue }
                group.addTask { (tag.name, try? await self.tipCommit(sha: sha, in: repository)) }
            }
            var tips: [String: GitHubCommit] = [:]
            for await (name, commit) in group {
                if let commit { tips[name] = commit }
            }
            return tips
        }
        let releases = await releaseNames
        for index in tags.indices {
            let name = tags[index].name
            if let tip = tips[name] {
                tags[index].commitTitle = tip.commit.message.firstLine
                tags[index].commitAuthor = tip.commit.author?.name ?? tip.author?.login
                tags[index].date = CodeHostDate.parse(tip.commit.author?.date)
            }
            if let releases {
                let hasRelease = releases.contains(name)
                tags[index].hasRelease = hasRelease
                if hasRelease, let web {
                    tags[index].webURL = web.appendingPathComponent("releases/tag/\(name)")
                }
            }
        }
        return CodeTag.sorted(tags)
    }

    /// The tag names of the latest 100 published releases; `nil` when the
    /// listing fails.
    private func releaseTagNames(in repository: CodeRepository) async -> Set<String>? {
        guard let releasesURL = try? url("/repos/\(repository.fullPath)/releases", query: [("per_page", "100")]),
              let answer = try? await client.get([GitHubRelease].self, from: releasesURL) else { return nil }
        return Set(answer.0.filter { $0.draft != true }.compactMap(\.tagName))
    }

    func commits(in repository: CodeRepository, branch: String, cursor: String?) async throws -> CodePage<CodeCommit> {
        let page = Self.page(cursor)
        let (commits, response) = try await client.get([GitHubCommit].self, from: try url("/repos/\(repository.fullPath)/commits", query: [
            ("sha", branch),
            ("per_page", String(CodeBrowsingPaging.pageSize)),
            ("page", String(page))
        ]))
        let hasNext = CodeHostHTTPClient.nextPageURL(response) != nil
        return CodePage(items: commits.map(Self.map), nextCursor: hasNext ? String(page + 1) : nil)
    }

    /// The commit and its first page of files (up to 300, with patches).
    func commitDetail(sha: String, in repository: CodeRepository) async throws -> CodeCommitDetail {
        let (detail, response) = try await client.get(GitHubCommitDetail.self, from: try url(
            "/repos/\(repository.fullPath)/commits/\(CodeHostHTTPClient.segment(sha))"
        ))
        return Self.map(detail, filesTruncated: CodeHostHTTPClient.nextPageURL(response) != nil)
    }

    func fileDiff(of file: CodeFileChange, in commit: CodeCommitDetail, repository: CodeRepository) async throws -> CodeDiff {
        CodeUnifiedDiffParser.diff(of: file)
    }

    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun> {
        let page = Self.page(cursor)
        var query: [(String, String)] = []
        if let branch = filter.branch { query.append(("branch", branch)) }
        if let user = filter.requestedBy { query.append(("actor", user.login)) }
        if let sha = filter.commitSHA { query.append(("head_sha", sha)) }
        let path = "/repos/\(repository.fullPath)/actions/runs"
        switch filter.status {
        case .inProgress?:
            // One status per call: running and queued, one page of 100 each.
            async let running = client.get(GitHubWorkflowRuns.self, from: try url(path, query: query + [("status", "in_progress"), ("per_page", "100")]))
            async let queued = client.get(GitHubWorkflowRuns.self, from: try url(path, query: query + [("status", "queued"), ("per_page", "100")]))
            let runs = try await running.0.workflowRuns + queued.0.workflowRuns
            return CodePage(items: Self.newestFirst(runs.map(Self.map)), nextCursor: nil)
        case .failed?:
            query.append(("status", "failure"))
        case nil:
            break
        }
        query += [("per_page", String(CodeBrowsingPaging.pageSize)), ("page", String(page))]
        let (runs, response) = try await client.get(GitHubWorkflowRuns.self, from: try url(path, query: query))
        let hasNext = CodeHostHTTPClient.nextPageURL(response) != nil
            || (runs.totalCount.map { page * CodeBrowsingPaging.pageSize < $0 } ?? false)
        return CodePage(items: runs.workflowRuns.map(Self.map), nextCursor: hasNext ? String(page + 1) : nil)
    }

    /// Runs merged from two listings, newest start first, each once.
    static func newestFirst(_ runs: [CodePipelineRun]) -> [CodePipelineRun] {
        var seen = Set<String>()
        return runs.filter { seen.insert($0.id).inserted }
            .sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
    }

    /// The runs of `branch` (one page of 100); without a branch, the runs of
    /// each commit (`head_sha`), at most `commitStatusLookups`.
    func commitStatuses(for shas: [String], branch: String?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        guard !shas.isEmpty else { return [:] }
        let path = "/repos/\(repository.fullPath)/actions/runs"
        var runs: [CodePipelineRun] = []
        if let branch {
            let (list, _) = try await client.get(GitHubWorkflowRuns.self, from: try url(path, query: [("branch", branch), ("per_page", "100")]))
            runs = list.workflowRuns.map(Self.map)
        } else {
            for sha in shas.prefix(CodeHostBrowsingLimits.commitStatusLookups) {
                let (list, _) = try await client.get(GitHubWorkflowRuns.self, from: try url(path, query: [("head_sha", sha), ("per_page", "20")]))
                runs += list.workflowRuns.map(Self.map)
            }
        }
        return CodePipelineStatus.perCommit(runs, shas: shas)
    }

    // MARK: - Mapping

    /// A cursor's page number (1 for the first page).
    static func page(_ cursor: String?) -> Int {
        max(1, cursor.flatMap { Int($0) } ?? 1)
    }

    static func map(_ detail: GitHubCommitDetail, filesTruncated: Bool) -> CodeCommitDetail {
        CodeCommitDetail(
            commit: CodeCommit(
                sha: detail.sha,
                title: detail.commit.message.firstLine,
                author: detail.commit.author?.name ?? detail.author?.login,
                date: CodeHostDate.parse(detail.commit.author?.date),
                webURL: CodeHostWebURL.parse(detail.htmlURL)
            ),
            message: detail.commit.message,
            authorLogin: detail.author?.login,
            authorEmail: detail.commit.author?.email,
            parentSHAs: (detail.parents ?? []).map(\.sha),
            files: (detail.files ?? []).map(Self.map),
            filesTruncated: filesTruncated
        )
    }

    /// GitHub leaves `patch` out for binary files and diffs too large to
    /// show; a file without changed lines and without a patch is binary.
    static func map(_ file: GitHubCommitDetail.File) -> CodeFileChange {
        let kind: CodeFileChangeKind
        switch file.status {
        case "added"?, "copied"?: kind = .added
        case "removed"?:          kind = .deleted
        case "renamed"?:          kind = .renamed
        default:                  kind = .modified
        }
        let additions = file.additions ?? 0
        let deletions = file.deletions ?? 0
        let hasPatch = !(file.patch ?? "").isEmpty
        return CodeFileChange(
            path: file.filename,
            previousPath: kind == .renamed ? file.previousFilename : nil,
            kind: kind,
            additions: file.additions,
            deletions: file.deletions,
            patch: hasPatch ? file.patch : nil,
            isBinary: !hasPatch && additions + deletions == 0 && kind != .renamed,
            isTooLarge: !hasPatch && additions + deletions > 0
        )
    }
}

// MARK: - Wire types

struct GitHubRelease: Decodable {
    let tagName: String?
    let draft: Bool?

    enum CodingKeys: String, CodingKey {
        case draft
        case tagName = "tag_name"
    }
}

struct GitHubBranch: Decodable {
    struct Commit: Decodable { let sha: String? }
    let name: String
    let commit: Commit?
    let protected: Bool?
}

struct GitHubCommitDetail: Decodable {
    struct Detail: Decodable {
        struct Person: Decodable {
            let name: String?
            let email: String?
            let date: String?
        }
        let message: String
        let author: Person?
    }
    struct Account: Decodable { let login: String? }
    struct Parent: Decodable { let sha: String }
    struct File: Decodable {
        let filename: String
        let previousFilename: String?
        /// "added", "removed", "modified", "renamed", "copied", "changed",
        /// "unchanged".
        let status: String?
        let additions: Int?
        let deletions: Int?
        let patch: String?

        enum CodingKeys: String, CodingKey {
            case filename, status, additions, deletions, patch
            case previousFilename = "previous_filename"
        }
    }

    let sha: String
    let commit: Detail
    let author: Account?
    let htmlURL: String?
    let parents: [Parent]?
    let files: [File]?

    enum CodingKeys: String, CodingKey {
        case sha, commit, author, parents, files
        case htmlURL = "html_url"
    }
}
