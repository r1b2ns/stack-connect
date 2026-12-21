import Combine
import Foundation

/// Where a backup import started (`source` of `import_backup`). Raw values
/// are analytics values: never rename one.
enum BackupImportSource: String, Sendable {
    /// Settings › Backup › Import backup.
    case settings
    /// The onboarding's "Already a user: restore from a backup".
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

/// Opens the import flow on "Choose file" (the onboarding's restore button).
@MainActor
protocol BackupImportRequesting: AnyObject {
    func present(source: BackupImportSource)
}

/// Presents the backup import flow over the whole app (it is a sheet with
/// its own navigation, so Settings, an incoming file and the onboarding open
/// the same flow). Plan `full-backup.md` §5.2, §5.4, §7.
///
/// Who shows it: the root view (`.backupImportHost()`), or the onboarding
/// while it is on screen or about to be (a sheet can't show over its full
/// screen cover from the root). Callers only ask.
@MainActor
final class BackupImportPresenter: ObservableObject, BackupImportRequesting {

    static let shared = BackupImportPresenter()

    /// The flow on screen, or `nil`.
    @Published var request: BackupImportRequest?
    /// An incoming backup while the flag is OFF: "Backups are not available
    /// yet".
    @Published var showsUnavailable = false

    /// A received file waiting for the app lock to open (nothing opens
    /// behind the lock screen, as for deep links).
    @Published private(set) var pendingIncoming: URL?

    /// The onboarding is pending at launch (its launch notice will show
    /// it): the root leaves the flow to it.
    @Published var isOnboardingExpected = false
    /// The onboarding is on screen: it hosts the flow.
    @Published private(set) var isOnboardingOnScreen = false

    /// What the last import wrote, until the onboarding reads it
    /// (`takeLastImport()`). Only a successful import is kept.
    private(set) var lastImport: BackupImportReport?

    /// The onboarding hosts the flow (and the "not available" alert).
    var hostsInOnboarding: Bool { isOnboardingOnScreen || isOnboardingExpected }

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
        // The root and the onboarding both listen for files: one delivery.
        guard url != pendingIncoming, url != request?.fileURL else { return }
        Log.print.info("[Backup] A backup file arrived")
        pendingIncoming = url
    }

    /// The app is unlocked: the received file opens in the import flow
    /// (hosted by the onboarding when it is on screen or about to be).
    func openPendingIncoming() {
        guard let url = pendingIncoming else { return }
        pendingIncoming = nil
        request = BackupImportRequest(source: .openFile, fileURL: url)
    }

    func dismiss() {
        request = nil
    }

    // MARK: Onboarding

    func onboardingDidAppear() {
        isOnboardingOnScreen = true
        isOnboardingExpected = false
    }

    /// The onboarding ended (finished or skipped).
    func onboardingDidEnd() {
        isOnboardingOnScreen = false
        isOnboardingExpected = false
        lastImport = nil
    }

    /// A restore wrote something (the result screen calls it).
    func didImport(_ report: BackupImportReport) {
        lastImport = report
    }

    /// The last import, once: the onboarding goes on with it.
    func takeLastImport() -> BackupImportReport? {
        defer { lastImport = nil }
        return lastImport
    }
}
