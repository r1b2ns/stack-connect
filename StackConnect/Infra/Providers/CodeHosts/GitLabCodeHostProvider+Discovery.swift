import Foundation

/// GitLab REST v4 discovery (plan `code-repositories-and-feed.md`, API
/// table): a project's extras (`/projects/:id?license=true`,
/// `/notification_settings`), README (`/repository/files/README.md/raw`),
/// starred projects (`/projects?starred=true`), watched projects (no list:
/// the notification level of each known project), search
/// (`/projects?search=`), releases (`/releases`) and contributors
/// (`/repository/contributors`).
extension GitLabCodeHostProvider: CodeRepositoryInsightsReading, CodeReadmeReading, CodeRepositoryStarring,
                                  CodeRepositoryWatching, CodeRepositorySearching, CodeReleaseReading,
                                  CodeContributorReading {

    // MARK: - Extras

    /// Stars, forks, license, the parent of a fork, and whether the
    /// notification level is `watch` (best effort). GitLab can't say
    /// whether the user starred it (`isStarred` stays `nil`: the Starred
    /// list tells).
    func repositoryExtras(of repository: CodeRepository) async throws -> CodeRepositoryExtras {
        let base = "/projects/\(repository.externalId)"
        async let level = notificationLevel(of: repository)
        let (stats, _) = try await client.get(GitLabProjectStats.self, from: try url(base, query: [("license", "true")]))
        var extras = stats.extras
        if let level = await level { extras.isWatching = level == "watch" }
        return extras
    }

    /// The project's notification level ("watch", "participating",
    /// "global"…), `nil` when unreadable.
    func notificationLevel(of repository: CodeRepository) async -> String? {
        guard let settingsURL = try? url("/projects/\(repository.externalId)/notification_settings"),
              let (settings, _) = try? await client.get(GitLabNotificationSettings.self, from: settingsURL) else { return nil }
        return settings.level
    }

    // MARK: - README

    func readme(of repository: CodeRepository, ref: String?) async throws -> CodeReadme? {
        let resolvedRef = ref ?? repository.defaultBranch ?? "HEAD"
        let path = "README.md"
        do {
            let (data, _) = try await client.get(try url(
                "/projects/\(repository.externalId)/repository/files/\(CodeHostHTTPClient.segment(path))/raw",
                query: [("ref", resolvedRef)]
            ))
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            let web = CodeHostWebURL.sanitized(repository.webURL)?.appendingPathComponent("-/blob/\(resolvedRef)/\(path)")
            return CodeReadme(path: path, text: text, webURL: web)
        } catch CodeHostError.notFound {
            return nil
        }
    }

    // MARK: - Starred / watched

    func starredRepositories() async throws -> [CodeDiscoveredRepository] {
        var limited = client
        limited.maxPages = CodeDiscoveryLimits.listPages
        let starredURL = try url("/projects", query: [
            ("starred", "true"), ("order_by", "last_activity_at"), ("sort", "desc"), ("per_page", "100")
        ])
        return try await Self.allPages([GitLabDiscoveredProject].self, from: starredURL, client: limited).map { project in
            var discovered = project.discovered
            discovered.extras.isStarred = true
            return discovered
        }
    }

    /// No list endpoint: the first `watchedLookups` of `known`, kept when
    /// their notification level is `watch`, in `known`'s order.
    func watchedRepositories(among known: [CodeRepository]) async throws -> [CodeDiscoveredRepository] {
        let candidates = Array(known.filter { $0.host == .gitlab }.prefix(CodeDiscoveryLimits.watchedLookups))
        let watched = await withTaskGroup(of: (String, Bool).self) { group in
            for repository in candidates {
                group.addTask { (repository.id, await self.notificationLevel(of: repository) == "watch") }
            }
            var watched: Set<String> = []
            for await (id, isWatched) in group where isWatched { watched.insert(id) }
            return watched
        }
        return candidates.filter { watched.contains($0.id) }.map {
            CodeDiscoveredRepository(repository: $0, extras: CodeRepositoryExtras(isWatching: true))
        }
    }

    // MARK: - Search

    /// `/projects?search=` with `order_by` `similarity` (best match),
    /// `star_count` or `last_activity_at`; `page` as the cursor.
    func searchRepositories(_ query: String, sort: CodeRepositorySearchSort, cursor: String?) async throws -> CodePage<CodeDiscoveredRepository> {
        let page = GitHubCodeHostProvider.page(cursor)
        let order: String
        switch sort {
        case .bestMatch:       order = "similarity"
        case .mostStars:       order = "star_count"
        case .recentlyUpdated: order = "last_activity_at"
        }
        let (projects, response) = try await client.get([GitLabDiscoveredProject].self, from: try url("/projects", query: [
            ("search", query), ("order_by", order), ("sort", "desc"),
            ("per_page", String(CodeDiscoveryLimits.pageSize)), ("page", String(page))
        ]))
        return CodePage(items: projects.map(\.discovered), nextCursor: Self.hasNextPage(response) ? String(page + 1) : nil)
    }

    // MARK: - Releases

    func releases(in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeRelease> {
        let page = GitHubCodeHostProvider.page(cursor)
        let (releases, response) = try await client.get([GitLabRelease].self, from: try url(
            "/projects/\(repository.externalId)/releases",
            query: [("order_by", "released_at"), ("sort", "desc"),
                    ("per_page", String(CodeDiscoveryLimits.pageSize)), ("page", String(page))]
        ))
        var mapped = releases.map(Self.map)
        if page == 1 { mapped = CodeRelease.markingLatest(mapped) }
        return CodePage(items: mapped, nextCursor: Self.hasNextPage(response) ? String(page + 1) : nil)
    }

    func release(tag: String, in repository: CodeRepository) async throws -> CodeRelease? {
        do {
            let (release, _) = try await client.get(GitLabRelease.self, from: try url(
                "/projects/\(repository.externalId)/releases/\(CodeHostHTTPClient.segment(tag))"
            ))
            return Self.map(release)
        } catch CodeHostError.notFound {
            return nil
        }
    }

    /// A release with its links and source archives as assets. An upcoming
    /// release (`released_at` in the future) is a prerelease.
    static func map(_ release: GitLabRelease) -> CodeRelease {
        let links = (release.assets?.links ?? []).map { link in
            CodeReleaseAsset(id: link.id.map(String.init) ?? link.name, name: link.name,
                             downloadURL: CodeHostWebURL.parse(link.directAssetURL ?? link.url))
        }
        let sources = (release.assets?.sources ?? []).compactMap { source -> CodeReleaseAsset? in
            guard let format = source.format else { return nil }
            return CodeReleaseAsset(id: "source.\(format)", name: format, downloadURL: CodeHostWebURL.parse(source.url), isSourceArchive: true)
        }
        return CodeRelease(
            id: release.tagName,
            tagName: release.tagName,
            name: release.name.flatMap { $0.isEmpty || $0 == release.tagName ? nil : $0 },
            body: release.description,
            author: release.author?.username,
            publishedAt: CodeHostDate.parse(release.releasedAt) ?? CodeHostDate.parse(release.createdAt),
            isPrerelease: release.upcomingRelease ?? false,
            isDraft: false,
            commitSHA: release.commit?.id,
            assets: links + sources,
            webURL: CodeHostWebURL.parse(release.links?.selfURL)
        )
    }

    // MARK: - Contributors

    func contributors(in repository: CodeRepository) async throws -> [CodeContributor] {
        let (contributors, _) = try await client.get([GitLabContributor].self, from: try url(
            "/projects/\(repository.externalId)/repository/contributors",
            query: [("order_by", "commits"), ("sort", "desc"), ("per_page", String(CodeDiscoveryLimits.pageSize))]
        ))
        return contributors.map { CodeContributor(login: $0.name, displayName: nil, contributions: $0.commits ?? 0) }
            .sorted { $0.contributions > $1.contributions }
    }
}

// MARK: - Wire types

struct GitLabProjectStats: Decodable {
    struct License: Decodable {
        let key: String?
        let name: String?
        let nickname: String?
    }
    /// `forked_from_project` is a full project: read whole when it
    /// decodes, else only its path (the home then reads it on tap).
    struct Parent: Decodable {
        let pathWithNamespace: String?
        let project: GitLabProject?

        enum CodingKeys: String, CodingKey {
            case pathWithNamespace = "path_with_namespace"
        }

        init(from decoder: Decoder) throws {
            pathWithNamespace = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .pathWithNamespace)
            project = try? GitLabProject(from: decoder)
        }
    }

    let starCount: Int?
    let forksCount: Int?
    let openIssuesCount: Int?
    let license: License?
    let forkedFromProject: Parent?

    enum CodingKeys: String, CodingKey {
        case license
        case starCount = "star_count"
        case forksCount = "forks_count"
        case openIssuesCount = "open_issues_count"
        case forkedFromProject = "forked_from_project"
    }

    var extras: CodeRepositoryExtras {
        CodeRepositoryExtras(
            stars: starCount,
            forks: forksCount,
            license: license?.nickname ?? license?.name ?? license?.key?.uppercased(),
            openIssues: openIssuesCount,
            forkedFrom: forkedFromProject?.pathWithNamespace,
            parent: forkedFromProject?.project.map { GitLabCodeHostProvider.map($0) }
        )
    }
}

/// A project of a list, read as both the project and its counts.
struct GitLabDiscoveredProject: Decodable {
    let project: GitLabProject
    let stats: GitLabProjectStats

    init(from decoder: Decoder) throws {
        project = try GitLabProject(from: decoder)
        stats = try GitLabProjectStats(from: decoder)
    }

    var discovered: CodeDiscoveredRepository {
        CodeDiscoveredRepository(repository: GitLabCodeHostProvider.map(project), extras: stats.extras)
    }
}

struct GitLabNotificationSettings: Decodable {
    let level: String?
}

struct GitLabRelease: Decodable {
    struct Author: Decodable { let username: String? }
    struct Commit: Decodable { let id: String? }
    struct Assets: Decodable {
        struct Link: Decodable {
            let id: Int?
            let name: String
            let url: String?
            let directAssetURL: String?

            enum CodingKeys: String, CodingKey {
                case id, name, url
                case directAssetURL = "direct_asset_url"
            }
        }
        struct Source: Decodable {
            let format: String?
            let url: String?
        }
        let links: [Link]?
        let sources: [Source]?
    }
    struct Links: Decodable {
        let selfURL: String?

        enum CodingKeys: String, CodingKey {
            case selfURL = "self"
        }
    }

    let tagName: String
    let name: String?
    let description: String?
    let createdAt: String?
    let releasedAt: String?
    let upcomingRelease: Bool?
    let author: Author?
    let commit: Commit?
    let assets: Assets?
    let links: Links?

    enum CodingKeys: String, CodingKey {
        case name, description, author, commit, assets
        case tagName = "tag_name"
        case createdAt = "created_at"
        case releasedAt = "released_at"
        case upcomingRelease = "upcoming_release"
        case links = "_links"
    }
}

struct GitLabContributor: Decodable {
    let name: String
    let email: String?
    let commits: Int?
}
