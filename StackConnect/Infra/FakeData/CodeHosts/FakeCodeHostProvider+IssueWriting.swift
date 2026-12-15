#if DEBUG
import Foundation

/// Issue writes in the fake data mode (plan `code-repositories-and-feed.md`,
/// phase 5), kept in memory for the session by `FakeCodeIssueWriteStore`:
/// new issues join the list, edits (task toggles, close / reopen) and
/// comments show in the list and the detail. A repository whose token only
/// reads (`browsing.writeAccess == .readOnly`: GitLab's) answers
/// `.missingScope`, like the other fake writes.
extension FakeCodeHostProvider: CodeIssueWriting {

    func createIssue(_ draft: CodeIssueDraft, in repository: CodeRepository) async throws -> CodeIssue {
        let base = try issueWritable(repository)
        try await Task.sleep(for: .milliseconds(300))
        let existing = FakeCodeDiscoveryCatalog.issues(for: base, clock: clock)
        let store = FakeCodeIssueWriteStore.shared
        let number = store.nextNumber(in: repository, after: existing)
        let me = FakeCodeDiscoveryCatalog.viewer(for: host)
        let author = host == .azureDevOps ? FakeCodeDiscoveryCatalog.azureViewerName : me.login
        let labels = draft.labels.map { name in
            FakeCodeDiscoveryCatalog.labelOptions(for: host).first { $0.name == name } ?? CodeLabel(name: name, colorHex: nil)
        }
        // Azure DevOps names people: the fake token user is the organization.
        let assignees = draft.assignees.map { host == .azureDevOps && $0 == Self.user(for: host).login ? author : $0 }
        let now = Date()
        let issue = CodeIssue(
            number: number, title: draft.title, state: .open, author: author, labels: labels, assignees: assignees,
            createdAt: now, updatedAt: now, commentCount: 0, body: draft.body.isEmpty ? nil : draft.body,
            webURL: FakeCodeDiscoveryCatalog.issueWebURL(number, repository: repository),
            workItem: host == .azureDevOps
                ? CodeWorkItemFields(type: draft.workItemType ?? AzureDevOpsCodeHostProvider.defaultWorkItemType, processState: "New",
                                     areaPath: "Mobile\\Trailhead", iterationPath: "Mobile\\Sprint 24")
                : nil
        )
        store.add(issue, in: repository)
        return issue
    }

    func editIssue(number: Int, _ edit: CodeIssueEdit, in repository: CodeRepository) async throws -> CodeIssue {
        _ = try issueWritable(repository)
        try await Task.sleep(for: .milliseconds(200))
        var issue = try await issueDetail(number: number, in: repository)
        if let title = edit.title { issue.title = title }
        if let body = edit.body {
            issue.body = body.isEmpty ? nil : body
            // The host counts again from the new body.
            issue.hostTaskProgress = nil
        }
        if let labels = edit.labels {
            issue.labels = labels.map { name in
                FakeCodeDiscoveryCatalog.labelOptions(for: host).first { $0.name == name } ?? CodeLabel(name: name, colorHex: nil)
            }
        }
        if let assignees = edit.assignees { issue.assignees = assignees }
        if let state = edit.state {
            issue.state = state
            issue.closeReason = state == .closed ? (host == .github ? (edit.closeReason ?? .completed) : nil) : nil
            issue.closedAt = state == .closed ? Date() : nil
            if var workItem = issue.workItem {
                workItem.processState = state == .closed ? "Closed" : "New"
                issue.workItem = workItem
            }
        }
        issue.updatedAt = Date()
        FakeCodeIssueWriteStore.shared.update(issue, in: repository)
        return issue
    }

    func addIssueComment(_ body: String, number: Int, in repository: CodeRepository) async throws -> CodeIssueComment {
        _ = try issueWritable(repository)
        try await Task.sleep(for: .milliseconds(200))
        var issue = try await issueDetail(number: number, in: repository)
        let me = FakeCodeDiscoveryCatalog.viewer(for: host)
        let comment = CodeIssueComment(id: "\(number).added.\(UUID().uuidString)",
                                       author: host == .azureDevOps ? FakeCodeDiscoveryCatalog.azureViewerName : me.login,
                                       body: body, createdAt: Date(), webURL: issue.webURL)
        issue.commentCount = (issue.commentCount ?? 0) + 1
        issue.updatedAt = Date()
        let store = FakeCodeIssueWriteStore.shared
        store.update(issue, in: repository)
        store.addComment(comment, number: number, in: repository)
        return comment
    }

    func issueLabels(in repository: CodeRepository) async throws -> [CodeLabel] {
        FakeCodeDiscoveryCatalog.labelOptions(for: host)
    }

    /// The catalog repository behind `repository` when its token writes.
    private func issueWritable(_ repository: CodeRepository) throws -> CodeRepository {
        let entry = try entry(repository)
        if entry.browsing.writeAccess == .readOnly { throw CodeHostError.missingScope }
        return entry.repository
    }
}

// MARK: - Store

/// The session's new issues, edits and comments of the fake data mode, by
/// repository id. A lock rather than an actor: the reads apply it
/// synchronously.
final class FakeCodeIssueWriteStore: @unchecked Sendable {

    static let shared = FakeCodeIssueWriteStore()

    private let lock = NSLock()
    /// Created this session, newest last.
    private var created: [String: [CodeIssue]] = [:]
    /// The latest version of each edited catalog issue, by repository id
    /// then number.
    private var edited: [String: [Int: CodeIssue]] = [:]
    private var comments: [String: [Int: [CodeIssueComment]]] = [:]

    /// One more than every number the repository has (issues, sub-issues,
    /// created ones).
    func nextNumber(in repository: CodeRepository, after catalog: [CodeIssue]) -> Int {
        lock.withLock {
            let numbers = catalog.flatMap { [$0.number] + $0.subIssues.map(\.number) }
                + (created[repository.id] ?? []).map(\.number)
            return (numbers.max() ?? 0) + 1
        }
    }

    func add(_ issue: CodeIssue, in repository: CodeRepository) {
        lock.withLock { created[repository.id, default: []].append(issue) }
    }

    /// `issue` replaces its earlier version (created or from the catalog).
    func update(_ issue: CodeIssue, in repository: CodeRepository) {
        lock.withLock {
            if let index = created[repository.id]?.firstIndex(where: { $0.number == issue.number }) {
                created[repository.id]?[index] = issue
            } else {
                edited[repository.id, default: [:]][issue.number] = issue
            }
        }
    }

    func addComment(_ comment: CodeIssueComment, number: Int, in repository: CodeRepository) {
        lock.withLock { comments[repository.id, default: [:]][number, default: []].append(comment) }
    }

    /// `catalog` with this session's edits, then the created issues.
    func applied(to catalog: [CodeIssue], in repository: CodeRepository) -> [CodeIssue] {
        lock.withLock {
            let edits = edited[repository.id] ?? [:]
            return catalog.map { edits[$0.number] ?? $0 } + (created[repository.id] ?? [])
        }
    }

    func addedComments(number: Int, in repository: CodeRepository) -> [CodeIssueComment] {
        lock.withLock { comments[repository.id]?[number] ?? [] }
    }

    /// Forgets everything (tests).
    func reset() {
        lock.withLock {
            created = [:]
            edited = [:]
            comments = [:]
        }
    }
}
#endif
