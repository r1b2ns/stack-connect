import Foundation

/// GitHub REST v3 discovery (plan `code-repositories-and-feed.md`, API
/// table): the repository's extras (`/repos/{r}`, `/user/starred/{r}`,
/// `/repos/{r}/subscription`), README (`/repos/{r}/readme`), the starred
/// (`/user/starred`) and watched (`/user/subscriptions`) lists, search
/// (`/search/repositories`, 30 requests a minute, 1000 results at most),
/// releases (`/repos/{r}/releases`) and contributors
/// (`/repos/{r}/contributors`).
extension GitHubCodeHostProvider: CodeRepositoryInsightsReading, CodeReadmeReading, CodeRepositoryStarring,
                                  CodeRepositoryWatching, CodeRepositorySearching, CodeReleaseReading,
                                  CodeContributorReading {

    // MARK: - Extras

    /// `/repos/{r}` for the counts, plus whether the user stars (204 / 404)
    /// and watches (200 / 404) it, best effort.
    func repositoryExtras(of repository: CodeRepository) async throws -> CodeRepositoryExtras {
        let path = "/repos/\(repository.fullPath)"
        let starredURL = try url("/user/starred/\(repository.fullPath)")
        let subscriptionURL = try url("\(path)/subscription")
        async let starred = membership(starredURL)
        async let watching = subscription(subscriptionURL)
        let (stats, _) = try await client.get(GitHubRepositoryStats.self, from: try url(path))
        var extras = stats.extras
        extras.isStarred = await starred
        extras.isWatching = await watching
        return extras
    }

    /// 204 → `true`, 404 → `false`, anything else → `nil`.
    private func membership(_ url: URL) async -> Bool? {
        do {
            _ = try await client.get(url)
            return true
        } catch CodeHostError.notFound {
            return false
        } catch {
            return nil
        }
    }

    /// `subscribed` of the subscription; 404 is "not watching".
    private func subscription(_ url: URL) async -> Bool? {
        do {
            let (answer, _) = try await client.get(GitHubSubscription.self, from: url)
            return answer.subscribed ?? true
        } catch CodeHostError.notFound {
            return false
        } catch {
            return nil
        }
    }

    // MARK: - README

    func readme(of repository: CodeRepository, ref: String?) async throws -> CodeReadme? {
        var query: [(String, String)] = []
        if let ref { query.append(("ref", ref)) }
        do {
            let (file, _) = try await client.get(GitHubReadmeFile.self, from: try url("/repos/\(repository.fullPath)/readme", query: query))
            guard let text = file.decodedText else { return nil }
            return CodeReadme(path: file.path ?? "README.md", text: text, webURL: CodeHostWebURL.parse(file.htmlURL))
        } catch CodeHostError.notFound {
            return nil
        }
    }

    // MARK: - Starred / watched

    func starredRepositories() async throws -> [CodeDiscoveredRepository] {
        try await listedRepositories("/user/starred")
    }

    func watchedRepositories(among known: [CodeRepository]) async throws -> [CodeDiscoveredRepository] {
        try await listedRepositories("/user/subscriptions")
    }

    private func listedRepositories(_ path: String) async throws -> [CodeDiscoveredRepository] {
        var limited = client
        limited.maxPages = CodeDiscoveryLimits.listPages
        return try await limited.getAllPages([GitHubDiscoveredRepository].self, from: try url(path, query: [("per_page", "100")]))
            .map(\.discovered)
    }

    // MARK: - Search

    /// `sort=stars` / `updated` (best match: no sort), `page` as the cursor.
    func searchRepositories(_ query: String, sort: CodeRepositorySearchSort, cursor: String?) async throws -> CodePage<CodeDiscoveredRepository> {
        let page = Self.page(cursor)
        var items = [("q", query), ("per_page", String(CodeDiscoveryLimits.pageSize)), ("page", String(page))]
        switch sort {
        case .bestMatch:       break
        case .mostStars:       items += [("sort", "stars"), ("order", "desc")]
        case .recentlyUpdated: items += [("sort", "updated"), ("order", "desc")]
        }
        let (answer, response) = try await client.get(GitHubSearchResults.self, from: try url("/search/repositories", query: items))
        let hasNext = CodeHostHTTPClient.nextPageURL(response) != nil
        return CodePage(items: answer.items.map(\.discovered), nextCursor: hasNext ? String(page + 1) : nil)
    }

    // MARK: - Releases

    func releases(in repository: CodeRepository, cursor: String?) async throws -> CodePage<CodeRelease> {
        let page = Self.page(cursor)
        let (releases, response) = try await client.get([GitHubReleaseDetail].self, from: try url(
            "/repos/\(repository.fullPath)/releases",
            query: [("per_page", String(CodeDiscoveryLimits.pageSize)), ("page", String(page))]
        ))
        let hasNext = CodeHostHTTPClient.nextPageURL(response) != nil
        var mapped = releases.map(Self.map)
        // Only the first page holds the newest release.
        if page == 1 { mapped = CodeRelease.markingLatest(mapped) }
        return CodePage(items: mapped, nextCursor: hasNext ? String(page + 1) : nil)
    }

    func release(tag: String, in repository: CodeRepository) async throws -> CodeRelease? {
        do {
            let (release, _) = try await client.get(GitHubReleaseDetail.self, from: try url(
                "/repos/\(repository.fullPath)/releases/tags/\(CodeHostHTTPClient.segment(tag))"
            ))
            return Self.map(release)
        } catch CodeHostError.notFound {
            return nil
        }
    }

    static func map(_ release: GitHubReleaseDetail) -> CodeRelease {
        CodeRelease(
            id: String(release.id),
            tagName: release.tagName,
            name: release.name.flatMap { $0.isEmpty ? nil : $0 },
            body: release.body,
            author: release.author?.login,
            publishedAt: CodeHostDate.parse(release.publishedAt) ?? CodeHostDate.parse(release.createdAt),
            isPrerelease: release.prerelease ?? false,
            isDraft: release.draft ?? false,
            commitSHA: nil,
            assets: (release.assets ?? []).map { asset in
                CodeReleaseAsset(id: String(asset.id), name: asset.name, size: asset.size, downloadCount: asset.downloadCount,
                                 downloadURL: CodeHostWebURL.parse(asset.browserDownloadURL))
            } + [
                CodeHostWebURL.parse(release.zipballURL).map {
                    CodeReleaseAsset(id: "source.zip", name: "zip", downloadURL: $0, isSourceArchive: true)
                },
                CodeHostWebURL.parse(release.tarballURL).map {
                    CodeReleaseAsset(id: "source.tar.gz", name: "tar.gz", downloadURL: $0, isSourceArchive: true)
                }
            ].compactMap { $0 },
            webURL: CodeHostWebURL.parse(release.htmlURL)
        )
    }

    // MARK: - Contributors

    func contributors(in repository: CodeRepository) async throws -> [CodeContributor] {
        let (contributors, _) = try await client.get([GitHubContributor].self, from: try url(
            "/repos/\(repository.fullPath)/contributors",
            query: [("per_page", String(CodeDiscoveryLimits.pageSize))]
        ))
        return contributors.compactMap { contributor in
            guard let login = contributor.login else { return nil }
            return CodeContributor(login: login, displayName: nil, contributions: contributor.contributions ?? 0,
                                   avatarURL: CodeHostWebURL.parse(contributor.avatarURL),
                                   webURL: CodeHostWebURL.parse(contributor.htmlURL))
        }
    }
}

// MARK: - Wire types

/// The counts of `/repos/{r}` (and of each repository in a list).
struct GitHubRepositoryStats: Decodable {
    struct License: Decodable {
        let spdxId: String?
        let name: String?

        enum CodingKeys: String, CodingKey {
            case name
            case spdxId = "spdx_id"
        }
    }
    /// `parent` is a full repository: read whole when it decodes, else
    /// only its name (the home then reads it on tap).
    struct Parent: Decodable {
        let fullName: String?
        let repository: GitHubRepository?

        enum CodingKeys: String, CodingKey {
            case fullName = "full_name"
        }

        init(from decoder: Decoder) throws {
            fullName = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .fullName)
            repository = try? GitHubRepository(from: decoder)
        }
    }

    let stargazersCount: Int?
    let forksCount: Int?
    let subscribersCount: Int?
    let openIssuesCount: Int?
    let language: String?
    let homepage: String?
    let license: License?
    let parent: Parent?

    enum CodingKeys: String, CodingKey {
        case language, homepage, license, parent
        case stargazersCount = "stargazers_count"
        case forksCount = "forks_count"
        case subscribersCount = "subscribers_count"
        case openIssuesCount = "open_issues_count"
    }

    var extras: CodeRepositoryExtras {
        // "NOASSERTION" is GitHub's "a license we can't name".
        let spdx = license?.spdxId.flatMap { $0 == "NOASSERTION" || $0.isEmpty ? nil : $0 }
        return CodeRepositoryExtras(
            stars: stargazersCount,
            forks: forksCount,
            watchers: subscribersCount,
            license: spdx ?? license?.name,
            website: CodeHostWebURL.parse(homepage),
            language: language,
            openIssues: openIssuesCount,
            forkedFrom: parent?.fullName,
            parent: parent?.repository.map { GitHubCodeHostProvider.map($0) }
        )
    }
}

/// A repository of a list, read as both the repository and its counts.
struct GitHubDiscoveredRepository: Decodable {
    let repository: GitHubRepository
    let stats: GitHubRepositoryStats

    init(from decoder: Decoder) throws {
        repository = try GitHubRepository(from: decoder)
        stats = try GitHubRepositoryStats(from: decoder)
    }

    var discovered: CodeDiscoveredRepository {
        CodeDiscoveredRepository(repository: GitHubCodeHostProvider.map(repository), extras: stats.extras)
    }
}

struct GitHubSearchResults: Decodable {
    let totalCount: Int?
    let items: [GitHubDiscoveredRepository]

    enum CodingKeys: String, CodingKey {
        case items
        case totalCount = "total_count"
    }
}

struct GitHubSubscription: Decodable {
    let subscribed: Bool?
    let ignored: Bool?
}

/// `GET /repos/{r}/readme`: base64 content plus where it lives.
struct GitHubReadmeFile: Decodable {
    let path: String?
    let content: String?
    let encoding: String?
    let htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case path, content, encoding
        case htmlURL = "html_url"
    }

    var decodedText: String? {
        GitHubContentFile(content: content, encoding: encoding).decodedText
    }
}

struct GitHubReleaseDetail: Decodable {
    struct Author: Decodable { let login: String? }
    struct Asset: Decodable {
        let id: Int
        let name: String
        let size: Int?
        let downloadCount: Int?
        let browserDownloadURL: String?

        enum CodingKeys: String, CodingKey {
            case id, name, size
            case downloadCount = "download_count"
            case browserDownloadURL = "browser_download_url"
        }
    }

    let id: Int
    let tagName: String
    let name: String?
    let body: String?
    let draft: Bool?
    let prerelease: Bool?
    let createdAt: String?
    let publishedAt: String?
    let author: Author?
    let assets: [Asset]?
    let htmlURL: String?
    let zipballURL: String?
    let tarballURL: String?

    enum CodingKeys: String, CodingKey {
        case id, name, body, draft, prerelease, author, assets
        case tagName = "tag_name"
        case createdAt = "created_at"
        case publishedAt = "published_at"
        case htmlURL = "html_url"
        case zipballURL = "zipball_url"
        case tarballURL = "tarball_url"
    }
}

struct GitHubContributor: Decodable {
    let login: String?
    let contributions: Int?
    let avatarURL: String?
    let htmlURL: String?

    enum CodingKeys: String, CodingKey {
        case login, contributions
        case avatarURL = "avatar_url"
        case htmlURL = "html_url"
    }
}
