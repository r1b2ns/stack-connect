import Foundation
import StackProtocols
import WidgetKit

// MARK: - Protocol

@MainActor
protocol AppDetailViewModelProtocol: ObservableObject {
    var uiState: AppDetailUiState { get set }
    func refresh() async
    func pullToRefresh() async
    func createVersions() async
    func deleteVersion(id: String) async
    func prepareCreatePlatform()
    func startSubmitForReview(_ version: AppStoreVersionModel) async
    func confirmPreSubmit() async
    func submitForReview(version: AppStoreVersionModel) async
    func cancelReview(version: AppStoreVersionModel) async
    func releaseVersion(_ version: AppStoreVersionModel) async
    func rejectVersion(_ version: AppStoreVersionModel) async
    func toggleFavorite() async
    func toggleArchive() async
}

// MARK: - UiState

struct AppDetailUiState {
    var app: AppModel
    var account: AccountModel
    var versions: [AppStoreVersionModel] = []
    var phasedByVersionId: [String: PhasedReleaseModel] = [:]
    var isLoading = false
    var syncError: String?

    /// Per-platform app icon URLs, derived from the most-recent build of each
    /// platform. Used to show each platform's real icon in its section when the
    /// app ships more than one platform (a single `app.iconUrl` can't represent
    /// several targets). Empty until builds are fetched.
    var platformIcons: [AppPlatform: String] = [:]

    /// The Revenue row (`RevenueAvailability`).
    var showsRevenue = false

    /// The Offer Codes row: the provider has the `offerCodes` capability and
    /// the app has auto-renewable subscriptions. Shown from the remembered
    /// answer (`OfferCodesAvailabilityRecord`) as soon as App Detail opens,
    /// then refreshed by a check that runs on its own, apart from the sync.
    /// Decided on each sync (best effort: hidden when the check fails).
    var showsOfferCodes = false

    // Version actions
    var isPerformingAction = false
    var actionError: String?
    var confirmAction: VersionAction?
    var toastMessage: ToastMessage?

    // Pre-submit checklist
    var isValidatingSubmit = false
    var preSubmitChecklist: PreSubmitChecklist?
    var preSubmitVersion: AppStoreVersionModel?
    var showPreSubmitSheet = false

    // Review issues
    var hasReviewIssues = false

    /// Why the Analytics row is shown disabled (an account added with email
    /// and password has no Analytics Reports, see `AccountFeature`), or `nil`
    /// when the account can open it.
    var analyticsUnavailableReason: String? {
        account.unavailableReason(for: .analyticsReports)
    }

    // Create Platform sheet
    var showCreatePlatform = false
    var selectedPlatforms: Set<AppPlatform> = []
    var newVersionString = "1.0.0"
    var isCreating = false
    var createError: String?

    var platformSections: [PlatformSection] {
        let grouped = Dictionary(grouping: versions) { $0.platform ?? .ios }
        return grouped
            .sorted { $0.key.displayName < $1.key.displayName }
            .map { PlatformSection(platform: $0.key, versions: Array($0.value.prefix(2))) }
    }
}

struct PlatformSection: Identifiable {
    let platform: AppPlatform
    let versions: [AppStoreVersionModel]
    var id: String { platform.rawValue }
}

enum VersionAction: Identifiable {
    case submitForReview(AppStoreVersionModel)
    case cancelReview(AppStoreVersionModel)
    case release(AppStoreVersionModel)
    case reject(AppStoreVersionModel)
    case delete(AppStoreVersionModel)

    var id: String {
        switch self {
        case .submitForReview(let v): return "submit-\(v.id)"
        case .cancelReview(let v):    return "cancel-\(v.id)"
        case .release(let v):         return "release-\(v.id)"
        case .reject(let v):          return "reject-\(v.id)"
        case .delete(let v):          return "delete-\(v.id)"
        }
    }

    var title: String {
        switch self {
        case .submitForReview: return String(localized: "Submit for Review")
        case .cancelReview:    return String(localized: "Cancel Review")
        case .release:         return String(localized: "Release Version")
        case .reject:          return String(localized: "Reject Version")
        case .delete:          return String(localized: "Delete Version")
        }
    }

    var message: String {
        switch self {
        case .submitForReview(let v):
            return String(localized: "Are you sure you want to submit version \(v.versionString ?? "–") for review?")
        case .cancelReview(let v):
            return String(localized: "Are you sure you want to cancel the review for version \(v.versionString ?? "–")?")
        case .release(let v):
            return String(localized: "Are you sure you want to release version \(v.versionString ?? "–") to the App Store?")
        case .reject(let v):
            return String(localized: "Are you sure you want to reject version \(v.versionString ?? "–")? This action cannot be undone.")
        case .delete(let v):
            return String(localized: "Are you sure you want to delete version \(v.versionString ?? "–")? This action cannot be undone.")
        }
    }

    var confirmLabel: String {
        switch self {
        case .submitForReview: return String(localized: "Submit")
        case .cancelReview:    return String(localized: "Cancel Review")
        case .release:         return String(localized: "Release")
        case .reject:          return String(localized: "Reject")
        case .delete:          return String(localized: "Delete")
        }
    }

    var isDestructive: Bool {
        switch self {
        case .submitForReview, .release: return false
        case .cancelReview, .reject, .delete: return true
        }
    }
}

// MARK: - Implementation

@MainActor
final class AppDetailViewModel: AppDetailViewModelProtocol {

    @Published var uiState: AppDetailUiState

    typealias OfferCodesConnectionFactory = (AppleCredentials) -> any AppleOfferCodesConnecting
    typealias AppConnectionFactory = (AppleCredentials) -> AppleAccountConnection

    private let storage: PersistentStorable
    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let offerCodesConnectionFactory: OfferCodesConnectionFactory
    private let appConnectionFactory: AppConnectionFactory
    private let now: () -> Date
    /// The Offer Codes check of the current sync, independent of it.
    private var offerCodesTask: Task<Void, Never>?

    init(
        app: AppModel,
        account: AccountModel,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        featureFlags: FeatureFlags = .shared,
        offerCodesConnectionFactory: @escaping OfferCodesConnectionFactory = { AppleAccountConnection(credentials: $0) },
        appConnectionFactory: @escaping AppConnectionFactory = { AppleAccountConnection(credentials: $0) },
        now: @escaping () -> Date = Date.init
    ) {
        self.uiState = AppDetailUiState(app: app, account: account)
        self.storage = storage ?? SwiftDataStorable.shared
        self.keychain = keychain
        self.analytics = analytics
        self.offerCodesConnectionFactory = offerCodesConnectionFactory
        self.appConnectionFactory = appConnectionFactory
        self.now = now
        self.uiState.showsRevenue = RevenueAvailability.isAvailable(for: account, featureFlags: featureFlags)
    }

    func refresh() async {
        _ = await sync()
    }

    /// Pull-to-refresh: same load as `refresh()`, tracked with its outcome.
    func pullToRefresh() async {
        let synced = await sync()
        track(.refresh, synced ? .success : .failure)
    }

    /// Loads cached data, then syncs from the API. Returns `true` when the API
    /// sync completed.
    private func sync() async -> Bool {
        let versionsLimit = 20

        // 0. Offer Codes row: the remembered answer first, then a check that
        // runs apart from the sync and publishes as soon as it returns.
        await loadStoredOfferCodesAvailability()
        if let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(self.uiState.account.id)") {
            offerCodesTask?.cancel()
            offerCodesTask = Task { [weak self] in
                await self?.refreshOfferCodesAvailability(credentials: credentials)
            }
        }

        // 1. Load cached versions from SwiftData FIRST (offline-first)
        do {
            let cached: [AppStoreVersionModel] = try await storage.fetchAll(AppStoreVersionModel.self)
            let appVersions = cached.filter {
                $0.appId == self.uiState.app.id
            }.sorted(by: {
                $0.versionString ?? "" > $1.versionString ?? ""
            })

            if !appVersions.isEmpty {
                uiState.versions = appVersions
                Log.print.info("[AppDetail] Loaded \(appVersions.count) cached versions for \(self.uiState.app.name)")
            }

            await loadCachedPhased(for: uiState.versions)
        } catch {
            Log.print.error("[AppDetail] Failed to load cached versions: \(error.localizedDescription)")
        }

        // 2. Load cached app data (icon, state, etc.)
        do {
            if let cachedApp: AppModel = try await storage.fetch(AppModel.self, id: "\(self.uiState.account.id).\(self.uiState.app.id)") {
                if let icon = cachedApp.iconUrl { uiState.app.iconUrl = icon }
                if let state = cachedApp.appStoreState { uiState.app.appStoreState = state }
                if let version = cachedApp.versionString { uiState.app.versionString = version }
                uiState.app.hasReviewPending = cachedApp.hasReviewPending
                uiState.app.isFavorite = cachedApp.isFavorite
            }
        } catch {
            Log.print.error("[AppDetail] Failed to load cached app: \(error.localizedDescription)")
        }

        // 3. Only show loading spinner if we have no cached data
        if uiState.versions.isEmpty {
            uiState.isLoading = true
        }

        // 4. Sync from API
        do {
            guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(self.uiState.account.id)") else {
                uiState.isLoading = false
                return false
            }

            let connection = appConnectionFactory(credentials)

            // Fetch versions + icon/state + review submissions + builds in parallel
            async let versionsResult = connection.fetchAppStoreVersions(appId: self.uiState.app.id, limit: versionsLimit)
            async let iconResult = connection.fetchIconUrl(appId: self.uiState.app.id)
            async let stateResult = connection.fetchAppStoreVersion(appId: self.uiState.app.id)
            async let submissionsResult = connection.fetchReviewSubmissions(appId: self.uiState.app.id)
            async let buildsResult = connection.fetchBuilds(appId: self.uiState.app.id, limit: 50)

            let versions = try await versionsResult
            let icon = await iconResult
            let state = (try? await stateResult) ?? (state: nil, version: nil)
            let submissions = (try? await submissionsResult) ?? []
            // Builds are best-effort: a failure must never abort the version sync.
            let builds = (try? await buildsResult) ?? []

            uiState.hasReviewIssues = submissions.contains { $0.state == "UNRESOLVED_ISSUES" }

            // Update app model
            if let icon { uiState.app.iconUrl = icon }
            if let s = state.state { uiState.app.appStoreState = AppStoreState(rawValue: s) }
            if let v = state.version { uiState.app.versionString = v }

            // Mark review pending flag based on current state
            uiState.app.hasReviewPending = uiState.app.appStoreState?.isReviewPending ?? false

            uiState.versions = versions
            // Derived/transient — recomputed each refresh, never persisted.
            uiState.platformIcons = Self.platformIcons(from: builds)

            await syncPhased(for: versions, connection: connection)

            // 5. Persist to SwiftData in a detached Task so a view dismissal mid-loop
            // (which cancels `.task`) doesn't truncate the writes.
            persistSync(app: uiState.app, versions: versions, limit: versionsLimit)

        } catch {
            uiState.syncError = error.userFacingMessage
            Log.print.error("[AppDetail] Sync failed: \(error.localizedDescription)")
            uiState.isLoading = false
            return false
        }

        uiState.isLoading = false
        return true
    }

    // MARK: - Offer Codes row

    /// Whether the Offer Codes row should show: the provider has the
    /// `offerCodes` capability and the app has at least one auto-renewable
    /// subscription. `false` for no capability, no subscriptions or a 403
    /// (the key's role can't read subscriptions); `nil` when the check failed
    /// otherwise (offline, a server error): the last known answer then stays.
    func offerCodesAvailability(credentials: AppleCredentials) async -> Bool? {
        let connection = offerCodesConnectionFactory(credentials)
        guard connection.supportsOfferCodes() else { return false }
        do {
            let groups = try await connection.fetchSubscriptionGroups(appId: uiState.app.id)
            return groups.contains { !$0.subscriptions.isEmpty }
        } catch {
            Log.print.info("[AppDetail] Offer codes check failed: \(error.localizedDescription)")
            return OfferCodeErrorMessage.isForbidden(error) ? false : nil
        }
    }

    /// Shows the remembered answer of this account and app, if any.
    func loadStoredOfferCodesAvailability() async {
        let id = OfferCodesAvailabilityRecord.storageId(accountId: uiState.account.id, appId: uiState.app.id)
        if let stored = try? await storage.fetch(OfferCodesAvailabilityRecord.self, id: id) {
            uiState.showsOfferCodes = stored.hasSubscriptions
        }
    }

    /// Checks again, publishes the answer as soon as it returns and remembers
    /// it. A failed check keeps the row as it is.
    func refreshOfferCodesAvailability(credentials: AppleCredentials) async {
        guard let available = await offerCodesAvailability(credentials: credentials) else { return }
        guard !Task.isCancelled else { return }
        uiState.showsOfferCodes = available
        let record = OfferCodesAvailabilityRecord(
            accountId: uiState.account.id,
            appId: uiState.app.id,
            hasSubscriptions: available,
            checkedAt: now()
        )
        do {
            try await storage.save(record, id: record.storageId)
        } catch {
            Log.print.error("[AppDetail] Failed to remember the offer codes answer: \(error.localizedDescription)")
        }
    }

    /// Waits for the Offer Codes check the last sync started (tests).
    func waitForOfferCodesCheck() async {
        await offerCodesTask?.value
    }

    /// Opens the create-platform sheet, pre-filling the version field with the
    /// next suggested number: the highest existing version with its minor bumped
    /// and patch reset (e.g. latest `3.1.0` → `3.2.0`). Defaults to `1.0.0` when
    /// there are no parseable versions yet.
    func prepareCreatePlatform() {
        uiState.newVersionString = Self.suggestedNextVersion(from: uiState.versions)
        uiState.selectedPlatforms = []
        uiState.createError = nil
        uiState.showCreatePlatform = true
    }

    /// Suggests the next version string from the highest existing version:
    /// bump the minor component and reset the patch (`3.1.4` → `3.2.0`).
    static func suggestedNextVersion(from versions: [AppStoreVersionModel]) -> String {
        let fallback = "1.0.0"
        let components = versions.compactMap { parseVersionComponents($0.versionString) }
        guard let latest = components.max(by: versionLess) else { return fallback }
        let major = latest[0]
        let minor = (latest.count > 1 ? latest[1] : 0) + 1
        return "\(major).\(minor).0"
    }

    /// Parses `"3.1.0"` into `[3, 1, 0]`. Returns `nil` when empty or any
    /// component isn't a non-negative integer (e.g. `"3.1.0-beta"`).
    static func parseVersionComponents(_ string: String?) -> [Int]? {
        guard let string, !string.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        let parts = string.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.map { Int($0) }
        guard !numbers.isEmpty, numbers.allSatisfy({ ($0 ?? -1) >= 0 }) else { return nil }
        return numbers.map { $0! }
    }

    /// Semantic (component-wise, zero-padded) comparison so `3.10.0` > `3.9.0`.
    private static func versionLess(_ lhs: [Int], _ rhs: [Int]) -> Bool {
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right { return left < right }
        }
        return false
    }

    /// Derives one app-icon URL per platform from the given builds, so a
    /// multi-platform app can show each target's real icon (the single
    /// `app.iconUrl` only ever represents one target).
    ///
    /// Builds are inspected newest-first (by `uploadedDate`, nil treated as
    /// oldest). For each platform the first build carrying a non-empty
    /// `iconUrl` wins; builds without a usable icon are skipped so an older
    /// icon-bearing build of that platform can still fill in. Builds whose
    /// platform string doesn't map to an `AppPlatform` are ignored, and a
    /// platform with no icon-bearing build simply doesn't appear in the map.
    static func platformIcons(from builds: [BuildModel]) -> [AppPlatform: String] {
        PlatformIconResolver.icons(from: builds)
    }

    func createVersions() async {
        guard !uiState.selectedPlatforms.isEmpty,
              !uiState.newVersionString.trimmingCharacters(in: .whitespaces).isEmpty else { return }

        analytics.track(.buttonTap(.add, on: .createPlatform))
        let parameters = [AnalyticsParameterKey.count: AnalyticsValue.int(uiState.selectedPlatforms.count)]
        uiState.isCreating = true
        uiState.createError = nil

        do {
            guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(self.uiState.account.id)") else {
                uiState.isCreating = false
                analytics.track(.action(.createVersion, on: .createPlatform, result: .failure, parameters: parameters))
                return
            }

            let connection = AppleAccountConnection(credentials: credentials)

            for platform in uiState.selectedPlatforms {
                let request = CreateAppVersionRequest(
                    appId: uiState.app.id,
                    platform: platform,
                    version: uiState.newVersionString.trimmingCharacters(in: .whitespaces)
                )
                let created = try await connection.createAppStoreVersion(request: request)
                try await storage.save(created, id: "version.\(created.id)")
                Log.print.info("[AppDetail] Created version \(self.uiState.newVersionString) for \(platform.displayName)")
            }

            uiState.showCreatePlatform = false
            uiState.selectedPlatforms = []
            uiState.newVersionString = "1.0.0"
            analytics.track(.action(.createVersion, on: .createPlatform, result: .success, parameters: parameters))

            await refresh()

        } catch {
            uiState.createError = error.userFacingMessage
            Log.print.error("[AppDetail] Create version failed: \(error.localizedDescription)")
            analytics.track(.action(.createVersion, on: .createPlatform, result: .failure, parameters: parameters))
        }

        uiState.isCreating = false
    }

    func deleteVersion(id: String) async {
        do {
            guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(self.uiState.account.id)") else {
                track(.deleteVersion, .failure)
                return
            }

            let connection = AppleAccountConnection(credentials: credentials)
            try await connection.deleteAppStoreVersion(id: id)
            try await storage.delete(AppStoreVersionModel.self, id: "version.\(id)")
            uiState.versions.removeAll { $0.id == id }
            uiState.toastMessage = ToastMessage(String(localized: "Version deleted"), icon: "trash")
            Log.print.info("[AppDetail] Deleted version \(id)")
            track(.deleteVersion, .success)
        } catch {
            uiState.actionError = error.userFacingMessage
            Log.print.error("[AppDetail] Delete version failed: \(error.localizedDescription)")
            track(.deleteVersion, .failure)
        }
    }

    /// Entry point for "Submit for Review". Always loads and validates the
    /// pre-submit checklist first: if anything required is missing, it surfaces an
    /// error instead of submitting. When valid, it either presents the checklist
    /// sheet (when the setting is on) or falls back to the plain confirmation.
    func startSubmitForReview(_ version: AppStoreVersionModel) async {
        analytics.track(.buttonTap(.submitForReview, on: .appDetail))
        uiState.actionError = nil
        uiState.isValidatingSubmit = true

        guard let connection = createConnection() else {
            uiState.isValidatingSubmit = false
            track(.preSubmitValidation, .failure)
            return
        }

        let checklist = await PreSubmitChecklistLoader.load(source: connection, version: version)
        uiState.isValidatingSubmit = false
        track(
            .preSubmitValidation,
            checklist.validationMessage == nil ? .success : .failure,
            parameters: [AnalyticsParameterKey.count: .int(checklist.missingRequirements.count)]
        )

        if let message = checklist.validationMessage {
            uiState.actionError = message
            Log.print.info("[AppDetail] Submit blocked for \(version.id): missing \(checklist.missingRequirements.map(\.rawValue))")
            return
        }

        if AppSettings.shared.isEnabled(.preReviewChecklistEnabled) {
            uiState.preSubmitChecklist = checklist
            uiState.preSubmitVersion = version
            uiState.showPreSubmitSheet = true
        } else {
            uiState.confirmAction = .submitForReview(version)
        }
    }

    /// Confirms submission from the pre-submit checklist sheet.
    func confirmPreSubmit() async {
        uiState.showPreSubmitSheet = false
        guard let version = uiState.preSubmitVersion else { return }
        await submitForReview(version: version)
        uiState.preSubmitChecklist = nil
        uiState.preSubmitVersion = nil
    }

    func submitForReview(version: AppStoreVersionModel) async {
        uiState.isPerformingAction = true
        uiState.actionError = nil

        do {
            guard let connection = createConnection() else {
                track(.submitForReview, .failure)
                return
            }
            try await connection.submitForReview(appId: version.appId, versionId: version.id, platform: version.platform)
            uiState.toastMessage = ToastMessage(String(localized: "Submitted for review"), icon: "paperplane.fill")
            Log.print.info("[AppDetail] Submitted version \(version.id) for review")
            track(.submitForReview, .success)
            await refresh()
        } catch {
            uiState.actionError = error.userFacingMessage
            Log.print.error("[AppDetail] Submit for review failed: \(error.localizedDescription)")
            track(.submitForReview, .failure)
        }

        uiState.isPerformingAction = false
    }

    func cancelReview(version: AppStoreVersionModel) async {
        uiState.isPerformingAction = true
        uiState.actionError = nil

        do {
            guard let connection = createConnection() else {
                track(.cancelReview, .failure)
                return
            }
            try await connection.cancelReview(appId: version.appId)
            uiState.toastMessage = ToastMessage(String(localized: "Review cancelled"), icon: "xmark.circle.fill")
            Log.print.info("[AppDetail] Cancelled review for version \(version.id)")
            track(.cancelReview, .success)
            await refresh()
        } catch {
            uiState.actionError = error.userFacingMessage
            Log.print.error("[AppDetail] Cancel review failed: \(error.localizedDescription)")
            track(.cancelReview, .failure)
        }

        uiState.isPerformingAction = false
    }

    func releaseVersion(_ version: AppStoreVersionModel) async {
        uiState.isPerformingAction = true
        uiState.actionError = nil

        do {
            guard let connection = createConnection() else {
                track(.releaseVersion, .failure)
                return
            }
            try await connection.releaseVersion(versionId: version.id)
            uiState.toastMessage = ToastMessage(String(localized: "Version released"), icon: "checkmark.circle.fill")
            Log.print.info("[AppDetail] Released version \(version.id)")
            track(.releaseVersion, .success)
            await refresh()
        } catch {
            uiState.actionError = error.userFacingMessage
            Log.print.error("[AppDetail] Release version failed: \(error.localizedDescription)")
            track(.releaseVersion, .failure)
        }

        uiState.isPerformingAction = false
    }

    func rejectVersion(_ version: AppStoreVersionModel) async {
        uiState.isPerformingAction = true
        uiState.actionError = nil

        do {
            guard let connection = createConnection() else {
                track(.rejectVersion, .failure)
                return
            }
            try await connection.rejectVersion(versionId: version.id)
            uiState.toastMessage = ToastMessage(String(localized: "Version rejected"), icon: "xmark.circle.fill")
            Log.print.info("[AppDetail] Rejected version \(version.id)")
            track(.rejectVersion, .success)
            await refresh()
        } catch {
            uiState.actionError = error.userFacingMessage
            Log.print.error("[AppDetail] Reject version failed: \(error.localizedDescription)")
            track(.rejectVersion, .failure)
        }

        uiState.isPerformingAction = false
    }

    func toggleFavorite() async {
        analytics.track(.buttonTap(.favorite, on: .appDetail))
        uiState.app.isFavorite.toggle()
        do {
            try await storage.save(uiState.app, id: "\(uiState.account.id).\(uiState.app.id)")
            uiState.toastMessage = ToastMessage(
                StackPinAction.toast(isPinned: uiState.app.isFavorite),
                icon: StackPinAction.toastSystemImage(isPinned: uiState.app.isFavorite)
            )
            Log.print.info("[AppDetail] Toggled favorite for \(self.uiState.app.name): \(self.uiState.app.isFavorite)")
            track(.toggleFavorite, .success, parameters: [AnalyticsParameterKey.enabled: .bool(uiState.app.isFavorite)])
        } catch {
            uiState.app.isFavorite.toggle() // revert
            Log.print.error("[AppDetail] Toggle favorite failed: \(error.localizedDescription)")
            track(.toggleFavorite, .failure, parameters: [AnalyticsParameterKey.enabled: .bool(!uiState.app.isFavorite)])
        }
    }

    func toggleArchive() async {
        analytics.track(.buttonTap(.archive, on: .appDetail))
        uiState.app.isArchived.toggle()
        do {
            try await storage.save(uiState.app, id: "\(uiState.account.id).\(uiState.app.id)")
            // Refresh widgets so archived apps' reviews disappear immediately.
            WidgetCenter.shared.reloadAllTimelines()
            uiState.toastMessage = ToastMessage(
                StackHideAction.stateToast(isHidden: uiState.app.isArchived),
                icon: StackHideAction.toastSystemImage(isHidden: uiState.app.isArchived)
            )
            Log.print.info("[AppDetail] Toggled archive for \(self.uiState.app.name): \(self.uiState.app.isArchived)")
            track(.toggleArchive, .success, parameters: [AnalyticsParameterKey.enabled: .bool(uiState.app.isArchived)])
        } catch {
            uiState.app.isArchived.toggle() // revert
            Log.print.error("[AppDetail] Toggle archive failed: \(error.localizedDescription)")
            track(.toggleArchive, .failure, parameters: [AnalyticsParameterKey.enabled: .bool(!uiState.app.isArchived)])
        }
    }

    // MARK: - Private

    /// Offline-first: loads any cached phased releases for the given versions
    /// from `"phased.{versionId}"` and publishes them. Never throws.
    private func loadCachedPhased(for versions: [AppStoreVersionModel]) async {
        guard !versions.isEmpty else { return }
        var map: [String: PhasedReleaseModel] = [:]
        for version in versions {
            if let phased = try? await storage.fetch(PhasedReleaseModel.self, id: "phased.\(version.id)") {
                map[version.id] = phased
            }
        }
        uiState.phasedByVersionId = map
        if !map.isEmpty {
            Log.print.info("[AppDetail] Loaded \(map.count) cached phased release(s) for \(self.uiState.app.name)")
        }
    }

    /// Fetches fresh phased-release data for versions that are awaiting release
    /// (readyForSale / pendingDeveloperRelease / accepted), publishes it and persists it
    /// under `"phased.{versionId}"`. Clears stale entries when the API returns
    /// nil. Never throws out of `refresh()`.
    private func syncPhased(for versions: [AppStoreVersionModel], connection: AppleAccountConnection) async {
        let eligible = versions.filter {
            $0.appStoreState?.isAwaitingReleaseEligible == true
        }
        for version in eligible {
            let phased = (try? await connection.fetchPhasedRelease(versionId: version.id)) ?? nil
            if let phased {
                uiState.phasedByVersionId[version.id] = phased
                try? await storage.save(phased, id: "phased.\(version.id)")
            } else {
                uiState.phasedByVersionId[version.id] = nil
                try? await storage.delete(PhasedReleaseModel.self, id: "phased.\(version.id)")
            }
        }
        Log.print.info("[AppDetail] Synced phased releases for \(eligible.count) eligible version(s) of \(self.uiState.app.name)")
    }

    private func persistSync(app: AppModel, versions: [AppStoreVersionModel], limit: Int) {
        let storage = self.storage
        let accountId = uiState.account.id
        let appName = app.name
        let appKey = "\(accountId).\(app.id)"
        let appId = app.id

        Task.detached(priority: .utility) {
            do {
                try await storage.save(app, id: appKey)
                Log.print.info("[AppDetail] Persisted app data for \(appName)")
            } catch {
                Log.print.error("[AppDetail] Failed to persist app: \(error.localizedDescription)")
            }

            for version in versions {
                do {
                    try await storage.save(version, id: "version.\(version.id)")
                } catch {
                    Log.print.error("[AppDetail] Failed to persist version \(version.id): \(error.localizedDescription)")
                }
            }

            // Reconcile: drop cached versions that no longer exist remotely.
            // Only safe when the API didn't hit the cap — otherwise older versions
            // we didn't fetch would be wrongly deleted.
            if versions.count < limit {
                await Self.pruneStaleVersions(storage: storage, appId: appId, appName: appName, returned: versions)
            }

            Log.print.info("[AppDetail] Synced \(versions.count) versions for \(appName)")
        }
    }

    private static func pruneStaleVersions(
        storage: PersistentStorable,
        appId: String,
        appName: String,
        returned: [AppStoreVersionModel]
    ) async {
        let returnedIds = Set(returned.map { $0.id })
        do {
            let allCached: [AppStoreVersionModel] = try await storage.fetchAll(AppStoreVersionModel.self)
            let stale = allCached.filter { $0.appId == appId && !returnedIds.contains($0.id) }
            for version in stale {
                try? await storage.delete(AppStoreVersionModel.self, id: "version.\(version.id)")
            }
            if !stale.isEmpty {
                Log.print.info("[AppDetail] Pruned \(stale.count) stale cached versions for \(appName)")
            }
        } catch {
            Log.print.error("[AppDetail] Reconciliation failed: \(error.localizedDescription)")
        }
    }

    /// Sends an `action` event for this screen.
    private func track(_ action: AnalyticsAction, _ result: AnalyticsResult, parameters: [String: AnalyticsValue] = [:]) {
        analytics.track(.action(action, on: .appDetail, result: result, parameters: parameters))
    }

    private func createConnection() -> AppleAccountConnection? {
        guard let credentials: AppleCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else {
            return nil
        }
        return AppleAccountConnection(credentials: credentials)
    }
}
