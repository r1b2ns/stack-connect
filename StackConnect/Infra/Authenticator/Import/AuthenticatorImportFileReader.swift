import Foundation

/// Reads an export file the user picked (`.fileImporter`) into memory.
protocol AuthenticatorImportFileReading: Sendable {
    func read(_ url: URL) throws -> Data
}

/// Reads the picked file in place, inside its security scope, and never
/// copies it into the app's container. Large files are refused: an export of
/// two-factor codes is a few kilobytes, a whole vault a few megabytes.
struct SecurityScopedImportFileReader: AuthenticatorImportFileReading {

    enum ReadError: Error, Equatable {
        case tooLarge
    }

    static let maximumByteCount = 20 * 1024 * 1024

    func read(_ url: URL) throws -> Data {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Self.maximumByteCount else { throw ReadError.tooLarge }
        return try Data(contentsOf: url, options: .uncached)
    }
}
