import Foundation
import StackProtocols

// MARK: - Protocol

/// The Flags and the Audiences screens: both show and edit one project's
/// `GrowthFlagsDocument` and publish it as a whole (Remote Config publishes
/// the whole template, so they share this ViewModel).
@MainActor
protocol GrowthFlagsViewModelProtocol: ObservableObject {
    var uiState: GrowthFlagsUiState { get set }
    /// The cached document first, then the service's.
    func load() async
    /// Pull-to-refresh: reloads from the service (unpublished edits are
    /// dropped), tracked with its outcome.
    func refresh() async
    func publish() async
    /// The primary action of `uiState.googleAccessPrompt`, then a reload
    /// (none after a failed publish, which keeps the edits).
    func resolveGoogleAccess() async

    func saveFlag(_ flag: GrowthFlag, replacing previousKey: String?)
    func deleteFlag(key: String)
    func toggleFavorite(_ flag: GrowthFlag) async

    func saveAudience(_ audience: Audience, replacing previousId: String?)
    func deleteAudience(id: String)
    func moveAudiences(from source: IndexSet, to destination: Int)
    func duplicateAudience(id: String)
}

// MARK: - Sheets

enum GrowthFlagEditorTarget: Identifiable, Hashable {
    case create
    case edit(GrowthFlag)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let flag): return flag.id
        }
    }
}

enum GrowthAudienceEditorTarget: Identifiable, Hashable {
    case create
    case edit(Audience)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let audience): return audience.id
        }
    }
}

// MARK: - UiState

struct GrowthFlagsUiState {
    let project: GrowthProject
    var account: AccountModel
    var document: GrowthFlagsDocument
    /// `nil` when the service has no flags.
    var traits: GrowthFlagsTraits?
    /// Nothing cached yet and the first load runs.
    var isLoading = false
    /// A refresh runs over the cached document.
    var showSyncToast = false
    var isPublishing = false
    var hasUnpublishedChanges = false
    var error: String?
    var toastMessage: ToastMessage?
    var searchQuery = ""
    /// Ids of the flags the user starred.
    var favoriteFlagIds: Set<String> = []
    var selectedFlag: GrowthFlag?
    var flagEditor: GrowthFlagEditorTarget?
    var audienceEditor: GrowthAudienceEditorTarget?
    /// Set instead of loading for a Google sign-in account that hasn't granted
    /// the flags' scope, or whose sign-in expired (`GoogleAccessRecovery`).
    var googleAccessPrompt: GoogleAccessPrompt?

    init(project: GrowthProject, account: AccountModel, traits: GrowthFlagsTraits?) {
        self.project = project
        self.account = account
        self.traits = traits
        self.document = GrowthFlagsDocument(project: project, flags: [], audiences: [], revision: nil)
    }

    /// The document was read from the service in this session: it can be
    /// edited and published. A cached one is read-only.
    var isLive: Bool { document.revision != nil }

    var canEdit: Bool { isLive && traits != nil && !isPublishing }

    var canEditAudiences: Bool { canEdit && traits?.canEditAudiences == true }

    var canPublish: Bool { canEdit && hasUnpublishedChanges }

    var isEmpty: Bool { document.flags.isEmpty && document.audiences.isEmpty }

    /// Search applied (key, value, description), favorites first.
    var filteredFlags: [GrowthFlag] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        return document.flags
            .filter { flag in
                query.isEmpty
                    || flag.key.lowercased().contains(query)
                    || flag.displayValue.lowercased().contains(query)
                    || (flag.description ?? "").lowercased().contains(query)
            }
            .sorted { lhs, rhs in
                let left = favoriteFlagIds.contains(lhs.id), right = favoriteFlagIds.contains(rhs.id)
                if left != right { return left }
                return lhs.key < rhs.key
            }
    }

    /// Search applied (name, definition), in evaluation order.
    var filteredAudiences: [Audience] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return document.audiences }
        return document.audiences.filter {
            $0.name.lowercased().contains(query) || $0.summary.lowercased().contains(query)
        }
    }

    /// A blank flag of this project, the base of the "New Flag" form.
    var newFlag: GrowthFlag {
        GrowthFlag(
            origin: document.flagOrigin(key: ""),
            projectId: document.projectId,
            key: "",
            description: nil,
            valueType: .string,
            defaultValue: .string(""),
            variants: [],
            rules: [],
            isEnabled: true,
            kind: .flag,
            updatedAt: nil,
            details: project.origin.provider == .firebase
                ? .firebase(parameterGroup: nil, usesInAppDefault: false, templateVersion: nil)
                : nil
        )
    }

    /// A blank audience of this project, the base of the "New Audience" form.
    var newAudience: Audience {
        Audience(
            origin: document.audienceOrigin(name: ""),
            projectId: document.projectId,
            name: "",
            summary: "",
            size: nil,
            details: project.origin.provider == .firebase ? .firebase(expression: "", tagColor: "BLUE") : nil,
            description: nil,
            evaluationOrder: nil
        )
    }
}

// MARK: - Display helpers

extension GrowthFlag {

    /// The default value as a row shows it.
    var displayValue: String {
        if let managedDefaultValue { return managedDefaultValue.title }
        if let defaultValue { return defaultValue.text }
        if usesInAppDefault { return String(localized: "(in-app default)") }
        return "–"
    }
}

extension FlagManagedValue {

    /// What the value is, as a row shows it.
    var title: String {
        switch self {
        case .rollout:
            return String(localized: "remoteConfig.managed.rollout", defaultValue: "Rollout",
                          comment: "Remote Config: the parameter's value comes from a Firebase rollout (served to a percentage of users).")
        case .personalization:
            return String(localized: "remoteConfig.managed.personalization", defaultValue: "Personalization",
                          comment: "Remote Config: the parameter's value comes from a Firebase personalization (picked per user).")
        case .experiment:
            return String(localized: "remoteConfig.managed.experiment", defaultValue: "Experiment",
                          comment: "Remote Config: the parameter's value comes from a Firebase A/B test.")
        }
    }
}

// MARK: - Implementation

@MainActor
final class GrowthFlagsViewModel: GrowthFlagsViewModelProtocol {

    @Published var uiState: GrowthFlagsUiState

    private let screen: AnalyticsScreen
    private let analytics: AnalyticsTracking
    private let adapter: (any GrowthServiceAdapter)?
    private let repository: GrowthRepository
    private let googleAccess: GoogleAccessRecovery
    /// The prompt was raised by a failed publish: resolving it must not
    /// reload (that would drop the unpublished edits), the user publishes again.
    private var isPromptFromPublish = false

    /// - Parameter screen: `.growthFlags` or `.growthAudiences`.
    init(
        project: GrowthProject,
        account: AccountModel,
        screen: AnalyticsScreen,
        storage: PersistentStorable? = nil,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        adapterFactory: (any GrowthAdapterMaking)? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        let factory = adapterFactory ?? LiveGrowthAdapterFactory(keychain: keychain, googleAuth: googleAuth)
        let adapter = factory.makeAdapter(for: account)
        self.adapter = adapter
        self.screen = screen
        self.analytics = analytics
        self.repository = GrowthRepository(storage: storage ?? SwiftDataStorable.shared)
        self.googleAccess = GoogleAccessRecovery(account: account, keychain: keychain, auth: googleAuth, sensitiveScopes: GoogleSensitiveScopePolicy(featureFlags: featureFlags), analytics: analytics, screen: screen)
        // Without credentials there are no traits: the cache stays read-only
        // and the load reports the missing credentials.
        self.uiState = GrowthFlagsUiState(project: project, account: account, traits: adapter?.flags?.traits)
    }

    // MARK: - Load

    func load() async {
        await loadCache()
        await sync()
    }

    func refresh() async {
        let succeeded = await sync()
        analytics.track(.action(.refresh, on: screen, result: succeeded ? .success : .failure))
    }

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt, !prompt.isWorking else { return }
        let resolved = await googleAccess.resolve(prompt) { uiState.googleAccessPrompt = $0 }
        guard resolved else { return }
        uiState.googleAccessPrompt = nil
        if isPromptFromPublish {
            isPromptFromPublish = false
        } else {
            await sync()
        }
    }

    private func loadCache() async {
        do {
            uiState.document = try await repository.document(for: uiState.project)
            let annotations = try await repository.annotations(for: GrowthFlag.self, accountId: uiState.account.id)
            uiState.favoriteFlagIds = Set(annotations.values.filter(\.isFavorite).map(\.recordId))
        } catch {
            Log.print.error("[GrowthFlags] Cache read failed: \(error.localizedDescription)")
        }
    }

    /// Reads the document from the service and caches it.
    /// - Returns: `true` when it succeeded.
    @discardableResult
    private func sync() async -> Bool {
        uiState.error = nil
        isPromptFromPublish = false

        // Google sign-in without the flags' scope: explain and ask first,
        // never call the API for a certain 403.
        uiState.googleAccessPrompt = googleAccess.promptBeforeLoading(.remoteConfig)
        guard uiState.googleAccessPrompt == nil else { return false }

        let hasCache = !uiState.isEmpty
        if hasCache { uiState.showSyncToast = true } else { uiState.isLoading = true }
        defer {
            uiState.isLoading = false
            uiState.showSyncToast = false
        }

        guard let flags = adapter?.flags else {
            fail(String(localized: "No credentials found for this account."))
            return false
        }
        do {
            let document = try await flags.fetchDocument(for: uiState.project)
            uiState.document = document
            uiState.hasUnpublishedChanges = false
            try await repository.saveDocument(document, scope: GrowthScope(account: uiState.account))
            return true
        } catch {
            if let prompt = googleAccess.prompt(for: error, feature: .remoteConfig) {
                uiState.googleAccessPrompt = prompt
            } else {
                fail(googleAccess.unavailableMessage(for: error) ?? error.userFacingMessage)
            }
            Log.print.error("[GrowthFlags] Load failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Without a cache the error replaces the screen; over a cached document
    /// it is a toast and the cache stays (read-only).
    private func fail(_ message: String) {
        if uiState.isEmpty {
            uiState.error = message
        } else {
            uiState.toastMessage = ToastMessage(message, icon: "exclamationmark.triangle.fill")
        }
    }

    // MARK: - Publish

    func publish() async {
        analytics.track(.buttonTap(.publish, on: screen))
        // Only the shape of the document (counts) — never keys or values.
        let parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.count: .int(uiState.document.flags.count),
            AnalyticsParameterKey.conditionCount: .int(uiState.document.audiences.count),
            AnalyticsParameterKey.kind: .string(uiState.project.origin.provider.rawValue)
        ]
        guard let flags = adapter?.flags, uiState.isLive else {
            analytics.track(.action(.publishGrowthFlags, on: screen, result: .failure, parameters: parameters))
            uiState.toastMessage = ToastMessage(String(localized: "Failed to publish"), icon: "exclamationmark.triangle.fill")
            return
        }
        uiState.isPublishing = true
        defer { uiState.isPublishing = false }

        do {
            let saved = try await flags.publish(uiState.document)
            uiState.document = saved
            uiState.hasUnpublishedChanges = false
            try? await repository.saveDocument(saved, scope: GrowthScope(account: uiState.account))
            uiState.toastMessage = ToastMessage(String(localized: "Changes published", comment: "Toast after the Growth flags / audiences were published."), icon: "checkmark.circle.fill")
            Log.print.info("[GrowthFlags] Published \(self.uiState.project.origin.externalId, privacy: .public)")
            analytics.track(.action(.publishGrowthFlags, on: screen, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.publishGrowthFlags, on: screen, result: .failure, parameters: parameters))
            let message = (error as? GrowthAdapterError)?.publishMessage ?? String(localized: "Failed to publish")
            uiState.toastMessage = ToastMessage(message, icon: "exclamationmark.triangle.fill")
            if let prompt = googleAccess.prompt(for: error, feature: .remoteConfig) {
                isPromptFromPublish = true
                uiState.googleAccessPrompt = prompt
            }
            Log.print.error("[GrowthFlags] Publish failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Flags

    func saveFlag(_ flag: GrowthFlag, replacing previousKey: String?) {
        guard uiState.canEdit else { return }
        uiState.document.upsertFlag(flag, replacing: previousKey)
        uiState.hasUnpublishedChanges = true
    }

    func deleteFlag(key: String) {
        guard uiState.canEdit else { return }
        uiState.document.deleteFlag(key: key)
        if uiState.selectedFlag?.key == key {
            uiState.selectedFlag = nil
        }
        uiState.hasUnpublishedChanges = true
    }

    func toggleFavorite(_ flag: GrowthFlag) async {
        let enabled = !uiState.favoriteFlagIds.contains(flag.id)
        let parameters: [String: AnalyticsValue] = [AnalyticsParameterKey.enabled: .bool(enabled)]
        do {
            try await repository.annotate(flag) { $0.isFavorite = enabled }
            if enabled { uiState.favoriteFlagIds.insert(flag.id) } else { uiState.favoriteFlagIds.remove(flag.id) }
            analytics.track(.action(.toggleFavorite, on: screen, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.toggleFavorite, on: screen, result: .failure, parameters: parameters))
            Log.print.error("[GrowthFlags] Favorite failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Audiences

    func saveAudience(_ audience: Audience, replacing previousId: String?) {
        guard uiState.canEditAudiences else { return }
        if let previousId {
            uiState.document.updateAudience(id: previousId, with: audience)
        } else {
            uiState.document.addAudience(audience)
        }
        uiState.hasUnpublishedChanges = true
    }

    func deleteAudience(id: String) {
        guard uiState.canEditAudiences else { return }
        uiState.document.deleteAudience(id: id)
        uiState.hasUnpublishedChanges = true
    }

    func moveAudiences(from source: IndexSet, to destination: Int) {
        guard uiState.canEditAudiences, uiState.traits?.hasAudienceOrder == true else { return }
        uiState.document.moveAudiences(from: source, to: destination)
        uiState.hasUnpublishedChanges = true
    }

    func duplicateAudience(id: String) {
        guard uiState.canEditAudiences else { return }
        uiState.document.duplicateAudience(id: id)
        uiState.hasUnpublishedChanges = true
    }
}
