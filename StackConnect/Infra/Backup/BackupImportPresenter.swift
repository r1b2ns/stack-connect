import Combine
import Foundation

/// Where a backup import started (`source` of `import_backup`). Raw values
/// are analytics values: never rename one.
enum BackupImportSource: String, Sendable {
    /// Settings › Backup › Import backup.
    case settings
    /// The onboarding's "restore from a backup" (P6).
    case onboarding
    /// A `.scbackup` opened from Files, Mail, AirDrop…
    case openFile = "open_file"
}

/// One import flow on screen.
struct BackupImportRequest: Identifiable, Equatable {
    let id = UUID()
    let source: BackupImportSource
    /// A received file to open right away; `nil` starts on "Choose file".
    let fileURL: URL?
}

/// Presents the backup import flow over the whole app (it is a sheet with
/// its own navigation, so Settings, an incoming file and, later, the
/// onboarding open the same flow). Plan `full-backup.md` §5.2, §5.4.
///
/// The root view hosts it (`.backupImportHost()`); callers only ask.
@MainActor
final class BackupImportPresenter: ObservableObject {

    static let shared = BackupImportPresenter()

    /// The flow on screen, or `nil`.
    @Published var request: BackupImportRequest?
    /// An incoming backup while the flag is OFF: "Backups are not available
    /// yet".
    @Published var showsUnavailable = false

    /// A received file waiting for the app lock to open (nothing opens
    /// behind the lock screen, as for deep links).
    @Published private(set) var pendingIncoming: URL?

    /// The onboarding takes incoming backups while it is on screen (P6
    /// hook): it returns `true` when it opened the file itself.
    var onboardingHandler: ((URL) -> Bool)?

    private let featureFlags: FeatureFlags

    init(featureFlags: FeatureFlags = .shared) {
        self.featureFlags = featureFlags
    }

    /// Opens the flow on "Choose file".
    func present(source: BackupImportSource) {
        guard featureFlags.isEnabled(.fullBackup) else {
            Log.print.notice("[Backup] Import asked with the fullBackup flag OFF: ignored")
            return
        }
        request = BackupImportRequest(source: source, fileURL: nil)
    }

    /// A `.scbackup` opened from outside the app (`onOpenURL`): held until
    /// the app is unlocked (`openPendingIncoming()`).
    func receive(_ url: URL) {
        guard featureFlags.isEnabled(.fullBackup) else {
            Log.print.notice("[Backup] A backup file arrived with the fullBackup flag OFF")
            showsUnavailable = true
            return
        }
        Log.print.info("[Backup] A backup file arrived")
        pendingIncoming = url
    }

    /// The app is unlocked: the received file opens (in the onboarding when
    /// it is on screen, else in the import flow).
    func openPendingIncoming() {
        guard let url = pendingIncoming else { return }
        pendingIncoming = nil
        if let onboardingHandler, onboardingHandler(url) {
            return
        }
        request = BackupImportRequest(source: .openFile, fileURL: url)
    }

    func dismiss() {
        request = nil
    }
}
