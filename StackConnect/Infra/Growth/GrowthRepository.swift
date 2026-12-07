import Foundation

// MARK: - Project-scoped records

/// A Growth record that belongs to one project (`GrowthProject.id`).
protocol GrowthProjectScoped: NormalizedRecord {
    var projectId: String { get }
}

extension GrowthFlag: GrowthProjectScoped {}
extension Audience: GrowthProjectScoped {}
extension MetricSeries: GrowthProjectScoped {}

// MARK: - Scope

/// The account's Growth scope: a "Sign in with Google" Firebase account only
/// sees the project(s) picked in Add Account (`appsBundles` holds their
/// project ids); `nil` / empty ⇒ every project. Records outside it never
/// reach storage, and stored ones are deleted as stale.
struct GrowthScope: Sendable, Equatable {
    let accountId: String
    /// `nil`: every project.
    let projectExternalIds: Set<String>?

    init(account: AccountModel) {
        self.accountId = account.id
        if let bundles = account.appsBundles, !bundles.isEmpty {
            self.projectExternalIds = Set(bundles)
        } else {
            self.projectExternalIds = nil
        }
    }

    func allows(projectExternalId: String) -> Bool {
        projectExternalIds?.contains(projectExternalId) ?? true
    }

    /// `projectId` is a `GrowthProject.id` (`"<accountId>.<projectExternalId>"`).
    func allows(projectId: String) -> Bool {
        let prefix = "\(accountId)."
        guard projectId.hasPrefix(prefix) else { return false }
        return allows(projectExternalId: String(projectId.dropFirst(prefix.count)))
    }

    var projects: RecordScope<GrowthProject> {
        let scope = self
        return .only { scope.allows(projectExternalId: $0.origin.externalId) }
    }

    func records<Record: GrowthProjectScoped>(_ type: Record.Type) -> RecordScope<Record> {
        let scope = self
        return .only { scope.allows(projectId: $0.projectId) }
    }
}

// MARK: - Repository

/// The Growth cache and the user's annotations, for the screens and the sync:
/// reads and writes the normalized Growth records through `NormalizedStore`
/// (with the account's scope) and favorites / archived / menu order through
/// `AnnotationStore`. Never talks to a service.
struct GrowthRepository: Sendable {

    private let records: NormalizedStore
    private let annotationStore: AnnotationStore

    init(storage: PersistentStorable) {
        self.records = NormalizedStore(storage: storage)
        self.annotationStore = AnnotationStore(storage: storage)
    }

    // MARK: Projects

    func projects(accountId: String) async throws -> [GrowthProject] {
        try await records.fetchAll(GrowthProject.self, accountId: accountId)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Replaces the account's projects, then drops the flags, audiences and
    /// metrics of the projects that are gone (or left the scope).
    @discardableResult
    func saveProjects(_ projects: [GrowthProject], scope: GrowthScope) async throws -> [GrowthProject] {
        let kept = try await records.replace(projects, for: scope.accountId, scope: scope.projects)
        let keptIds = Set(kept.map(\.id))
        try await prune(GrowthFlag.self, keeping: keptIds, scope: scope)
        try await prune(Audience.self, keeping: keptIds, scope: scope)
        try await prune(MetricSeries.self, keeping: keptIds, scope: scope)
        return kept
    }

    // MARK: Flags and audiences

    /// The cached flags and audiences of `project`, without a revision (a
    /// cached document can't be published).
    func document(for project: GrowthProject) async throws -> GrowthFlagsDocument {
        let flags = try await records.fetchAll(GrowthFlag.self, accountId: project.origin.accountId)
            .filter { $0.projectId == project.id }
        let audiences = try await records.fetchAll(Audience.self, accountId: project.origin.accountId)
            .filter { $0.projectId == project.id }
        return GrowthFlagsDocument(project: project, flags: flags, audiences: audiences, revision: nil)
    }

    /// Replaces `document`'s project flags and audiences in the cache.
    func saveDocument(_ document: GrowthFlagsDocument, scope: GrowthScope) async throws {
        try await replace(document.flags, projectId: document.projectId, scope: scope)
        try await replace(document.audiences, projectId: document.projectId, scope: scope)
    }

    // MARK: Metrics

    func metrics(for project: GrowthProject) async throws -> [MetricSeries] {
        try await records.fetchAll(MetricSeries.self, accountId: project.origin.accountId)
            .filter { $0.projectId == project.id }
    }

    func saveMetrics(_ series: [MetricSeries], projectId: String, scope: GrowthScope) async throws {
        try await replace(series, projectId: projectId, scope: scope)
    }

    // MARK: Annotations

    func annotations<Record: NormalizedRecord>(for type: Record.Type, accountId: String) async throws -> [String: RecordAnnotation] {
        try await annotationStore.annotations(for: type, accountId: accountId)
    }

    func annotation<Record: NormalizedRecord>(for record: Record) async throws -> RecordAnnotation? {
        try await annotationStore.annotation(for: Record.self, recordId: record.id)
    }

    @discardableResult
    func annotate<Record: NormalizedRecord>(
        _ record: Record,
        _ change: @Sendable (inout RecordAnnotation) -> Void
    ) async throws -> RecordAnnotation {
        try await annotationStore.update(record, change)
    }

    // MARK: Helpers

    /// Replaces the records of one project, leaving the account's other
    /// projects alone. One atomic storage call: the other projects' records
    /// are never read back nor re-written, so concurrent saves of two
    /// projects never undo each other.
    private func replace<Record: GrowthProjectScoped>(_ new: [Record], projectId: String, scope: GrowthScope) async throws {
        try await records.replace(new, for: scope.accountId, scope: scope.records(Record.self)) { $0.projectId == projectId }
    }

    /// Deletes exactly the records of the projects that are gone.
    private func prune<Record: GrowthProjectScoped>(_ type: Record.Type, keeping projectIds: Set<String>, scope: GrowthScope) async throws {
        let stored = try await records.fetchAll(Record.self, accountId: scope.accountId)
        let orphans = stored.filter { !projectIds.contains($0.projectId) }.map(\.id)
        try await records.remove(Record.self, ids: Set(orphans))
    }
}
