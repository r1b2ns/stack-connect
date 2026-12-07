import Foundation

/// Gathers the QR codes of one Google Authenticator export, which shows
/// several codes when there are many accounts (`batch_size` > 1).
///
/// The first code read fixes the export (`batch_id`). A code of another export
/// is **ignored** (`.differentExport`), never mixed in nor restarting the
/// collection: the codes read so far stay, and the user can finish with them
/// or cancel and start over. (Each tap on "Export accounts" makes a new
/// `batch_id`, so a stray code from an older export on another screen must not
/// silently throw away progress.)
struct GoogleAuthenticatorBatchCollector: Sendable {

    enum AddOutcome: Equatable {
        /// A new code of the export.
        case added
        /// This code was already read (the camera sees it many times a second).
        case alreadyScanned
        /// A code of another export: ignored.
        case differentExport
    }

    private(set) var batchId: Int?
    private(set) var batchSize = 0
    private var batches: [Int: AuthenticatorImportResult] = [:]

    var hasStarted: Bool { batchId != nil }
    var scannedCount: Int { batches.count }
    var isComplete: Bool { hasStarted && batches.count >= batchSize }

    /// Every code read so far, in export order.
    var result: AuthenticatorImportResult {
        batches.keys.sorted().reduce(into: AuthenticatorImportResult()) { result, index in
            if let batch = batches[index] { result.append(batch) }
        }
    }

    mutating func add(_ batch: GoogleAuthenticatorMigrationBatch) -> AddOutcome {
        if let batchId {
            guard batch.batchId == batchId, batch.batchIndex < batchSize else { return .differentExport }
        } else {
            batchId = batch.batchId
            batchSize = max(1, batch.batchSize)
        }
        guard batches[batch.batchIndex] == nil else { return .alreadyScanned }
        batches[batch.batchIndex] = batch.result
        return .added
    }
}
