import Foundation

/// When the last backup was saved somewhere (a completed share), for the
/// "Last backup: <date>" line of Settings › Backup. Kept in the app's
/// preferences (`backup.lastExportAt`); never itself part of a backup.
@MainActor
protocol BackupLastExportStoring {
    var lastExportAt: Date? { get }
    func recordExport(at date: Date)
}

/// `BackupLastExportStoring` over the app's preferences store.
@MainActor
struct BackupLastExportStore: BackupLastExportStoring {

    static let storageKey = "backup.lastExportAt"

    private let preferences: KeyStorable

    init(preferences: KeyStorable = UserDefaultsStorable()) {
        self.preferences = preferences
    }

    var lastExportAt: Date? {
        preferences.double(forKey: Self.storageKey).map(Date.init(timeIntervalSince1970:))
    }

    func recordExport(at date: Date) {
        preferences.set(date.timeIntervalSince1970, forKey: Self.storageKey)
    }
}
