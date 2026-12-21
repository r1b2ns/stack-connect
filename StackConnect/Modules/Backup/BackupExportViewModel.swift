import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol BackupExportViewModelProtocol: ObservableObject {
    var uiState: BackupExportUiState { get set }
    /// Reads the accounts (every one selected by default).
    func load() async
    func toggleAccount(id: String)
    func selectAllAccounts()
    func deselectAllAccounts()
    func toggleDataItem(_ item: BackupExportDataItem)
    func setPasswordProtection(_ isOn: Bool)
    /// Fills both password fields with a strong random password and shows it.
    func generatePassword()
    /// The generated password was copied (tracked only).
    func didCopyPassword()
    /// "Export N items": asks first when a selected account has no
    /// credentials, else builds the file.
    func export() async
    /// Missing credentials alert: export without those accounts.
    func exportWithoutMissingAccounts() async
    /// Missing credentials alert: the first of those accounts, to open its
    /// settings and connect it again (`nil` when there is none).
    func reconnectMissingAccount() -> AccountModel?
    /// Missing credentials alert: Cancel.
    func cancelMissingCredentials()
    /// Write failure alert: Try again.
    func retryExport() async
    func dismissAlert()
    /// The share sheet went away; `completed` when the file was saved or
    /// sent somewhere.
    func shareFinished(completed: Bool)
    /// "Share" again after the file was not saved.
    func shareAgain()
    /// "Done": the temporary file is deleted.
    func finish()
    /// The screen went away: a file still in the temporary folder is deleted.
    func discardFile()
}

// MARK: - Data items

/// The "Data and settings" rows of the export screen. "Favorites and
/// archived" exports two sections (annotations and the repositories' flags).
enum BackupExportDataItem: String, CaseIterable, Identifiable, Hashable, Sendable {
    case projects
    case home
    case favorites
    case push
    case authenticator
    case preferences

    var id: String { rawValue }

    /// What the Authenticator's secrets are: device-only by design, so
    /// unchecked by default (plan D2).
    static let defaultSelection: Set<BackupExportDataItem> = Set(allCases).subtracting([.authenticator])

    var sections: [BackupSection] {
        switch self {
        case .projects:      return [.projects]
        case .home:          return [.home]
        case .favorites:     return [.annotations, .codeRepositories]
        case .push:          return [.push]
        case .authenticator: return [.authenticator]
        case .preferences:   return [.preferences]
        }
    }

    var systemImage: String {
        switch self {
        case .projects:      return "square.stack.3d.up.fill"
        case .home:          return "square.grid.2x2.fill"
        case .favorites:     return "star.fill"
        case .push:          return "bell.badge.fill"
        case .authenticator: return "lock.shield.fill"
        case .preferences:   return "gearshape.fill"
        }
    }

    var title: String {
        switch self {
        case .projects:
            return String(localized: "backup.export.data.projects", defaultValue: "Projects", comment: "Backup export: data row for the projects.")
        case .home:
            return String(localized: "backup.export.data.home", defaultValue: "Home", comment: "Backup export: data row for the Home and Now layout.")
        case .favorites:
            return String(localized: "backup.export.data.favorites", defaultValue: "Favorites and archived", comment: "Backup export: data row for favorite and archived apps and repositories.")
        case .push:
            return String(localized: "backup.export.data.push", defaultValue: "Push", comment: "Backup export: data row for the push notification settings.")
        case .authenticator:
            return String(localized: "backup.export.data.authenticator", defaultValue: "Authenticator", comment: "Backup export: data row for the Authenticator codes.")
        case .preferences:
            return String(localized: "backup.export.data.preferences", defaultValue: "Preferences", comment: "Backup export: data row for the app settings.")
        }
    }

    var summary: String {
        switch self {
        case .projects:
            return String(localized: "backup.export.data.projects.summary", defaultValue: "Groups, items and the icon of each project", comment: "Backup export: one-line summary of the Projects row.")
        case .home:
            return String(localized: "backup.export.data.home.summary", defaultValue: "Widgets and their order. Replaces the Home on the new iPhone", comment: "Backup export: one-line summary of the Home row.")
        case .favorites:
            return String(localized: "backup.export.data.favorites.summary", defaultValue: "Apps, projects and repositories you pinned or archived", comment: "Backup export: one-line summary of the Favorites and archived row.")
        case .push:
            return String(localized: "backup.export.data.push.summary", defaultValue: "Alert categories and the repositories you follow", comment: "Backup export: one-line summary of the Push row.")
        case .authenticator:
            return String(localized: "backup.export.data.authenticator.summary", defaultValue: "Two-factor codes, secrets included. Off by default", comment: "Backup export: one-line summary of the Authenticator row.")
        case .preferences:
            return String(localized: "backup.export.data.preferences.summary", defaultValue: "App lock, privacy, reply templates and more", comment: "Backup export: one-line summary of the Preferences row.")
        }
    }
}

// MARK: - UiState

/// One account of the "Accounts" list.
struct BackupExportAccountRow: Identifiable, Equatable {
    let account: AccountModel
    var isSelected: Bool

    var id: String { account.id }

    /// "App Store Connect · API Key · Developer".
    var subtitle: String {
        var parts = [account.providerType.displayName, account.connection.title]
        if let role = account.displayedRole { parts.append(role.displayName) }
        return parts.joined(separator: " · ")
    }
}

/// The file created, as the done screen shows it.
struct BackupExportDone: Equatable {
    let fileURL: URL
    let accountCount: Int
    let dataItems: [BackupExportDataItem]
    let isPasswordProtected: Bool
    let byteCount: Int

    var fileName: String { fileURL.lastPathComponent }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
    }
}

enum BackupExportPhase: Equatable {
    case loading
    case form
    case exporting
    case done(BackupExportDone)
}

enum BackupExportAlert: Identifiable, Equatable {
    /// Selected accounts without credentials: they can't go in the file.
    case missingCredentials([AccountModel])
    /// The file could not be created.
    case writeFailed

    var id: String {
        switch self {
        case .missingCredentials: return "missingCredentials"
        case .writeFailed:        return "writeFailed"
        }
    }
}

/// Where the created file is.
enum BackupShareState: Equatable {
    /// The share sheet is up (or about to be).
    case sharing
    /// Saved or sent somewhere: the temporary file is gone.
    case saved
    /// The share sheet closed without saving it anywhere.
    case notSaved
}

/// A share sheet request for the created file.
struct BackupShareRequest: Identifiable, Equatable {
    let id = UUID()
    let fileURL: URL
}

struct BackupExportUiState: Equatable {
    var phase: BackupExportPhase = .loading
    var accounts: [BackupExportAccountRow] = []
    var selectedData: Set<BackupExportDataItem> = BackupExportDataItem.defaultSelection
    var protectWithPassword = true
    var password = ""
    var confirmPassword = ""
    /// Shown in clear after "Generate strong password".
    var generatedPassword: String?
    var alert: BackupExportAlert?
    var shareRequest: BackupShareRequest?
    var shareState: BackupShareState = .sharing
    /// The onboarding profile: always in the backup when set, shown read-only.
    var profile: OnboardingProfile?
    /// The app-blocking progress while `phase == .exporting`.
    var progress: BackupProgressUiState?

    var selectedAccountCount: Int { accounts.filter(\.isSelected).count }
    var allAccountsSelected: Bool { !accounts.isEmpty && accounts.allSatisfy(\.isSelected) }
    /// "Export N items": accounts plus data rows.
    var itemCount: Int { selectedAccountCount + selectedData.count }
    var passwordStrength: PasswordStrength { PasswordStrength.evaluate(password) }
    /// Both fields filled in and different.
    var passwordsMismatch: Bool {
        protectWithPassword && !password.isEmpty && !confirmPassword.isEmpty && password != confirmPassword
    }

    var isPasswordReady: Bool {
        !protectWithPassword || (!password.isEmpty && password == confirmPassword)
    }

    var canExport: Bool {
        phase == .form && itemCount > 0 && isPasswordReady
    }
}

// MARK: - Implementation

@MainActor
final class BackupExportViewModel: BackupExportViewModelProtocol {

    @Published var uiState = BackupExportUiState()

    private let storage: PersistentStorable
    private let credentialsReader: BackupCredentialsReading
    private let exporter: BackupExporting
    private let lastExportStore: BackupLastExportStoring
    /// The app's preferences, for the profile line.
    private let preferences: KeyStorable
    private let analytics: AnalyticsTracking
    private let passwordGenerator: () -> String
    private let removeFile: (URL) -> Void
    private let now: () -> Date
    private let stepPause: TimeInterval
    private let sleep: @MainActor (TimeInterval) async -> Void

    /// Accounts left out by "Export without them" (kept for Try again).
    private var excludedAccountIds: Set<String> = []
    /// Accounts of the last missing credentials alert. Kept apart from
    /// `uiState.alert` because SwiftUI dismisses the alert (clearing it
    /// through the `isPresented` binding) before an async button action runs.
    private var missingAccounts: [AccountModel] = []
    /// The created file while it is still in the temporary folder.
    private var pendingFileURL: URL?

    init(
        storage: PersistentStorable? = nil,
        credentialsReader: BackupCredentialsReading? = nil,
        exporter: BackupExporting? = nil,
        lastExportStore: BackupLastExportStoring? = nil,
        preferences: KeyStorable? = nil,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        passwordGenerator: @escaping () -> String = { AccountCrypto.generateStrongPassword() },
        removeFile: @escaping (URL) -> Void = { try? FileManager.default.removeItem(at: $0) },
        now: @escaping () -> Date = Date.init,
        stepPause: TimeInterval = BackupProgressPacing.stepPause,
        sleep: @escaping @MainActor (TimeInterval) async -> Void = BackupProgressPacing.sleep
    ) {
        let resolvedStorage: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.storage = resolvedStorage
        self.credentialsReader = credentialsReader ?? BackupExporter.liveCredentialsReader()
        self.exporter = exporter ?? BackupExporter.live(storage: resolvedStorage)
        self.lastExportStore = lastExportStore ?? BackupLastExportStore()
        self.preferences = preferences ?? UserDefaultsStorable()
        self.analytics = analytics
        self.passwordGenerator = passwordGenerator
        self.removeFile = removeFile
        self.now = now
        self.stepPause = stepPause
        self.sleep = sleep
    }

    // MARK: Load and selection

    func load() async {
        guard uiState.phase == .loading else { return }
        uiState.profile = preferences.string(forKey: OnboardingProfile.storageKey).flatMap(OnboardingProfile.init(rawValue:))
        do {
            let accounts = try await storage.fetchAll(AccountModel.self)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            uiState.accounts = accounts.map { BackupExportAccountRow(account: $0, isSelected: true) }
        } catch {
            Log.print.error("[Backup] Accounts not read for the export: \(error.localizedDescription, privacy: .public)")
            uiState.accounts = []
        }
        uiState.phase = .form
    }

    func toggleAccount(id: String) {
        guard let index = uiState.accounts.firstIndex(where: { $0.id == id }) else { return }
        uiState.accounts[index].isSelected.toggle()
    }

    func selectAllAccounts() {
        analytics.track(.buttonTap(.selectAll, on: .backupExport))
        setAllAccounts(selected: true)
    }

    func deselectAllAccounts() {
        analytics.track(.buttonTap(.selectNone, on: .backupExport))
        setAllAccounts(selected: false)
    }

    private func setAllAccounts(selected: Bool) {
        for index in uiState.accounts.indices {
            uiState.accounts[index].isSelected = selected
        }
    }

    func toggleDataItem(_ item: BackupExportDataItem) {
        if uiState.selectedData.contains(item) {
            uiState.selectedData.remove(item)
        } else {
            uiState.selectedData.insert(item)
        }
    }

    // MARK: Password

    func setPasswordProtection(_ isOn: Bool) {
        guard uiState.protectWithPassword != isOn else { return }
        analytics.track(.buttonTap(.toggleBackupPassword, on: .backupExport, parameters: [AnalyticsParameterKey.enabled: .bool(isOn)]))
        uiState.protectWithPassword = isOn
    }

    func generatePassword() {
        analytics.track(.buttonTap(.generatePassword, on: .backupExport))
        let generated = passwordGenerator()
        uiState.password = generated
        uiState.confirmPassword = generated
        uiState.generatedPassword = generated
    }

    func didCopyPassword() {
        analytics.track(.buttonTap(.copyPassword, on: .backupExport))
    }

    // MARK: Export

    func export() async {
        guard uiState.canExport else { return }
        analytics.track(.buttonTap(.export, on: .backupExport))
        excludedAccountIds = []
        let missing = selectedAccounts().filter { credentialsReader.credentials(for: $0) == .missing }
        if !missing.isEmpty {
            Log.print.notice("[Backup] \(missing.count) selected account(s) have no credentials")
            missingAccounts = missing
            uiState.alert = .missingCredentials(missing)
            return
        }
        await runExport()
    }

    func exportWithoutMissingAccounts() async {
        let missing = takeMissingAccounts()
        guard !missing.isEmpty else { return }
        analytics.track(.buttonTap(.exportWithoutMissing, on: .backupExport))
        excludedAccountIds = Set(missing.map(\.id))
        await runExport()
    }

    func reconnectMissingAccount() -> AccountModel? {
        let missing = takeMissingAccounts()
        guard !missing.isEmpty else { return nil }
        analytics.track(.buttonTap(.reconnectAccount, on: .backupExport))
        trackCancelled()
        return missing.first
    }

    func cancelMissingCredentials() {
        guard !takeMissingAccounts().isEmpty else { return }
        analytics.track(.buttonTap(.cancel, on: .backupExport))
        trackCancelled()
    }

    /// The accounts of the missing credentials alert, consumed once; also
    /// clears the alert.
    private func takeMissingAccounts() -> [AccountModel] {
        let missing = missingAccounts
        missingAccounts = []
        uiState.alert = nil
        return missing
    }

    func retryExport() async {
        analytics.track(.buttonTap(.tryAgain, on: .backupExport))
        uiState.alert = nil
        await runExport()
    }

    func dismissAlert() {
        uiState.alert = nil
    }

    private func runExport() async {
        let request = makeRequest()
        let dataItems = BackupExportDataItem.allCases.filter(uiState.selectedData.contains)
        guard !request.selection.sections.isEmpty else {
            // Every selected account was left out and no data is selected.
            uiState.phase = .form
            return
        }
        uiState.progress = makeProgress(for: request, dataItemCount: dataItems.count)
        uiState.phase = .exporting
        do {
            let result = try await exportShowingProgress(request)
            uiState.progress = nil
            pendingFileURL = result.fileURL
            let done = BackupExportDone(
                fileURL: result.fileURL,
                accountCount: result.summary.exportedAccountIds.count,
                dataItems: dataItems,
                isPasswordProtected: request.isPasswordProtected,
                byteCount: result.byteCount
            )
            uiState.phase = .done(done)
            uiState.shareState = .sharing
            uiState.shareRequest = BackupShareRequest(fileURL: result.fileURL)
            analytics.track(.action(.exportBackup, on: .backupExport, result: .success,
                                    parameters: parameters(for: request, accountCount: done.accountCount)))
        } catch {
            uiState.progress = nil
            uiState.phase = .form
            uiState.alert = .writeFailed
            var parameters = parameters(for: request, accountCount: request.selection.accountIds?.count ?? 0)
            parameters[AnalyticsParameterKey.errorCategory] = .string(Self.errorCategory(for: error).rawValue)
            analytics.track(.action(.exportBackup, on: .backupExport, result: .failure, parameters: parameters))
        }
    }

    // MARK: Progress

    /// Runs the export and moves the progress screen with its events, each
    /// finished step shown at least `stepPause`.
    private func exportShowingProgress(_ request: BackupExportRequest) async throws -> BackupExportResult {
        let (events, continuation) = AsyncStream.makeStream(of: BackupExportEvent.self)
        let exporter = self.exporter
        let task = Task { @MainActor () -> Result<BackupExportResult, Error> in
            defer { continuation.finish() }
            do {
                return .success(try await exporter.export(request, progress: { continuation.yield($0) }))
            } catch {
                return .failure(error)
            }
        }
        for await event in events {
            await show(event)
        }
        return try await task.value.get()
    }

    private func show(_ event: BackupExportEvent) async {
        switch event {
        case .started(let step):
            uiState.progress?.update(step.rawValue, state: .active)
        case .finished(let step, let count, _):
            let detail = step == .accounts
                ? BackupProgressCopy.exportDetail(of: .accounts, accountCount: count, fileName: "")
                : nil
            uiState.progress?.update(step.rawValue, state: .done, detail: detail)
            await sleep(stepPause)
        }
    }

    private func makeProgress(for request: BackupExportRequest, dataItemCount: Int) -> BackupProgressUiState {
        let accountCount = request.selection.sections.contains(.accounts) ? (request.selection.accountIds?.count ?? 0) : 0
        let fileName = BackupFileType.fileName(for: now())
        let steps = BackupExportStep.steps(for: request.selection.sections).map { step in
            StackBlockingTaskStep(
                id: step.rawValue,
                title: BackupProgressCopy.exportTitle(of: step, passwordProtected: request.isPasswordProtected),
                detail: BackupProgressCopy.exportDetail(of: step, accountCount: accountCount, fileName: fileName)
            )
        }
        var parts: [String] = []
        if accountCount > 0 { parts.append(BackupProgressCopy.accountCount(accountCount)) }
        if dataItemCount > 0 { parts.append(BackupProgressCopy.itemCount(dataItemCount)) }
        parts.append(request.isPasswordProtected ? BackupProgressCopy.passwordProtected : BackupProgressCopy.noPassword)
        return BackupProgressUiState(
            kind: .export,
            eyebrow: BackupProgressCopy.eyebrow,
            title: BackupProgressCopy.exportTitle,
            subtitle: parts.joined(separator: " · "),
            steps: steps
        )
    }

    /// The accounts to export (minus those left out), or every account when
    /// none is selected (then the accounts section is left out and the
    /// other sections keep every account's data).
    private func makeRequest() -> BackupExportRequest {
        let accountIds = Set(selectedAccounts().map(\.id)).subtracting(excludedAccountIds)
        var sections = Set(uiState.selectedData.flatMap(\.sections))
        if !accountIds.isEmpty { sections.insert(.accounts) }
        let selection = BackupSelection(sections: sections, accountIds: accountIds.isEmpty ? nil : accountIds)
        return BackupExportRequest(selection: selection, password: uiState.protectWithPassword ? uiState.password : nil)
    }

    private func selectedAccounts() -> [AccountModel] {
        uiState.accounts.filter(\.isSelected).map(\.account)
    }

    // MARK: Share and finish

    func shareFinished(completed: Bool) {
        uiState.shareRequest = nil
        if completed {
            lastExportStore.recordExport(at: now())
            uiState.shareState = .saved
            deletePendingFile()
            Log.print.info("[Backup] The backup file was shared")
        } else {
            uiState.shareState = .notSaved
        }
    }

    func shareAgain() {
        guard case .done(let done) = uiState.phase, pendingFileURL != nil else { return }
        analytics.track(.buttonTap(.share, on: .backupExport))
        uiState.shareState = .sharing
        uiState.shareRequest = BackupShareRequest(fileURL: done.fileURL)
    }

    func finish() {
        analytics.track(.buttonTap(.done, on: .backupExport))
        deletePendingFile()
    }

    func discardFile() {
        deletePendingFile()
    }

    private func deletePendingFile() {
        guard let url = pendingFileURL else { return }
        pendingFileURL = nil
        removeFile(url)
    }

    // MARK: Analytics

    private func trackCancelled() {
        let request = makeRequest()
        analytics.track(.action(.exportBackup, on: .backupExport, result: .cancelled,
                                parameters: parameters(for: request, accountCount: request.selection.accountIds?.count ?? 0)))
    }

    /// Never names nor ids: the password choice, the section keys and a
    /// bucketed account count.
    private func parameters(for request: BackupExportRequest, accountCount: Int) -> [String: AnalyticsValue] {
        let sections = BackupSection.allCases.filter(request.selection.sections.contains).map(\.rawValue)
        return [
            AnalyticsParameterKey.password: .string(request.isPasswordProtected ? "yes" : "no"),
            AnalyticsParameterKey.sections: .string(sections.joined(separator: ",")),
            AnalyticsParameterKey.accountsBucket: .string(AnalyticsCountBucket(count: accountCount).rawValue)
        ]
    }

    static func errorCategory(for error: Error) -> AnalyticsErrorCategory {
        switch error as? BackupExportError {
        case .readFailed, .writeFailed:
            return .storage
        case .nothingSelected:
            return .validation
        case .serializationFailed, .encryptionFailed, nil:
            return .unknown
        }
    }
}
