#if DEBUG
import Foundation

/// Inbox writes in the fake data mode (plan `code-repositories-and-feed.md`,
/// phase 6), kept in memory for the session by `FakeCodeInboxWriteStore`:
/// marked read / done, read all, muted (GitHub). GitLab's fake token only
/// reads (`read_api`, like its other fake writes): its To-Do writes answer
/// `.missingScope`. Azure DevOps has no read state: its writes are refused
/// like the real adapter's absence (`.actionRejected`), and the screens
/// never offer them (`CodeHostKind.inboxHasReadState`).
///
/// Also the feed's lookups: a repository by path (the catalog's, else a fork
/// of a catalog repository by someone else, opening with its source's data)
/// and a release by id.
extension FakeCodeHostProvider: CodeInboxWriting, CodeInboxMuting, CodeRepositoryLookup, CodeReleaseLookup {

    func markRead(_ item: CodeInboxItem) async throws {
        try inboxWritable()
        try await Task.sleep(for: .milliseconds(150))
        FakeCodeInboxWriteStore.shared.markRead(item.id, host: host)
    }

    func markAllRead() async throws {
        try inboxWritable()
        try await Task.sleep(for: .milliseconds(200))
        let ids = FakeCodeDiscoveryCatalog.inbox(for: host, clock: clock).map(\.id)
        FakeCodeInboxWriteStore.shared.markRead(ids, host: host)
    }

    func mute(_ item: CodeInboxItem) async throws {
        guard host.supportsInboxMute else { throw CodeHostError.actionRejected }
        try await Task.sleep(for: .milliseconds(150))
        FakeCodeInboxWriteStore.shared.mute(item.id, host: host)
    }

    private func inboxWritable() throws {
        switch host {
        case .github:      return
        case .gitlab:      throw CodeHostError.missingScope
        case .azureDevOps: throw CodeHostError.actionRejected
        }
    }

    // MARK: - Lookups

    func repository(path: String) async throws -> CodeRepository {
        let entries = FakeCodeHostCatalog.repositories(for: host, clock: clock)
        if let entry = entries.first(where: { $0.repository.fullPath.caseInsensitiveCompare(path) == .orderedSame }) {
            return entry.repository
        }
        let name = path.split(separator: "/").last.map(String.init) ?? path
        guard let source = entries.first(where: { $0.repository.name == name })?.repository else { throw CodeHostError.notFound }
        let fork = CodeRepository(host: host, externalId: "fork.\(path)", fullPath: path, name: name, defaultBranch: source.defaultBranch,
                                  webURL: source.webURL.flatMap { URL(string: "https://\($0.host ?? "example.com")/\(path)") },
                                  visibility: .public, lastActivityAt: source.lastActivityAt, summary: source.summary)
        FakeCodeDiscoveryWriteStore.shared.addForeignFork(fork, of: source)
        return fork
    }

    func release(id: String, in repository: CodeRepository) async throws -> CodeRelease? {
        let releases = try await releases(in: repository, cursor: nil).items
        return releases.first { $0.id == id || $0.tagName == id }
    }
}

// MARK: - Store

/// What the fake inbox writes changed this session, per host.
final class FakeCodeInboxWriteStore: @unchecked Sendable {

    static let shared = FakeCodeInboxWriteStore()

    private let lock = NSLock()
    private var read: [CodeHostKind: Set<String>] = [:]
    private var muted: [CodeHostKind: Set<String>] = [:]

    func markRead(_ id: String, host: CodeHostKind) {
        markRead([id], host: host)
    }

    func markRead(_ ids: [String], host: CodeHostKind) {
        lock.withLock { read[host, default: []].formUnion(ids) }
    }

    func mute(_ id: String, host: CodeHostKind) {
        lock.withLock {
            muted[host, default: []].insert(id)
            read[host, default: []].insert(id)
        }
    }

    /// `items` with this session's writes: read ones not unread, muted ones
    /// out.
    func applied(to items: [CodeInboxItem], host: CodeHostKind) -> [CodeInboxItem] {
        lock.withLock {
            let read = read[host] ?? []
            let muted = muted[host] ?? []
            return items
                .filter { !muted.contains($0.id) }
                .map { item in
                    var item = item
                    if read.contains(item.id) { item.isUnread = false }
                    return item
                }
        }
    }

    func reset() {
        lock.withLock {
            read = [:]
            muted = [:]
        }
    }
}
#endif
