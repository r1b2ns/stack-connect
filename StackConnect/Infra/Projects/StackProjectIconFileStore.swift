import Foundation

// MARK: - Protocol

/// Where project photos (`StackProjectIcon.photo`) live: files in the app's
/// own container, never inside the project JSON nor the App Group (no widget
/// draws a project tile). A photo picked in the editor is *staged* (a
/// temporary file the system may purge) until the project is saved, then
/// *committed* into the store's folder.
protocol StackProjectIconFileStoring: Sendable {
    /// Writes `data` to a new temporary file and returns its URL.
    func stage(_ data: Data) throws -> URL
    /// Copies a staged file into the store; returns its file name. The staged
    /// file stays until `discard(staged:)` (a failed save keeps the draft).
    func commit(staged: URL) throws -> String
    /// The URL of a committed file (it may be missing).
    func url(for fileName: String) -> URL
    /// Deletes a committed file. Deleting a missing file is not an error.
    func delete(fileName: String)
    /// Deletes a staged file that won't be saved.
    func discard(staged: URL)
}

// MARK: - Implementation

/// `StackProjectIconFileStoring` over `Application Support/ProjectIcons`.
struct StackProjectIconFileStore: StackProjectIconFileStoring {

    /// Committed photos.
    let directory: URL
    /// Staged photos (temporary).
    let stagingDirectory: URL

    static let shared = StackProjectIconFileStore()

    init(
        directory: URL = URL.applicationSupportDirectory.appending(path: "ProjectIcons", directoryHint: .isDirectory),
        stagingDirectory: URL = URL.temporaryDirectory.appending(path: "ProjectIcons", directoryHint: .isDirectory)
    ) {
        self.directory = directory
        self.stagingDirectory = stagingDirectory
    }

    func stage(_ data: Data) throws -> URL {
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
        let url = stagingDirectory.appending(path: Self.newFileName(), directoryHint: .notDirectory)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return url
    }

    func commit(staged: URL) throws -> String {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileName = Self.newFileName()
        try FileManager.default.copyItem(at: staged, to: url(for: fileName))
        Log.print.info("[Projects] Saved a project photo")
        return fileName
    }

    func url(for fileName: String) -> URL {
        // A stored name is validated on decode; this guards every other caller.
        let safeName = StackProjectIconFileName.isValid(fileName) ? fileName : "invalid"
        return directory.appending(path: safeName, directoryHint: .notDirectory)
    }

    func delete(fileName: String) {
        guard StackProjectIconFileName.isValid(fileName) else { return }
        let url = url(for: fileName)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return }
        do {
            try FileManager.default.removeItem(at: url)
            Log.print.info("[Projects] Deleted a project photo")
        } catch {
            Log.print.error("[Projects] Failed to delete a project photo: \(error.localizedDescription, privacy: .public)")
        }
    }

    func discard(staged: URL) {
        // Only files this store staged.
        guard staged.deletingLastPathComponent().standardizedFileURL == stagingDirectory.standardizedFileURL else { return }
        try? FileManager.default.removeItem(at: staged)
    }

    private static func newFileName() -> String {
        "\(UUID().uuidString).jpg"
    }
}
