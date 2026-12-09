import Foundation

/// GitLab REST v4 browsing (plan `code-navigation.md`, API table): branches
/// with their tip commit (`/repository/branches`), commits of a branch
/// (`/repository/commits?ref_name=`), a commit (`/repository/commits/:sha`)
/// and its diffs (`…/diff`), pipelines (`/pipelines`, filters `ref`,
/// `username`, `status`), tags (`/repository/tags`, commit and release
/// included). Pages by `Link` or `X-Next-Page`. A tag's name works wherever
/// a branch's does (`ref_name=`, `ref=`).
extension GitLabCodeHostProvider: CodeHostBrowsing {

    func branches(in repository: CodeRepository) async throws -> [CodeBranch] {
        let listURL = try url("/projects/\(repository.externalId)/repository/branches", query: [("per_page", "100")])
        var limited = client
        limited.maxPages = CodeHostBrowsingLimits.branchPages
        let branches = try await Self.allPages([GitLabBranch].self, from: listURL, client: limited).map { branch in
            CodeBranch(
                name: branch.name,
                commitSHA: branch.commit?.id,
                isDefault: branch.default ?? (branch.name == repository.defaultBranch),
                isProtected: branch.protected ?? false,
                lastCommitAuthor: branch.commit?.authorName,
                lastCommitAuthorLogin: branch.commit?.authorEmail,
                lastCommitDate: CodeHostDate.parse(branch.commit?.committedDate) ?? CodeHostDate.parse(branch.commit?.authoredDate),
                lastCommitTitle: branch.commit?.title,
                webURL: CodeHostWebURL.parse(branch.webURL)
            )
        }
        return CodeBranch.sorted(branches)
    }

    /// `/repository/tags`, most recently updated first: each with its
    /// commit, its message (annotated) and its release, in one listing.
    func tagList(in repository: CodeRepository) async throws -> [CodeTag] {
        let listURL = try url("/projects/\(repository.externalId)/repository/tags", query: [
            ("order_by", "updated"),
            ("sort", "desc"),
            ("per_page", "100")
        ])
        var limited = client
        limited.maxPages = CodeHostBrowsingLimits.tagPages
        let web = CodeHostWebURL.sanitized(repository.webURL)
        let tags = try await Self.allPages([GitLabTag].self, from: listURL, client: limited).map { tag -> CodeTag in
            let hasRelease = tag.release != nil
            let message = tag.message?.trimmingCharacters(in: .whitespacesAndNewlines)
            let page = hasRelease ? "-/releases/\(tag.name)" : "-/tags/\(tag.name)"
            return CodeTag(
                name: tag.name,
                commitSHA: tag.commit?.id,
                date: CodeHostDate.parse(tag.commit?.committedDate) ?? CodeHostDate.parse(tag.commit?.createdAt),
                commitTitle: tag.commit?.title,
                commitAuthor: tag.commit?.authorName,
                message: (message?.isEmpty ?? true) ? nil : message,
                hasRelease: hasRelease,
                webURL: web?.appendingPathComponent(page)
            )
        }
        return CodeTag.sorted(tags)
    }

    func commits(in repository: CodeRepository, branch: String, cursor: String?) async throws -> CodePage<CodeCommit> {
        let page = GitHubCodeHostProvider.page(cursor)
        let (commits, response) = try await client.get([GitLabCommit].self, from: try url("/projects/\(repository.externalId)/repository/commits", query: [
            ("ref_name", branch),
            ("per_page", String(CodeBrowsingPaging.pageSize)),
            ("page", String(page))
        ]))
        return CodePage(items: commits.map(Self.map), nextCursor: Self.hasNextPage(response) ? String(page + 1) : nil)
    }

    /// The commit, then its diffs (at most `diffFilePages` pages of 100).
    func commitDetail(sha: String, in repository: CodeRepository) async throws -> CodeCommitDetail {
        let base = "/projects/\(repository.externalId)/repository/commits/\(CodeHostHTTPClient.segment(sha))"
        let (commit, _) = try await client.get(GitLabCommitDetail.self, from: try url(base))
        var limited = client
        limited.maxPages = CodeHostBrowsingLimits.diffFilePages
        let diffs = try await Self.allPages([GitLabDiff].self, from: try url("\(base)/diff", query: [("per_page", "100")]), client: limited)
        return Self.map(commit, diffs: diffs)
    }

    func fileDiff(of file: CodeFileChange, in commit: CodeCommitDetail, repository: CodeRepository) async throws -> CodeDiff {
        CodeUnifiedDiffParser.diff(of: file)
    }

    /// The list has no start / finish times nor user: `created_at` stands
    /// for the start, the author is left out ("Mine" still filters on the
    /// host, by `username`).
    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun> {
        let page = GitHubCodeHostProvider.page(cursor)
        var query = [
            ("order_by", "id"),
            ("sort", "desc"),
            ("per_page", String(CodeBrowsingPaging.pageSize)),
            ("page", String(page))
        ]
        if let branch = filter.branch { query.append(("ref", branch)) }
        if let user = filter.requestedBy { query.append(("username", user.login)) }
        if let sha = filter.commitSHA { query.append(("sha", sha)) }
        let path = "/projects/\(repository.externalId)/pipelines"
        switch filter.status {
        case .failed?:
            query.append(("status", "failed"))
        case .inProgress?:
            // One status per call: running and pending, one page of 100 each.
            let live = query.filter { $0.0 != "per_page" && $0.0 != "page" } + [("per_page", "100")]
            async let running = client.get([GitLabPipeline].self, from: try url(path, query: live + [("status", "running")]))
            async let pending = client.get([GitLabPipeline].self, from: try url(path, query: live + [("status", "pending")]))
            let pipelines = try await running.0 + pending.0
            return CodePage(items: GitHubCodeHostProvider.newestFirst(pipelines.map(Self.map)), nextCursor: nil)
        case nil:
            break
        }
        let (pipelines, response) = try await client.get([GitLabPipeline].self, from: try url(path, query: query))
        return CodePage(items: pipelines.map(Self.map), nextCursor: Self.hasNextPage(response) ? String(page + 1) : nil)
    }

    /// The pipelines of `branch` (one page of 100); without a branch, the
    /// pipelines of each commit (`sha`), at most `commitStatusLookups`.
    func commitStatuses(for shas: [String], branch: String?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        guard !shas.isEmpty else { return [:] }
        let path = "/projects/\(repository.externalId)/pipelines"
        var pipelines: [GitLabPipeline] = []
        if let branch {
            pipelines = try await client.get([GitLabPipeline].self, from: try url(path, query: [("ref", branch), ("per_page", "100")])).0
        } else {
            for sha in shas.prefix(CodeHostBrowsingLimits.commitStatusLookups) {
                pipelines += try await client.get([GitLabPipeline].self, from: try url(path, query: [("sha", sha), ("per_page", "20")])).0
            }
        }
        return CodePipelineStatus.perCommit(pipelines.map(Self.map), shas: shas)
    }

    // MARK: - Mapping

    /// A next page by `Link` or a non-empty `X-Next-Page`.
    static func hasNextPage(_ response: HTTPURLResponse) -> Bool {
        if CodeHostHTTPClient.nextPageURL(response) != nil { return true }
        let next = response.value(forHTTPHeaderField: "X-Next-Page")?.trimmingCharacters(in: .whitespaces) ?? ""
        return !next.isEmpty
    }

    static func map(_ commit: GitLabCommitDetail, diffs: [GitLabDiff]) -> CodeCommitDetail {
        let message = commit.message ?? commit.title ?? ""
        return CodeCommitDetail(
            commit: CodeCommit(
                sha: commit.id,
                title: commit.title ?? message.firstLine,
                author: commit.authorName,
                date: CodeHostDate.parse(commit.authoredDate) ?? CodeHostDate.parse(commit.committedDate),
                webURL: CodeHostWebURL.parse(commit.webURL)
            ),
            message: message.trimmingCharacters(in: .whitespacesAndNewlines),
            authorLogin: nil,
            authorEmail: commit.authorEmail,
            parentSHAs: commit.parentIds ?? [],
            files: diffs.map(Self.map),
            filesTruncated: diffs.count >= CodeHostBrowsingLimits.diffFilePages * 100
        )
    }

    /// A too large or collapsed diff comes without its text; a binary one
    /// says "Binary files … differ".
    static func map(_ diff: GitLabDiff) -> CodeFileChange {
        let kind: CodeFileChangeKind
        if diff.newFile == true {
            kind = .added
        } else if diff.deletedFile == true {
            kind = .deleted
        } else if diff.renamedFile == true {
            kind = .renamed
        } else {
            kind = .modified
        }
        let text = diff.diff ?? ""
        let isBinary = text.hasPrefix("Binary files ") || text.contains("\nBinary files ")
        let isTooLarge = diff.tooLarge == true || (diff.collapsed == true && text.isEmpty)
        let counts = (isBinary || text.isEmpty) ? nil : CodeUnifiedDiffParser.lineCounts(text)
        return CodeFileChange(
            path: kind == .deleted ? (diff.oldPath ?? diff.newPath) : diff.newPath,
            previousPath: kind == .renamed ? diff.oldPath : nil,
            kind: kind,
            additions: isTooLarge ? nil : (counts?.additions ?? 0),
            deletions: isTooLarge ? nil : (counts?.deletions ?? 0),
            patch: (isBinary || text.isEmpty) ? nil : text,
            isBinary: isBinary,
            isTooLarge: isTooLarge
        )
    }
}

// MARK: - Wire types

struct GitLabBranch: Decodable {
    struct Commit: Decodable {
        let id: String?
        let title: String?
        let authorName: String?
        let authorEmail: String?
        let authoredDate: String?
        let committedDate: String?

        enum CodingKeys: String, CodingKey {
            case id, title
            case authorName = "author_name"
            case authorEmail = "author_email"
            case authoredDate = "authored_date"
            case committedDate = "committed_date"
        }
    }

    let name: String
    let protected: Bool?
    let `default`: Bool?
    let commit: Commit?
    let webURL: String?

    enum CodingKeys: String, CodingKey {
        case name, protected, `default`, commit
        case webURL = "web_url"
    }
}

struct GitLabCommitDetail: Decodable {
    let id: String
    let title: String?
    let message: String?
    let authorName: String?
    let authorEmail: String?
    let authoredDate: String?
    let committedDate: String?
    let parentIds: [String]?
    let webURL: String?

    enum CodingKeys: String, CodingKey {
        case id, title, message
        case authorName = "author_name"
        case authorEmail = "author_email"
        case authoredDate = "authored_date"
        case committedDate = "committed_date"
        case parentIds = "parent_ids"
        case webURL = "web_url"
    }
}

/// One file of `/repository/commits/:sha/diff`.
struct GitLabDiff: Decodable {
    let oldPath: String?
    let newPath: String
    let newFile: Bool?
    let renamedFile: Bool?
    let deletedFile: Bool?
    /// The hunks, without `---` / `+++` headers.
    let diff: String?
    let tooLarge: Bool?
    let collapsed: Bool?

    enum CodingKeys: String, CodingKey {
        case diff, collapsed
        case oldPath = "old_path"
        case newPath = "new_path"
        case newFile = "new_file"
        case renamedFile = "renamed_file"
        case deletedFile = "deleted_file"
        case tooLarge = "too_large"
    }
}
