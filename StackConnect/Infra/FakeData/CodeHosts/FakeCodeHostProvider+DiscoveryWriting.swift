#if DEBUG
import Foundation

/// Star, watch and fork in the fake data mode (plan
/// `code-repositories-and-feed.md`, phase 4), kept in memory for the
/// session by `FakeCodeDiscoveryWriteStore`: the home's counts, the Starred
/// and Watching lists and the account's repositories follow. A repository
/// whose token only reads (`browsing.writeAccess == .readOnly`: GitLab's)
/// answers `.missingScope`, like the CI writes. A fork takes
/// `FakeCodeDiscoveryWriteStore.forkDuration` to be ready.
extension FakeCodeHostProvider: CodeRepositoryDiscoveryWriting {

    func setStarred(_ starred: Bool, repository: CodeRepository) async throws {
        guard host.supports(.star) else { throw CodeHostError.actionRejected }
        let base = try discoveryWritable(repository)
        FakeCodeDiscoveryWriteStore.shared.setStarred(starred, repository: repository,
                                                     wasStarred: FakeCodeDiscoveryCatalog.extras(for: base).isStarred ?? false)
    }

    func setWatching(_ watching: Bool, repository: CodeRepository) async throws {
        guard host.supports(.watch) else { throw CodeHostError.actionRejected }
        _ = try discoveryWritable(repository)
        FakeCodeDiscoveryWriteStore.shared.setWatching(watching, repository: repository)
    }

    func forkDestinations(for repository: CodeRepository) async throws -> [CodeForkDestination] {
        let source = repository.namespace.lowercased()
        let user = Self.user(for: host).login
        switch host {
        case .github:
            return ([user] + FakeCodeDiscoveryWriteStore.githubOrganizations).map { login in
                CodeForkDestination(id: login, name: login, kind: login == user ? .personal : .organization,
                                    isDisabled: login.lowercased() == source)
            }
        case .gitlab:
            return ([user] + FakeCodeDiscoveryWriteStore.gitlabGroups).map { path in
                CodeForkDestination(id: path, name: path, kind: path == user ? .personal : .group, isSource: path.lowercased() == source)
            }
        case .azureDevOps:
            let project = AzureDevOpsCodeHostProvider.projectName(of: repository)?.lowercased()
            return FakeCodeDiscoveryWriteStore.azureProjects.map { item in
                CodeForkDestination(id: item.id, name: item.name, kind: .project, isSource: item.name.lowercased() == project)
            }
            .sorted { $0.isSource && !$1.isSource }
        }
    }

    /// Recorded at once (after a short wait, like a host's answer); ready
    /// `forkDuration` later.
    func fork(_ repository: CodeRepository, into namespace: String?, name: String?, defaultBranchOnly: Bool) async throws -> CodeRepository {
        guard host.supports(.fork) else { throw CodeHostError.actionRejected }
        _ = try discoveryWritable(repository)
        try await Task.sleep(for: .milliseconds(400))
        let forkName = name ?? repository.name
        let path: String
        switch host {
        case .github, .gitlab:
            path = "\(namespace ?? Self.user(for: host).login)/\(host == .gitlab ? GitLabCodeHostProvider.projectPath(forkName) : forkName)"
        case .azureDevOps:
            guard let project = FakeCodeDiscoveryWriteStore.azureProjects.first(where: { $0.id == namespace }) else {
                throw CodeHostError.actionRejected
            }
            path = "\(FakeCodeHostCatalog.azureOrganization)/\(project.name)/\(forkName)"
        }
        let candidate = CodeRepository(host: host, externalId: "fork-\(FakeAppStoreConnectCatalog.hash(path).magnitude)", fullPath: path,
                                       name: host == .gitlab ? forkName : String(path.split(separator: "/").last ?? ""),
                                       defaultBranch: repository.defaultBranch, webURL: FakeCodeHostCatalog.webURL(host, path: path),
                                       visibility: repository.visibility, lastActivityAt: Date(), summary: repository.summary)
        // A name already taken, as the hosts refuse it.
        let taken = (try? await repositories())?.contains { CodeRepository.isSameId($0.id, candidate.id) } ?? false
        guard !taken else { throw CodeHostError.actionRejected }
        FakeCodeDiscoveryWriteStore.shared.addFork(candidate, of: repository)
        return candidate
    }

    func forkReadiness(of fork: CodeRepository) async throws -> CodeForkReadiness {
        guard let recorded = FakeCodeDiscoveryWriteStore.shared.fork(id: fork.id) else { throw CodeHostError.notFound }
        return Date().timeIntervalSince(recorded.createdAt) >= FakeCodeDiscoveryWriteStore.forkDuration
            ? .ready(recorded.repository) : .creating
    }

    /// The catalog repository behind `repository` (a fork: its source) when
    /// its token writes.
    private func discoveryWritable(_ repository: CodeRepository) throws -> CodeRepository {
        let entry = try entry(repository)
        if entry.browsing.writeAccess == .readOnly { throw CodeHostError.missingScope }
        return entry.repository
    }
}

// MARK: - Store

/// The session's stars, watches and forks of the fake data mode. Read
/// synchronously (`FakeCodeHostProvider.entry(_:)` finds forks), so a lock
/// rather than an actor.
final class FakeCodeDiscoveryWriteStore: @unchecked Sendable {

    static let shared = FakeCodeDiscoveryWriteStore()

    /// How long a fork takes to be ready.
    static let forkDuration: TimeInterval = 1.5

    static let githubOrganizations = ["trailhead-oss", "northwind-sandbox"]
    static let gitlabGroups = ["northwind/mobile", "northwind/platform", "northwind-sandbox"]
    static let azureProjects: [(id: String, name: String)] = [
        ("6c1f0b2a-0000-4000-8000-00000000a001", "Mobile"),
        ("6c1f0b2a-0000-4000-8000-00000000a002", "Platform"),
        ("6c1f0b2a-0000-4000-8000-00000000a003", "Sandbox")
    ]

    struct Fork: Sendable {
        let repository: CodeRepository
        let sourceId: String
        let createdAt: Date
    }

    private let lock = NSLock()
    /// By repository id: starred or not now, and the repository.
    private var starred: [String: (isStarred: Bool, repository: CodeRepository)] = [:]
    /// The star count change of each repository.
    private var starDeltas: [String: Int] = [:]
    private var watching: [String: (isWatching: Bool, repository: CodeRepository)] = [:]
    private var forksById: [String: Fork] = [:]
    private var forkOrder: [String] = []
    /// Forks of a catalog repository by someone else, opened from the feed
    /// (a ForkEvent): they open with their source's data but aren't the
    /// account's (never listed).
    private var foreignForks: [String: Fork] = [:]

    func setStarred(_ isStarred: Bool, repository: CodeRepository, wasStarred: Bool) {
        lock.withLock {
            let before = starred[repository.id]?.isStarred ?? wasStarred
            guard before != isStarred else { return }
            starred[repository.id] = (isStarred, repository)
            starDeltas[repository.id, default: 0] += isStarred ? 1 : -1
        }
    }

    func setWatching(_ isWatching: Bool, repository: CodeRepository) {
        lock.withLock { watching[repository.id] = (isWatching, repository) }
    }

    func addFork(_ fork: CodeRepository, of source: CodeRepository) {
        lock.withLock {
            forksById[fork.id] = Fork(repository: fork, sourceId: source.id, createdAt: Date())
            forkOrder.append(fork.id)
        }
    }

    func fork(id: String) -> Fork? {
        lock.withLock { forksById[id] ?? foreignForks[id] }
    }

    /// Records `fork`, someone else's fork of `source` (the feed's lookup).
    func addForeignFork(_ fork: CodeRepository, of source: CodeRepository) {
        lock.withLock {
            foreignForks[fork.id] = Fork(repository: fork, sourceId: source.id, createdAt: .distantPast)
        }
    }

    func forks(host: CodeHostKind) -> [Fork] {
        lock.withLock { forkOrder.compactMap { forksById[$0] }.filter { $0.repository.host == host } }
    }

    /// `extras` with this session's star, watch and forks applied.
    func applied(to extras: CodeRepositoryExtras, of repository: CodeRepository) -> CodeRepositoryExtras {
        lock.withLock {
            var extras = extras
            if let star = starred[repository.id] {
                extras.isStarred = star.isStarred
            }
            if let delta = starDeltas[repository.id], let stars = extras.stars {
                extras.stars = max(0, stars + delta)
            }
            if let watch = watching[repository.id] {
                extras.isWatching = watch.isWatching
            }
            let forkCount = forksById.values.filter { $0.sourceId == repository.id }.count
            if forkCount > 0, let forks = extras.forks {
                extras.forks = forks + forkCount
            }
            return extras
        }
    }

    /// `list` with this session's stars: unstarred ones out, newly starred
    /// ones first.
    func appliedStars(to list: [CodeDiscoveredRepository], host: CodeHostKind) -> [CodeDiscoveredRepository] {
        lock.withLock {
            let changes = starred.values.filter { $0.repository.host == host }
            let added = changes.filter { change in
                change.isStarred && !list.contains { $0.repository.id == change.repository.id }
            }
            .map { CodeDiscoveredRepository(repository: $0.repository, extras: CodeRepositoryExtras(isStarred: true)) }
            return added + list.filter { starred[$0.repository.id]?.isStarred != false }
        }
    }

    /// `list` with this session's watches: unwatched ones out, newly
    /// watched ones first.
    func appliedWatches(to list: [CodeDiscoveredRepository], host: CodeHostKind) -> [CodeDiscoveredRepository] {
        lock.withLock {
            let changes = watching.values.filter { $0.repository.host == host }
            let added = changes.filter { change in
                change.isWatching && !list.contains { $0.repository.id == change.repository.id }
            }
            .map { CodeDiscoveredRepository(repository: $0.repository, extras: CodeRepositoryExtras(isWatching: true)) }
            return added + list.filter { watching[$0.repository.id]?.isWatching != false }
        }
    }

    /// Forgets everything (tests).
    func reset() {
        lock.withLock {
            starred = [:]
            starDeltas = [:]
            watching = [:]
            forksById = [:]
            forkOrder = []
        }
    }
}
#endif
