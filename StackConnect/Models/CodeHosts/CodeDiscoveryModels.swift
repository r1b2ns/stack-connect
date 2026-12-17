import Foundation

// MARK: - Repository extras

/// What the repository home's header adds to `CodeRepository` (plan
/// `code-repositories-and-feed.md`): stars, forks, license, website, and
/// whether the token's user stars / watches it. Read on demand
/// (`CodeRepositoryInsightsReading`), never stored. Every value is optional:
/// a host that doesn't say leaves it `nil` and the row is hidden.
struct CodeRepositoryExtras: Hashable, Sendable {
    var stars: Int?
    var forks: Int?
    /// People watching (GitHub `subscribers_count`); GitLab doesn't say.
    var watchers: Int?
    /// The license's short name ("MIT", "Apache-2.0"), the SPDX id when the
    /// host has one.
    var license: String?
    /// The project's own website (GitHub `homepage`), never the host page.
    var website: URL?
    /// The main language (GitHub); `nil` elsewhere.
    var language: String?
    var openIssues: Int?
    /// `nil` when the host can't tell (GitLab reads it from the starred
    /// list instead).
    var isStarred: Bool?
    /// `nil` when the host can't tell.
    var isWatching: Bool?
    /// The repository this one is a fork of ("owner/name").
    var forkedFrom: String?
    /// That parent as the host described it alongside (GitHub `parent`,
    /// GitLab `forked_from_project`), so the header opens it without another
    /// read; `nil` when the host left it out (the home then reads it by
    /// `forkedFrom`, `CodeRepositoryLookup`).
    var parent: CodeRepository?

    init(stars: Int? = nil, forks: Int? = nil, watchers: Int? = nil, license: String? = nil, website: URL? = nil,
         language: String? = nil, openIssues: Int? = nil, isStarred: Bool? = nil, isWatching: Bool? = nil,
         forkedFrom: String? = nil, parent: CodeRepository? = nil) {
        self.stars = stars
        self.forks = forks
        self.watchers = watchers
        self.license = license
        self.website = website
        self.language = language
        self.openIssues = openIssues
        self.isStarred = isStarred
        self.isWatching = isWatching
        self.forkedFrom = forkedFrom
        self.parent = parent
    }

    static let empty = CodeRepositoryExtras()
}

/// A repository found outside the account's own list: a watched or starred
/// one, or a global search result, with the extras its listing carries
/// (stars, language).
struct CodeDiscoveredRepository: Identifiable, Hashable, Sendable {
    let repository: CodeRepository
    var extras: CodeRepositoryExtras

    var id: String { repository.id }

    /// "owner" / "group/subgroup": what a search result names below the name.
    var owner: String { repository.namespace }
}

/// The order of a global repository search.
enum CodeRepositorySearchSort: String, CaseIterable, Hashable, Sendable {
    case bestMatch
    case mostStars
    case recentlyUpdated
}

// MARK: - README

/// A repository's README at a ref: its text (Markdown, usually) and where it
/// lives. `nil` from `CodeReadmeReading.readme(of:ref:)` when there's none.
struct CodeReadme: Hashable, Sendable {
    static let maxCharacters = 200_000

    /// "README.md", "docs/README.md".
    let path: String
    /// Cut at `maxCharacters`.
    var text: String
    var webURL: URL?

    init(path: String, text: String, webURL: URL?) {
        self.path = path
        self.text = text.count > Self.maxCharacters ? String(text.prefix(Self.maxCharacters)) : text
        self.webURL = webURL
    }
}

// MARK: - Releases

/// A file attached to a release (GitHub asset, GitLab link or source
/// archive).
struct CodeReleaseAsset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// Bytes, when the host says (GitHub).
    var size: Int?
    var downloadCount: Int?
    var downloadURL: URL?
    /// A source archive the host generates ("Source code (zip)").
    var isSourceArchive: Bool = false
}

/// A published release of a repository (GitHub, GitLab; Azure DevOps has
/// none).
struct CodeRelease: Identifiable, Hashable, Sendable {
    /// The host's id (GitHub numeric id; GitLab has none, the tag stands for
    /// it).
    let id: String
    let tagName: String
    /// The release title; `nil` when empty (the tag stands for it).
    var name: String?
    /// The notes, Markdown.
    var body: String?
    var author: String?
    var publishedAt: Date?
    var isPrerelease: Bool = false
    var isDraft: Bool = false
    /// The newest published, non prerelease release.
    var isLatest: Bool = false
    /// The commit the tag points to, when the host says.
    var commitSHA: String?
    var assets: [CodeReleaseAsset] = []
    var webURL: URL?

    /// The title shown: the name, else the tag.
    var title: String { (name?.isEmpty == false ? name : nil) ?? tagName }

    /// Marks the newest published non prerelease of `releases` (newest
    /// first) as the latest, the others not.
    static func markingLatest(_ releases: [CodeRelease]) -> [CodeRelease] {
        let latestId = releases.first { !$0.isDraft && !$0.isPrerelease }?.id
        return releases.map { release in
            var release = release
            release.isLatest = release.id == latestId
            return release
        }
    }
}

// MARK: - Contributors

/// Someone who committed to a repository, by commit count (GitHub by login,
/// GitLab by commit author name).
struct CodeContributor: Identifiable, Hashable, Sendable {
    /// A login (GitHub) or the commit author's name (GitLab).
    let login: String
    var displayName: String?
    var contributions: Int
    var avatarURL: URL?
    var webURL: URL?

    var id: String { login }
}

// MARK: - Fork

/// Where a fork can go (plan `code-repositories-and-feed.md`, fork sheet):
/// the token user's own account / namespace, an organization (GitHub), a
/// group (GitLab), or a project of the organization (Azure DevOps).
struct CodeForkDestination: Identifiable, Hashable, Sendable {

    enum Kind: String, Hashable, Sendable {
        /// The token user's account (GitHub) or namespace (GitLab).
        case personal
        case organization
        case group
        /// An Azure DevOps project.
        case project
    }

    /// What `CodeRepositoryDiscoveryWriting.fork(_:into:…)` takes as the
    /// namespace: an organization login (GitHub), a namespace full path
    /// (GitLab), a project id (Azure DevOps). The personal destination is
    /// forked into with `nil` on GitHub and GitLab.
    let id: String
    /// "northwind-labs", "northwind/mobile", "Mobile".
    let name: String
    let kind: Kind
    /// The repository can't be forked here: GitHub refuses a fork into the
    /// account or organization that owns it.
    var isDisabled = false
    /// The repository lives here (its GitLab namespace, its Azure DevOps
    /// project): a fork here needs another name.
    var isSource = false

    /// The namespace `fork(_:into:…)` sends: `nil` for the personal one
    /// (the host's default).
    var namespace: String? {
        kind == .personal ? nil : id
    }
}

/// Where an asked-for fork is: hosts create it asynchronously (GitHub
/// answers 202, GitLab imports it).
enum CodeForkReadiness: Equatable, Sendable {
    /// Done: the fork as the host now describes it.
    case ready(CodeRepository)
    /// Still being created / imported.
    case creating
    /// The host gave up (GitLab `import_status: failed`).
    case failed
}
