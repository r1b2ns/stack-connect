import Foundation

/// The backup progress screens' words. Never names the push relay's host:
/// it is "StackConnect's push service".
enum BackupProgressCopy {

    // MARK: - Header

    static var eyebrow: String {
        String(localized: "backup.progress.eyebrow", defaultValue: "Full backup",
               comment: "Backup progress screens: small heading above the title. Shown in capitals.")
    }

    static func itemCount(_ count: Int) -> String {
        String(localized: "backup.progress.itemCount", defaultValue: "\(count) items",
               comment: "Backup progress screens: how many data sections (projects, Home, preferences…) the backup carries; the argument is the number.")
    }

    static func accountCount(_ count: Int) -> String {
        String(localized: "backup.progress.accountCount", defaultValue: "\(count) accounts",
               comment: "Backup progress screens: how many accounts the backup carries; the argument is the number.")
    }

    // MARK: - Export

    static var exportTitle: String {
        String(localized: "backup.export.progress.title", defaultValue: "Exporting the backup",
               comment: "Backup export progress: title while the file is made.")
    }

    static var passwordProtected: String {
        String(localized: "backup.export.progress.protected", defaultValue: "password protected",
               comment: "Backup export progress: end of the subtitle when the file gets a password (after the counts, lowercase).")
    }

    static var noPassword: String {
        String(localized: "backup.export.progress.noPassword", defaultValue: "no password",
               comment: "Backup export progress: end of the subtitle when the file has no password (after the counts, lowercase).")
    }

    static func exportTitle(of step: BackupExportStep, passwordProtected: Bool) -> String {
        switch step {
        case .accounts:
            return String(localized: "backup.export.progress.accounts", defaultValue: "Reading the accounts", comment: "Backup export progress: step title.")
        case .projects:
            return String(localized: "backup.export.progress.projects", defaultValue: "Reading the projects", comment: "Backup export progress: step title.")
        case .home:
            return String(localized: "backup.export.progress.home", defaultValue: "Reading the Home", comment: "Backup export progress: step title (the Home tab's widgets).")
        case .favorites:
            return String(localized: "backup.export.progress.favorites", defaultValue: "Reading favorites and archived", comment: "Backup export progress: step title.")
        case .push:
            return String(localized: "backup.export.progress.push", defaultValue: "Reading push", comment: "Backup export progress: step title (push alert settings).")
        case .authenticator:
            return String(localized: "backup.export.progress.authenticator", defaultValue: "Reading the Authenticator", comment: "Backup export progress: step title (the one-time code accounts).")
        case .preferences:
            return String(localized: "backup.export.progress.preferences", defaultValue: "Reading the preferences", comment: "Backup export progress: step title.")
        case .encrypting:
            return passwordProtected
                ? String(localized: "backup.export.progress.encryptingPassword", defaultValue: "Encrypting with your password", comment: "Backup export progress: step title when the file gets a password.")
                : String(localized: "backup.export.progress.encrypting", defaultValue: "Encrypting", comment: "Backup export progress: step title when the file has no password.")
        case .saving:
            return String(localized: "backup.export.progress.saving", defaultValue: "Saving the file", comment: "Backup export progress: step title.")
        }
    }

    /// `fileName`: the saving step's detail.
    static func exportDetail(of step: BackupExportStep, accountCount: Int, fileName: String) -> String {
        switch step {
        case .accounts:
            return String(localized: "backup.export.progress.accounts.detail", defaultValue: "\(accountCount) accounts and their Keychain credentials",
                          comment: "Backup export progress: detail of the accounts step; the argument is how many accounts.")
        case .projects:
            return String(localized: "backup.export.progress.projects.detail", defaultValue: "Projects and groups, with their icons", comment: "Backup export progress: detail of the projects step.")
        case .home:
            return String(localized: "backup.export.progress.home.detail", defaultValue: "Widget layout and account groups", comment: "Backup export progress: detail of the Home step.")
        case .favorites:
            return favoritesDetail
        case .push:
            return String(localized: "backup.export.progress.push.detail", defaultValue: "Followed repositories and alert categories", comment: "Backup export progress: detail of the push step.")
        case .authenticator:
            return authenticatorDetail
        case .preferences:
            return preferencesDetail
        case .encrypting:
            return String(localized: "backup.export.progress.encrypting.detail", defaultValue: "AES-256. This can take a few seconds",
                          comment: "Backup export progress: detail of the encrypting step.")
        case .saving:
            return fileName
        }
    }

    // MARK: - Import

    static var importTitle: String {
        String(localized: "backup.import.progress.title", defaultValue: "Importing the backup",
               comment: "Backup import progress: title while the backup is written to this iPhone.")
    }

    static func importAccountsEyebrow(_ current: Int, of total: Int) -> String {
        String(localized: "backup.import.progress.eyebrow.accounts", defaultValue: "Importing accounts · \(current) of \(total)",
               comment: "Backup import progress: small heading above the title while accounts are imported; which account of how many. Shown in capitals.")
    }

    static func backupFrom(_ date: String) -> String {
        String(localized: "backup.import.progress.from", defaultValue: "Backup from \(date)",
               comment: "Backup import progress: start of the subtitle; the argument is the backup's date.")
    }

    static func importTitle(of step: BackupImportStep) -> String {
        switch step {
        case .preparing:
            return String(localized: "backup.import.progress.preparing", defaultValue: "Preparing", comment: "Backup import progress: step title.")
        case .accounts:
            return String(localized: "backup.import.progress.accounts", defaultValue: "Importing the accounts", comment: "Backup import progress: step title.")
        case .favorites:
            return String(localized: "backup.import.progress.favorites", defaultValue: "Favorites and archived", comment: "Backup import progress: step title.")
        case .projects:
            return String(localized: "backup.import.progress.projects", defaultValue: "Projects", comment: "Backup import progress: step title.")
        case .home:
            return String(localized: "backup.import.progress.home", defaultValue: "Home", comment: "Backup import progress: step title (the Home tab's widgets).")
        case .push:
            return String(localized: "backup.import.progress.push", defaultValue: "Push", comment: "Backup import progress: step title (push alert settings).")
        case .authenticator:
            return String(localized: "backup.import.progress.authenticator", defaultValue: "Authenticator", comment: "Backup import progress: step title (the one-time code accounts).")
        case .preferences:
            return String(localized: "backup.import.progress.preferences", defaultValue: "Preferences", comment: "Backup import progress: step title.")
        case .finishing:
            return String(localized: "backup.import.progress.finishing", defaultValue: "Updating StackConnect", comment: "Backup import progress: step title, the last one.")
        }
    }

    static func importDetail(of step: BackupImportStep) -> String {
        switch step {
        case .preparing:
            return String(localized: "backup.import.progress.preparing.detail", defaultValue: "Checking what is already on this iPhone", comment: "Backup import progress: detail of the preparing step.")
        case .accounts:
            return String(localized: "backup.import.progress.accounts.detail", defaultValue: "Credentials go to the Keychain", comment: "Backup import progress: detail of the accounts step before it runs.")
        case .favorites:
            return favoritesDetail
        case .projects:
            return String(localized: "backup.import.progress.projects.detail", defaultValue: "Projects and groups, with their icons", comment: "Backup import progress: detail of the projects step.")
        case .home:
            return String(localized: "backup.import.progress.home.detail", defaultValue: "Replaces the current layout", comment: "Backup import progress: detail of the Home step; the backup's Home replaces this iPhone's.")
        case .push:
            return String(localized: "backup.import.progress.push.detail", defaultValue: "Followed repositories and alerts", comment: "Backup import progress: detail of the push step before it runs.")
        case .authenticator:
            return authenticatorDetail
        case .preferences:
            return preferencesDetail
        case .finishing:
            return String(localized: "backup.import.progress.finishing.detail", defaultValue: "Accounts start syncing", comment: "Backup import progress: detail of the last step.")
        }
    }

    static func importingAccount(_ current: Int, of total: Int) -> String {
        String(localized: "backup.import.progress.accounts.running", defaultValue: "Account \(current) of \(total) · credentials in the Keychain",
               comment: "Backup import progress: detail of the accounts step while it runs; which account of how many.")
    }

    static func notImported(_ name: String, failure: BackupImportFailure) -> String {
        switch failure {
        case .invalidCredentials:
            return String(localized: "backup.import.progress.accounts.invalid", defaultValue: "\(name) was not imported: the keys in the backup are not valid",
                          comment: "Backup import progress: the accounts step ended with a warning; the argument is the account's name.")
        case .storage:
            return String(localized: "backup.import.progress.accounts.notSaved", defaultValue: "\(name) was not imported: it could not be saved",
                          comment: "Backup import progress: the accounts step ended with a warning; the argument is the account's name.")
        }
    }

    static var someNotImported: String {
        String(localized: "backup.import.progress.accounts.someFailed", defaultValue: "Some accounts were not imported",
               comment: "Backup import progress: the accounts step ended with a warning, more than one account failed.")
    }

    static var sectionFailed: String {
        String(localized: "backup.import.result.storageFailed", defaultValue: "Could not be saved on this iPhone",
               comment: "Backup import result: why an item was not imported.")
    }

    static func pushDetail(_ state: BackupPushRestoreState) -> String {
        switch state {
        case .on:
            return String(localized: "backup.import.progress.push.on", defaultValue: "Alerts are on", comment: "Backup import progress: push step, every hook was made again.")
        case .waitingForSync:
            return String(localized: "backup.import.progress.push.sync", defaultValue: "Some alerts wait for their accounts to sync", comment: "Backup import progress: push step, some hooks wait for the first sync.")
        case .waitingForPermission:
            return String(localized: "backup.import.progress.push.permission", defaultValue: "Waits for notification permission", comment: "Backup import progress: push step, the alerts wait for the notification permission.")
        case .waitingForSubscription:
            return String(localized: "backup.import.progress.push.subscription", defaultValue: "Waits for an active subscription", comment: "Backup import progress: push step, the alerts wait for an active StackConnect Push subscription.")
        case .waitingForService:
            return String(localized: "backup.import.progress.push.service", defaultValue: "Waits for StackConnect's push service", comment: "Backup import progress: push step, the subscription could not be checked (offline).")
        }
    }

    // MARK: - Account statuses

    static var importing: String {
        String(localized: "backup.import.progress.status.importing", defaultValue: "Importing…", comment: "Backup import progress: status of the account being imported.")
    }

    static var imported: String {
        String(localized: "backup.import.progress.status.imported", defaultValue: "Imported", comment: "Backup import progress: status of an imported account.")
    }

    static var replaced: String {
        String(localized: "backup.import.progress.status.replaced", defaultValue: "Replaced", comment: "Backup import progress: status of an account that replaced the one already on this iPhone.")
    }

    static var importedSignIn: String {
        String(localized: "backup.import.progress.status.signIn", defaultValue: "Imported · sign in", comment: "Backup import progress: status of a personal login account, imported without its sign-in.")
    }

    static var skipped: String {
        String(localized: "backup.import.progress.status.skipped", defaultValue: "Skipped", comment: "Backup import progress: status of an account already here that the user chose to skip.")
    }

    static func failed(_ failure: BackupImportFailure) -> String {
        switch failure {
        case .invalidCredentials:
            return String(localized: "backup.import.progress.status.invalid", defaultValue: "Failed · keys not valid", comment: "Backup import progress: status of an account whose keys in the backup are not valid.")
        case .storage:
            return String(localized: "backup.import.progress.status.notSaved", defaultValue: "Failed · not saved", comment: "Backup import progress: status of an account that could not be saved.")
        }
    }

    // MARK: - Shared details

    private static var favoritesDetail: String {
        String(localized: "backup.progress.favorites.detail", defaultValue: "Apps, repositories and menu order", comment: "Backup progress screens: detail of the favorites and archived step.")
    }

    private static var authenticatorDetail: String {
        String(localized: "backup.progress.authenticator.detail", defaultValue: "Codes and their secrets", comment: "Backup progress screens: detail of the Authenticator step.")
    }

    private static var preferencesDetail: String {
        String(localized: "backup.progress.preferences.detail", defaultValue: "App lock, checklist and saved replies", comment: "Backup progress screens: detail of the preferences step.")
    }
}
