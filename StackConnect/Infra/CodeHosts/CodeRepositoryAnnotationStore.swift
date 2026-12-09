import Foundation

extension Notification.Name {
    /// A repository of a code host account was favorited, unfavorited,
    /// archived or unarchived. `object` is the account id (`String`): the
    /// repository list re-reads its flags after the archived screen changed
    /// them.
    static let codeRepositoryAnnotationsDidChange = Notification.Name("StackConnect.codeRepositoryAnnotationsDidChange")
}

/// The user's favorite and archived flags of code host repositories, like an
/// app's in a store account's list.
///
/// Stored as `RecordAnnotation`s under `CodeRepository.storageKey`, keyed by
/// `CodeRepository.annotationRecordId(accountId:)` and tagged with the
/// account: apart from `CodeRepositoryListCache`, so a sync or a cache purge
/// never wipes them, and removed with the account by `AccountCascadeDeleter`
/// (`AnnotationStore.deleteAll(accountId:)`).
struct CodeRepositoryAnnotationStore: Sendable {

    private let store: AnnotationStore

    init(storage: PersistentStorable) {
        self.store = AnnotationStore(storage: storage)
    }

    // MARK: - Read

    /// `accountId`'s repository annotations, keyed by `CodeRepository.id`.
    func annotations(accountId: String) async throws -> [String: RecordAnnotation] {
        let rows = try await store.annotations(storageKey: CodeRepository.storageKey, accountId: accountId)
        let prefix = "\(accountId)."
        var result: [String: RecordAnnotation] = [:]
        for (recordId, annotation) in rows where recordId.hasPrefix(prefix) {
            result[String(recordId.dropFirst(prefix.count))] = annotation
        }
        return result
    }

    /// The `CodeRepository.id`s `accountId` archived; empty when they can't
    /// be read (best effort: the callers only narrow a list with it).
    func archivedIds(accountId: String) async -> Set<String> {
        do {
            return Set(try await annotations(accountId: accountId).filter { $0.value.isArchived }.keys)
        } catch {
            Log.print.error("[CodeRepositoryAnnotations] Read failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    // MARK: - Write

    @discardableResult
    func setFavorite(_ isFavorite: Bool, repository: CodeRepository, accountId: String) async throws -> RecordAnnotation {
        try await update(repository, accountId: accountId) { $0.isFavorite = isFavorite }
    }

    @discardableResult
    func setArchived(_ isArchived: Bool, repository: CodeRepository, accountId: String) async throws -> RecordAnnotation {
        try await update(repository, accountId: accountId) { $0.isArchived = isArchived }
    }

    private func update(
        _ repository: CodeRepository,
        accountId: String,
        _ change: @Sendable (inout RecordAnnotation) -> Void
    ) async throws -> RecordAnnotation {
        try await store.update(
            storageKey: CodeRepository.storageKey,
            recordId: repository.annotationRecordId(accountId: accountId),
            accountId: accountId,
            change
        )
    }
}
