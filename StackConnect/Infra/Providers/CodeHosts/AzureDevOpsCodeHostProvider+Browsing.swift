import Foundation

/// Azure DevOps REST 7.1 browsing (plan `code-navigation.md`, API table):
/// branches (`refs?filter=heads/` + `stats/branches`), commits of a branch
/// (`commits?searchCriteria.itemVersion.version=`, `$skip` paging), a
/// commit (`commits/{id}`) and its changes (`commits/{id}/changes`), builds
/// (`build/builds`, filters `branchName`, `requestedFor`, `statusFilter` /
/// `resultFilter`, continuation token paging), tags (`refs?filter=tags/`).
/// A tag is told apart: `versionType=tag`, `branchName=refs/tags/<tag>`. Azure DevOps serves no patch:
/// a file's diff is computed on device from its contents before and after
/// the commit (`CodeLineDiff`).
extension AzureDevOpsCodeHostProvider: CodeHostBrowsing {

    func branches(in repository: CodeRepository) async throws -> [CodeBranch] {
        let repositoryPath = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)"
        var refs: [AzureRef] = []
        var continuation: String?
        var pages = 0
        repeat {
            var query = [("filter", "heads/"), ("$top", "100"), ("api-version", Self.apiVersion)]
            if let continuation { query.append(("continuationToken", continuation)) }
            let (data, response) = try await client.get(try url(repositoryPath + "/refs", query: query))
            try Self.requireJSON(data, response: response)
            refs += try CodeHostHTTPClient.decode(AzureList<AzureRef>.self, from: data).value
            continuation = response.value(forHTTPHeaderField: "x-ms-continuationtoken")
            pages += 1
        } while continuation != nil && pages < CodeHostBrowsingLimits.branchPages

        // Tip commits and ahead / behind the default branch, best effort.
        let stats = (try? await client.get(AzureList<CodeHostLossy<AzureBranchStats>>.self, from: try url(repositoryPath + "/stats/branches", query: [
            ("api-version", Self.apiVersion)
        ])).0.value.compactMap(\.value)) ?? []
        let statsByName = Dictionary(stats.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let web = CodeHostWebURL.sanitized(repository.webURL)

        let branches = refs.map { ref -> CodeBranch in
            let name = ref.name.removingPrefix("refs/heads/")
            let stat = statsByName[name]
            return CodeBranch(
                name: name,
                commitSHA: stat?.commit?.commitId ?? ref.objectId,
                isDefault: name == repository.defaultBranch || stat?.isBaseVersion == true,
                isProtected: ref.isLocked ?? false,
                lastCommitAuthor: stat?.commit?.author?.name,
                lastCommitAuthorLogin: stat?.commit?.author?.email,
                lastCommitDate: CodeHostDate.parse(stat?.commit?.author?.date),
                lastCommitTitle: stat?.commit?.comment?.firstLine,
                aheadCount: stat?.aheadCount,
                behindCount: stat?.behindCount,
                webURL: web.flatMap { URL(string: "\($0.absoluteString)?version=GB\(CodeHostHTTPClient.segment(name))") }
            )
        }
        return CodeBranch.sorted(branches)
    }

    /// `refs?filter=tags/&peelTags=true` (an annotated tag's commit is its
    /// `peeledObjectId`), then the commit of the first `tagDetails` tags
    /// (highest versions first) for their title, author and date; the others
    /// come without. Releases aren't a thing here (`hasRelease` stays `nil`).
    func tagList(in repository: CodeRepository) async throws -> [CodeTag] {
        let repositoryPath = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)"
        var refs: [AzureRef] = []
        var continuation: String?
        var pages = 0
        repeat {
            var query = [("filter", "tags/"), ("peelTags", "true"), ("$top", "100"), ("api-version", Self.apiVersion)]
            if let continuation { query.append(("continuationToken", continuation)) }
            let (data, response) = try await client.get(try url(repositoryPath + "/refs", query: query))
            try Self.requireJSON(data, response: response)
            refs += try CodeHostHTTPClient.decode(AzureList<AzureRef>.self, from: data).value
            continuation = response.value(forHTTPHeaderField: "x-ms-continuationtoken").flatMap { $0.isEmpty ? nil : $0 }
            pages += 1
        } while continuation != nil && pages < CodeHostBrowsingLimits.tagPages

        let web = CodeHostWebURL.sanitized(repository.webURL)
        var tags = CodeTag.sorted(refs.map { ref in
            let name = ref.name.removingPrefix("refs/tags/")
            return CodeTag(name: name, commitSHA: ref.peeledObjectId ?? ref.objectId,
                           webURL: web.flatMap { URL(string: "\($0.absoluteString)?version=GT\(CodeHostHTTPClient.segment(name))") })
        })
        let picked = tags.prefix(CodeHostBrowsingLimits.tagDetails)
        let commits = await withTaskGroup(of: (String, AzureCommitDetail?).self) { group in
            for tag in picked {
                guard let sha = tag.commitSHA else { continue }
                group.addTask {
                    let commitURL = try? self.url(repositoryPath + "/commits/\(CodeHostHTTPClient.segment(sha))",
                                                  query: [("api-version", Self.apiVersion)])
                    guard let commitURL else { return (tag.name, nil) }
                    return (tag.name, try? await self.client.get(AzureCommitDetail.self, from: commitURL).0)
                }
            }
            var commits: [String: AzureCommitDetail] = [:]
            for await (name, commit) in group {
                if let commit { commits[name] = commit }
            }
            return commits
        }
        for index in tags.indices {
            guard let commit = commits[tags[index].name] else { continue }
            tags[index].commitTitle = commit.comment?.firstLine
            tags[index].commitAuthor = commit.author?.name
            tags[index].date = CodeHostDate.parse(commit.author?.date)
        }
        return CodeTag.sorted(tags)
    }

    func commits(in repository: CodeRepository, branch: String, cursor: String?) async throws -> CodePage<CodeCommit> {
        try await commits(in: repository, ref: .branch(branch), cursor: cursor)
    }

    /// `versionType` `branch` or `tag`.
    func commits(in repository: CodeRepository, ref: CodeRef, cursor: String?) async throws -> CodePage<CodeCommit> {
        let skip = max(0, cursor.flatMap { Int($0) } ?? 0)
        let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/commits"
        let (list, _) = try await client.get(AzureList<AzureCommit>.self, from: try url(path, query: [
            ("searchCriteria.itemVersion.version", ref.name),
            ("searchCriteria.itemVersion.versionType", ref.isTag ? "tag" : "branch"),
            ("searchCriteria.$top", String(CodeBrowsingPaging.pageSize)),
            ("searchCriteria.$skip", String(skip)),
            ("api-version", Self.apiVersion)
        ]))
        let hasNext = list.value.count >= CodeBrowsingPaging.pageSize
        return CodePage(items: list.value.map(Self.map), nextCursor: hasNext ? String(skip + list.value.count) : nil)
    }

    /// The commit, then its changed files (folders left out, at most
    /// `changedFiles`), without line counts.
    func commitDetail(sha: String, in repository: CodeRepository) async throws -> CodeCommitDetail {
        let path = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)/commits/\(CodeHostHTTPClient.segment(sha))"
        let (commitData, commitResponse) = try await client.get(try url(path, query: [("api-version", Self.apiVersion)]))
        try Self.requireJSON(commitData, response: commitResponse)
        let commit = try CodeHostHTTPClient.decode(AzureCommitDetail.self, from: commitData)
        let (changesData, changesResponse) = try await client.get(try url(path + "/changes", query: [
            ("top", String(CodeHostBrowsingLimits.changedFiles)),
            ("api-version", Self.apiVersion)
        ]))
        try Self.requireJSON(changesData, response: changesResponse)
        let changes = try CodeHostHTTPClient.decode(AzureCommitChanges.self, from: changesData).changes ?? []
        return Self.map(commit, changes: changes)
    }

    /// The file's contents at the commit and at its first parent (by blob
    /// when the change names it, else by path), diffed on device; over
    /// `CodeLineDiff.maxBytes` it isn't downloaded.
    func fileDiff(of file: CodeFileChange, in commit: CodeCommitDetail, repository: CodeRepository) async throws -> CodeDiff {
        if file.isBinary { return .binary }
        let new: AzureContent
        if file.kind == .deleted {
            new = .missing
        } else {
            new = try await content(objectId: file.objectId, path: file.path, version: commit.sha, in: repository)
        }
        if case .tooLarge = new { return .tooLarge }
        let old: AzureContent
        if file.kind == .added {
            old = .missing
        } else if let previousObjectId = file.previousObjectId {
            old = try await content(objectId: previousObjectId, path: file.previousPath ?? file.path, version: nil, in: repository)
        } else if let parent = commit.parentSHAs.first {
            old = try await content(objectId: nil, path: file.previousPath ?? file.path, version: parent, in: repository)
        } else {
            old = .missing
        }
        switch (old, new) {
        case (.tooLarge, _), (_, .tooLarge):
            return .tooLarge
        default:
            return CodeLineDiff.diff(old: old.data, new: new.data)
        }
    }

    enum AzureContent {
        case data(Data)
        case missing
        case tooLarge

        var data: Data? {
            if case .data(let data) = self { return data }
            return nil
        }
    }

    /// A blob's bytes (its size read first, so a large one isn't
    /// downloaded), else the item at `path` in `version`; a 404 is a file
    /// that isn't there.
    private func content(objectId: String?, path: String, version: String?, in repository: CodeRepository) async throws -> AzureContent {
        let repositoryPath = projectPath(repository) + "/_apis/git/repositories/\(repository.externalId)"
        do {
            if let objectId {
                let blobPath = repositoryPath + "/blobs/\(CodeHostHTTPClient.segment(objectId))"
                let (metaData, metaResponse) = try await client.get(try url(blobPath, query: [("api-version", Self.apiVersion)]))
                try Self.requireJSON(metaData, response: metaResponse)
                if let size = (try? CodeHostHTTPClient.decode(AzureBlob.self, from: metaData))?.size, size > CodeLineDiff.maxBytes {
                    return .tooLarge
                }
                let (data, response) = try await client.get(try url(blobPath, query: [("$format", "octetstream"), ("api-version", Self.apiVersion)]))
                try Self.requireJSON(data, response: response)
                return data.count > CodeLineDiff.maxBytes ? .tooLarge : .data(data)
            }
            guard let version else { return .missing }
            let (data, response) = try await client.get(try url(repositoryPath + "/items", query: [
                ("path", path.hasPrefix("/") ? path : "/" + path),
                ("versionDescriptor.version", version),
                ("versionDescriptor.versionType", "commit"),
                ("$format", "octetStream"),
                ("api-version", Self.apiVersion)
            ]))
            try Self.requireJSON(data, response: response)
            return data.count > CodeLineDiff.maxBytes ? .tooLarge : .data(data)
        } catch CodeHostError.notFound {
            return .missing
        }
    }

    /// `requestedFor` takes the token owner's identity id; without one,
    /// "Mine" is narrowed here by display name.
    func pipelineRuns(in repository: CodeRepository, filter: CodeRunFilter, cursor: String?) async throws -> CodePage<CodePipelineRun> {
        var query = [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("queryOrder", "queueTimeDescending"),
            ("$top", String(filter.commitSHA == nil ? CodeBrowsingPaging.pageSize : Self.commitRunsPageSize)),
            ("api-version", Self.apiVersion)
        ]
        if let ref = filter.ref { query.append(("branchName", ref.fullName)) }
        if let id = filter.requestedBy?.id { query.append(("requestedFor", id)) }
        switch filter.status {
        case .failed?:     query.append(("resultFilter", "failed"))
        case .inProgress?: query.append(("statusFilter", "inProgress,notStarted"))
        case nil:          break
        }
        let path = projectPath(repository) + "/_apis/build/builds"
        var runs: [CodePipelineRun] = []
        var next = cursor.flatMap { $0.isEmpty ? nil : $0 }
        var pages = 0
        // The builds API can't filter by commit: the runs of a commit are
        // picked on device, reading a few larger pages until some match.
        repeat {
            let pageQuery = query + (next.map { [("continuationToken", $0)] } ?? [])
            let (data, response) = try await client.get(try url(path, query: pageQuery))
            try Self.requireJSON(data, response: response)
            runs += try CodeHostHTTPClient.decode(AzureList<AzureBuild>.self, from: data).value.map(Self.map)
            next = response.value(forHTTPHeaderField: "x-ms-continuationtoken").flatMap { $0.isEmpty ? nil : $0 }
            pages += 1
            if let sha = filter.commitSHA { runs = runs.filter { CodeRunFilter.isRun($0, of: sha) } }
        } while filter.commitSHA != nil && runs.isEmpty && next != nil && pages < Self.commitRunsPages
        if let user = filter.requestedBy, user.id == nil {
            runs = runs.filter { CodeRunFilter.isTriggered($0, by: user) }
        }
        return CodePage(items: runs, nextCursor: next)
    }

    /// With a commit filter: builds per page, and pages read at most before
    /// answering an empty page (the list can still load more).
    static let commitRunsPageSize = 100
    static let commitRunsPages = 3

    /// The latest 100 builds of `branch` (of the repository without one).
    func commitStatuses(for shas: [String], branch: String?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        try await commitStatuses(for: shas, ref: branch.map(CodeRef.branch), in: repository)
    }

    /// The latest 100 builds of `ref` (`refs/heads/` or `refs/tags/`).
    func commitStatuses(for shas: [String], ref: CodeRef?, in repository: CodeRepository) async throws -> [String: CodePipelineStatus] {
        guard !shas.isEmpty else { return [:] }
        var query = [
            ("repositoryId", repository.externalId),
            ("repositoryType", "TfsGit"),
            ("queryOrder", "queueTimeDescending"),
            ("$top", "100"),
            ("api-version", Self.apiVersion)
        ]
        if let ref { query.append(("branchName", ref.fullName)) }
        let (builds, _) = try await client.get(AzureList<AzureBuild>.self, from: try url(projectPath(repository) + "/_apis/build/builds", query: query))
        return CodePipelineStatus.perCommit(builds.value.map(Self.map), shas: shas)
    }

    // MARK: - Mapping

    static func map(_ commit: AzureCommitDetail, changes: [AzureChange]) -> CodeCommitDetail {
        let message = commit.comment ?? ""
        return CodeCommitDetail(
            commit: CodeCommit(
                sha: commit.commitId,
                title: message.firstLine,
                author: commit.author?.name,
                date: CodeHostDate.parse(commit.author?.date),
                webURL: CodeHostWebURL.parse(commit.remoteUrl)
            ),
            message: message.trimmingCharacters(in: .whitespacesAndNewlines),
            authorLogin: nil,
            authorEmail: commit.author?.email,
            parentSHAs: commit.parents ?? [],
            files: changes.compactMap(Self.map),
            filesTruncated: changes.count >= CodeHostBrowsingLimits.changedFiles
        )
    }

    /// A blob change ("add", "edit", "delete", "rename", "edit, rename"…);
    /// folders are left out.
    static func map(_ change: AzureChange) -> CodeFileChange? {
        guard let item = change.item, let rawPath = item.path, item.isFolder != true,
              item.gitObjectType == nil || item.gitObjectType == "blob" else { return nil }
        let type = (change.changeType ?? "").lowercased()
        let kind: CodeFileChangeKind
        if type.contains("rename") {
            kind = .renamed
        } else if type.contains("add") {
            kind = .added
        } else if type.contains("delete") {
            kind = .deleted
        } else {
            kind = .modified
        }
        func clean(_ path: String?) -> String? {
            guard let path, !path.isEmpty else { return nil }
            return path.hasPrefix("/") ? String(path.dropFirst()) : path
        }
        return CodeFileChange(
            path: clean(rawPath) ?? rawPath,
            previousPath: kind == .renamed ? clean(change.sourceServerItem ?? change.originalPath) : nil,
            kind: kind,
            additions: nil,
            deletions: nil,
            patch: nil,
            objectId: kind == .deleted ? nil : item.objectId,
            previousObjectId: kind == .added ? nil : (kind == .deleted ? (item.originalObjectId ?? item.objectId) : item.originalObjectId)
        )
    }
}

// MARK: - Wire types

struct AzureBranchStats: Decodable {
    struct Commit: Decodable {
        struct Person: Decodable {
            let name: String?
            let email: String?
            let date: String?
        }
        let commitId: String?
        let author: Person?
        let comment: String?
    }

    let name: String
    let aheadCount: Int?
    let behindCount: Int?
    let isBaseVersion: Bool?
    let commit: Commit?
}

struct AzureCommitDetail: Decodable {
    struct Person: Decodable {
        let name: String?
        let email: String?
        let date: String?
    }
    let commitId: String
    let comment: String?
    let parents: [String]?
    let author: Person?
    let remoteUrl: String?
}

struct AzureCommitChanges: Decodable {
    let changes: [AzureChange]?
}

struct AzureChange: Decodable {
    struct Item: Decodable {
        let objectId: String?
        let originalObjectId: String?
        let gitObjectType: String?
        let path: String?
        let isFolder: Bool?
    }
    let item: Item?
    let changeType: String?
    let sourceServerItem: String?
    let originalPath: String?
}

struct AzureBlob: Decodable {
    let objectId: String?
    let size: Int?
}
