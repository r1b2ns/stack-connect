import Foundation

/// A CSV file of one-time-use codes, on the share sheet. Its temp folder is
/// deleted once the share sheet closes (`cleanUp()`).
struct OfferCodeBatchShareItem: Identifiable, Equatable {
    let id: String
    let fileURL: URL
    let count: Int

    func cleanUp(fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: fileURL.deletingLastPathComponent())
    }
}

/// Writes the code values of a one-time-use batch to a CSV file to share
/// (plan D3): one `code` column, one code per line, like App Store Connect's
/// download.
struct OfferCodeBatchExporter {

    let directory: URL
    private let fileManager: FileManager

    init(directory: URL = FileManager.default.temporaryDirectory, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
    }

    /// `code` then one value per line; values are trimmed, empty ones dropped.
    static func csv(_ values: [String]) -> String {
        let codes = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return (["code"] + codes).joined(separator: "\n") + "\n"
    }

    /// `offer-codes-<offer>-<batch id>.csv`, with the offer name made file-safe.
    static func fileName(offerName: String, batchId: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let slug = offerName
            .components(separatedBy: allowed.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .lowercased()
        let safeId = batchId.components(separatedBy: allowed.inverted).joined()
        let base = slug.isEmpty ? "offer-codes" : "offer-codes-\(slug)"
        return "\(base)-\(safeId).csv"
    }

    func export(values: [String], offerName: String, batchId: String) throws -> OfferCodeBatchShareItem {
        let folder = directory.appendingPathComponent("OfferCodes-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(Self.fileName(offerName: offerName, batchId: batchId))
        let text = Self.csv(values)
        try Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
        let count = text.split(separator: "\n").count - 1
        return OfferCodeBatchShareItem(id: batchId, fileURL: url, count: count)
    }
}
