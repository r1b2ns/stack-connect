import Foundation
import UniformTypeIdentifiers

/// The `.scbackup` file (plan `full-backup.md` §4.3): its type, declared in
/// `project.yml` (`UTExportedTypeDeclarations` + `CFBundleDocumentTypes`), and
/// its name.
enum BackupFileType {

    /// The identifier declared in `project.yml`. Uses the app's bundle id
    /// prefix, like the Now widget's drag type.
    static let identifier = "zeroSixteen.stackconnect.backup"
    static let fileExtension = "scbackup"

    /// The exported type (conforms to `public.data`).
    static var utType: UTType {
        UTType(exportedAs: identifier, conformingTo: .data)
    }

    /// `StackConnect-<yyyy-MM-dd>.scbackup`: a date only, no account or
    /// provider name (same privacy reasoning as `export-<UUID>.scexport`).
    /// The date is the user's local calendar day.
    static func fileName(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return "StackConnect-\(formatter.string(from: date)).\(fileExtension)"
    }

    /// Whether `url` names a backup file (by its extension).
    static func isBackup(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == fileExtension
    }
}
