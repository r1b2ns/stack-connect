import Foundation
import APIProviderFirebase
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RemoteConfigViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigUiState { get set }
    /// Loads the first time the screen appears (or after a failure). Coming
    /// back from a pushed screen reloads nothing.
    func loadIfNeeded() async
    /// Reads the template, keeping the unpublished edits on top of it.
    func load() async
    /// Pull-to-refresh: with unpublished changes it only asks first
    /// (`uiState.discardRequest`).
    func refresh() async
    /// `true` when the screen can close at once; otherwise asks first.
    func requestLeave() -> Bool
    /// "Discard": drops the unpublished changes, then does what was asked.
    /// `true` when the screen must close.
    func confirmDiscard(_ request: RemoteConfigDiscardRequest) async -> Bool
    /// "Keep Editing": everything stays as it was.
    func keepEditing()
    func saveTemplate() async
    func addParameter(_ name: String, parameter: RemoteConfigParameter)
    /// Replaces the parameter named `name`, renaming it to `newName` in its
    /// group. `false`, with a message, when another parameter has that name.
    @discardableResult
    func updateParameter(_ name: String, renamedTo newName: String, parameter: RemoteConfigParameter) -> Bool
    func deleteParameter(_ name: String)
    func addCondition(_ condition: RemoteConfigCondition)
    /// Publishes `condition` right away on top of the latest template (the
    /// rule builder's "Create condition"), keeping the unpublished parameter
    /// edits. `true` once saved.
    func createCondition(_ condition: RemoteConfigCondition) async -> Bool
    /// Publishes the edit of the condition named `originalName` right away
    /// (same position; a rename follows in the parameters). `true` once saved.
    func saveConditionEdit(originalName: String, condition: RemoteConfigCondition) async -> Bool
    /// The project's iOS, Android and web apps, for the "App" rule picker.
    func loadProjectApps() async throws -> [FirebaseAppModel]
    func updateCondition(at index: Int, with condition: RemoteConfigCondition)
    /// Its values in the parameters go with it, as one change.
    func deleteCondition(at index: Int)
    func moveCondition(from source: IndexSet, to destination: Int)
    func duplicateCondition(_ condition: RemoteConfigCondition)
    /// The primary action of `uiState.googleAccessPrompt` ("Grant access" or
    /// "Sign in again"), then a reload once resolved.
    func resolveGoogleAccess() async
}

/// Why the project's apps couldn't be read for the condition editor.
enum RemoteConfigProjectAppsError: Error {
    case noCredentials
}

// MARK: - Parameter Model

struct RemoteConfigParameterItem: Identifiable, Hashable {
    let id: String
    var name: String
    var parameter: RemoteConfigParameter
    /// The parameter group that owns it; `nil` for a top-level parameter.
    var group: String? = nil
    /// Its name in the published template; `nil` for a new parameter. Another
    /// `name` means it was renamed.
    var publishedName: String? = nil

    var displayValue: String {
        if let managed = parameter.defaultValue.flatMap(FirebaseGrowthMapper.managedValue) {
            return managed.title
        } else if let value = parameter.defaultValue?.value {
            return value
        } else if parameter.defaultValue?.useInAppDefault == true {
            return String(localized: "(in-app default)")
        }
        return "–"
    }

    var valueType: RemoteConfigParameter.ValueType {
        parameter.valueType ?? .string
    }

    var conditionNames: [String] {
        Array(parameter.conditionalValues?.keys ?? [:].keys).sorted()
    }
}

// MARK: - Discard request

/// What the user asked for that would drop the unpublished changes.
struct RemoteConfigDiscardRequest: Equatable {
    enum Action: Equatable {
        case refresh
        case leave
    }

    let action: Action
    /// How many changes would be lost.
    let changeCount: Int
}

// MARK: - UiState

struct RemoteConfigUiState {
    var project: FirebaseProjectModel
    var account: AccountModel
    var parameters: [RemoteConfigParameterItem] = []
    var conditions: [RemoteConfigCondition] = []
    var version: RemoteConfigVersion?
    var isLoading = false
    var isSaving = false
    /// Why the template couldn't be read, with its way out.
    var failure: RemoteConfigLoadFailure?
    var error: String? { failure?.message }
    var toastMessage: ToastMessage?
    var selectedParameter: RemoteConfigParameterItem?
    var showCreateParameter = false
    var etag: String = "*"
    var searchQuery = ""
    /// Set instead of loading for a Google sign-in account that hasn't granted
    /// Remote Config's scope, or whose sign-in expired (`GoogleAccessRecovery`).
    var googleAccessPrompt: GoogleAccessPrompt?
    /// A template was read: there is something to edit and publish on top of.
    var hasLoaded = false
    /// What differs from the template last read or published.
    var pendingChanges = RemoteConfigPendingChanges()
    /// Set while the "Discard changes?" question is on screen.
    var discardRequest: RemoteConfigDiscardRequest?

    /// Edits need a template to go on.
    var canEdit: Bool { hasLoaded && error == nil }

    var canPublish: Bool { canEdit && !pendingChanges.isEmpty && !isSaving && !isLoading }

    var filteredParameters: [RemoteConfigParameterItem] {
        let query = searchQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else { return parameters }
        return parameters.filter {
            $0.name.lowercased().contains(query) ||
            $0.displayValue.lowercased().contains(query)
        }
    }
}

// MARK: - Copy

enum RemoteConfigCopy {
    static var parameterNameTaken: String {
        String(localized: "A parameter with this name already exists.",
               comment: "Remote Config: the new name of a parameter is used by another parameter of the project.")
    }

    static func unpublishedTitle(_ count: Int) -> String {
        String(localized: "\(count) unpublished changes",
               comment: "Remote Config: title of the notice at the top of the screen while there are edits not published yet.")
    }

    static var unpublishedMessage: String {
        String(localized: "They only reach users once published.",
               comment: "Remote Config: text of the notice about the edits not published yet.")
    }

    static var edited: String {
        String(localized: "Edited", comment: "Remote Config: badge of a parameter whose changes aren't published yet.")
    }

    static var publishConflict: String {
        String(localized: "Remote Config changed meanwhile. Your edits are kept until you refresh.",
               comment: "Remote Config: toast when publishing is refused because someone else published first (412/409). Refreshing gets the latest version and discards the edits.")
    }

    static func discard(_ request: RemoteConfigDiscardRequest) -> StackConfirmation {
        StackConfirmation(
            title: String(localized: "Discard \(request.changeCount) changes?",
                          comment: "Remote Config: title of the alert before a refresh or leaving the screen drops the edits not published yet."),
            message: String(localized: "What wasn't published will be lost. This can't be undone.",
                            comment: "Remote Config: message of the alert before dropping the edits not published yet."),
            confirmTitle: String(localized: "projectPicker.discard", defaultValue: "Discard",
                                 comment: "Projects: alert button that leaves the Link Items picker without applying the selection changes."),
            isDestructive: true,
            cancelTitle: String(localized: "Keep Editing", comment: "Projects: alert button that stays in the Link Items picker with the selection changes."),
            confirmIdentifier: "remoteConfig.discard"
        )
    }
}

// MARK: - Implementation

@MainActor
final class RemoteConfigViewModel: RemoteConfigViewModelProtocol {

    @Published var uiState: RemoteConfigUiState

    private let keychain: KeyStorable
    private let analytics: AnalyticsTracking
    private let googleAuth: any GoogleAuthServicing
    private let googleAccess: GoogleAccessRecovery
    /// The prompt was raised by a failed publish: resolving it must not reload
    /// (that would drop the unpublished edits), the user publishes again.
    private var isPromptFromPublish = false

    /// The template last read or published, as the screen edits it.
    private var published = RemoteConfigDraft()
    /// Its parameter groups, all sent back on publish.
    private var publishedGroups: [GrowthParameterGroup] = []

    /// What the screen shows: `published` with the user's edits.
    private var draft: RemoteConfigDraft {
        RemoteConfigDraft(parameters: uiState.parameters, conditions: uiState.conditions)
    }

    init(
        project: FirebaseProjectModel,
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        analytics: AnalyticsTracking = AnalyticsService.shared,
        googleAuth: (any GoogleAuthServicing)? = nil,
        featureFlags: FeatureFlags = .shared
    ) {
        self.uiState = RemoteConfigUiState(project: project, account: account)
        self.keychain = keychain
        self.analytics = analytics
        let googleAuth = googleAuth ?? GoogleAuthService.shared
        self.googleAuth = googleAuth
        self.googleAccess = GoogleAccessRecovery(account: account, keychain: keychain, auth: googleAuth, sensitiveScopes: GoogleSensitiveScopePolicy(featureFlags: featureFlags), analytics: analytics, screen: .remoteConfig)
    }

    // MARK: - Load

    func loadIfNeeded() async {
        guard !uiState.hasLoaded || uiState.error != nil else { return }
        await performLoad()
    }

    func load() async {
        await performLoad()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
        // A publish is already bringing the latest template.
        guard !uiState.isSaving else { return }
        guard uiState.pendingChanges.isEmpty else {
            ask(before: .refresh)
            return
        }
        await performLoad()
        let failed = uiState.error != nil || uiState.googleAccessPrompt != nil
        analytics.track(.action(.refresh, on: .remoteConfig, result: failed ? .failure : .success))
    }

    func resolveGoogleAccess() async {
        guard let prompt = uiState.googleAccessPrompt, !prompt.isWorking else { return }
        let resolved = await googleAccess.resolve(prompt) { uiState.googleAccessPrompt = $0 }
        guard resolved else { return }
        uiState.googleAccessPrompt = nil
        if isPromptFromPublish {
            isPromptFromPublish = false
        } else {
            await performLoad()
        }
    }

    // MARK: - Discard

    func requestLeave() -> Bool {
        guard !uiState.pendingChanges.isEmpty else { return true }
        ask(before: .leave)
        return false
    }

    private func ask(before action: RemoteConfigDiscardRequest.Action) {
        uiState.discardRequest = RemoteConfigDiscardRequest(action: action, changeCount: uiState.pendingChanges.count)
    }

    func confirmDiscard(_ request: RemoteConfigDiscardRequest) async -> Bool {
        analytics.track(.buttonTap(.discard, on: .remoteConfig))
        uiState.discardRequest = nil
        apply(published)
        switch request.action {
        case .leave:
            return true
        case .refresh:
            await refresh()
            return false
        }
    }

    func keepEditing() {
        analytics.track(.buttonTap(.keepEditing, on: .remoteConfig))
        uiState.discardRequest = nil
    }

    // MARK: - Draft

    /// Shows `draft` and recomputes what is left to publish.
    private func apply(_ draft: RemoteConfigDraft) {
        uiState.parameters = draft.parameters
        uiState.conditions = draft.conditions
        updatePendingChanges()
    }

    /// Call after every edit of the parameters or the conditions.
    private func updatePendingChanges() {
        uiState.pendingChanges = draft.pendingChanges(since: published)
    }

    /// `template` is now the published one: what `draft` changed since `base`
    /// stays on top of it, unpublished.
    private func adopt(_ template: RemoteConfigTemplate, etag: String, draft: RemoteConfigDraft, base: RemoteConfigDraft) {
        published = RemoteConfigDraft(template: template)
        publishedGroups = RemoteConfigTemplateService.groups(of: template)
        uiState.etag = etag
        uiState.version = template.version
        uiState.hasLoaded = true
        apply(draft.rebased(from: base, onto: published))
    }

    private func performLoad() async {
        uiState.isLoading = true
        uiState.failure = nil
        isPromptFromPublish = false

        // Google sign-in without Remote Config's scope: explain and ask first,
        // never call the API for a certain 403 (plan G3).
        uiState.googleAccessPrompt = googleAccess.promptBeforeLoading(.remoteConfig)
        guard uiState.googleAccessPrompt == nil else {
            uiState.isLoading = false
            return
        }

        guard let provider = createProvider() else {
            uiState.failure = .noCredentials
            uiState.isLoading = false
            return
        }

        do {
            let (template, etag) = try await RemoteConfigTemplateService.fetch(provider: provider, projectId: uiState.project.projectId)

            adopt(template, etag: etag, draft: draft, base: published)

            Log.print.info("[RemoteConfig] Loaded \(self.uiState.parameters.count) parameters, \(self.uiState.conditions.count) conditions for project \(self.uiState.project.projectId)")
        } catch {
            if let prompt = googleAccess.prompt(for: error, feature: .remoteConfig) {
                uiState.googleAccessPrompt = prompt
                Log.print.error("[RemoteConfig] Load failed: \(error.localizedDescription)")
            } else {
                let failure = RemoteConfigLoadFailure.make(error, projectId: uiState.project.projectId, account: uiState.account,
                                                           keychain: keychain, googleAuth: googleAuth, googleAccess: googleAccess)
                uiState.failure = failure
                // The category only: a decoding error's text holds the template.
                Log.print.error("[RemoteConfig] Load failed: \(failure.category?.rawValue ?? "unknown", privacy: .public)")
            }
        }

        uiState.isLoading = false
    }

    // MARK: - Save

    func saveTemplate() async {
        guard !uiState.isSaving else { return }
        analytics.track(.buttonTap(.publish, on: .remoteConfig))
        // Only the shape of the template (counts) — never parameter keys or values.
        let parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.count: .int(uiState.parameters.count),
            AnalyticsParameterKey.conditionCount: .int(uiState.conditions.count)
        ]
        guard let provider = createProvider() else {
            analytics.track(.action(.publishRemoteConfig, on: .remoteConfig, result: .failure, parameters: parameters))
            uiState.toastMessage = ToastMessage(String(localized: "No credentials found for this account."), icon: "exclamationmark.triangle.fill")
            return
        }
        // Without a template read first, publishing would replace the whole one.
        guard uiState.canPublish else { return }
        uiState.isSaving = true

        let sent = draft

        do {
            let (saved, etag) = try await RemoteConfigTemplateService.publish(
                sent.template(groups: publishedGroups),
                etag: uiState.etag,
                provider: provider,
                projectId: uiState.project.projectId
            )

            // An edit made while it was being published stays pending.
            adopt(saved, etag: etag, draft: draft, base: sent)

            uiState.toastMessage = ToastMessage(String(localized: "Config published"), icon: "checkmark.circle.fill")
            Log.print.info("[RemoteConfig] Template saved for \(self.uiState.project.projectId)")
            analytics.track(.action(.publishRemoteConfig, on: .remoteConfig, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.publishRemoteConfig, on: .remoteConfig, result: .failure, parameters: parameters))
            let message = RemoteConfigTemplateService.isConflict(error) ? RemoteConfigCopy.publishConflict : String(localized: "Failed to publish")
            uiState.toastMessage = ToastMessage(message, icon: "exclamationmark.triangle.fill")
            if let prompt = googleAccess.prompt(for: error, feature: .remoteConfig) {
                isPromptFromPublish = true
                uiState.googleAccessPrompt = prompt
            }
            Log.print.error("[RemoteConfig] Save failed: \(error.localizedDescription)")
        }

        uiState.isSaving = false
    }

    // MARK: - Parameters

    func addParameter(_ name: String, parameter: RemoteConfigParameter) {
        let item = RemoteConfigParameterItem(id: name, name: name, parameter: parameter)
        uiState.parameters.append(item)
        uiState.parameters.sort { $0.name < $1.name }
        updatePendingChanges()
    }

    @discardableResult
    func updateParameter(_ name: String, renamedTo newName: String, parameter: RemoteConfigParameter) -> Bool {
        guard let idx = uiState.parameters.firstIndex(where: { $0.name == name }) else { return false }
        guard newName == name || !uiState.parameters.contains(where: { $0.name == newName }) else {
            uiState.toastMessage = ToastMessage(RemoteConfigCopy.parameterNameTaken, icon: "exclamationmark.triangle.fill")
            return false
        }
        let previous = uiState.parameters[idx]
        uiState.parameters[idx] = RemoteConfigParameterItem(id: newName, name: newName, parameter: parameter,
                                                            group: previous.group, publishedName: previous.publishedName)
        uiState.parameters.sort { $0.name < $1.name }
        updatePendingChanges()
        return true
    }

    func deleteParameter(_ name: String) {
        uiState.parameters.removeAll { $0.name == name }
        if uiState.selectedParameter?.name == name {
            uiState.selectedParameter = nil
        }
        updatePendingChanges()
    }

    // MARK: - Conditions

    func addCondition(_ condition: RemoteConfigCondition) {
        guard !uiState.conditions.contains(where: { $0.name == condition.name }) else { return }
        uiState.conditions.append(condition)
        updatePendingChanges()
    }

    func createCondition(_ condition: RemoteConfigCondition) async -> Bool {
        await publishCondition(condition, replacing: nil)
    }

    func saveConditionEdit(originalName: String, condition: RemoteConfigCondition) async -> Bool {
        await publishCondition(condition, replacing: originalName)
    }

    func loadProjectApps() async throws -> [FirebaseAppModel] {
        guard let provider = createProvider() else {
            throw RemoteConfigProjectAppsError.noCredentials
        }
        let result = await FirebaseProjectAppsService.fetchApps(provider: provider, projectId: uiState.project.projectId)
        // Only a total failure is an error: the picker still lists the
        // platforms that answered.
        if result.allFailed, let error = result.failures.first { throw error }
        Log.print.info("[RemoteConfig] Loaded \(result.apps.count) project apps for the condition editor")
        return result.apps
    }

    /// Publishes a new condition (`originalName == nil`) or an edited one
    /// right away, keeping the unpublished parameter edits.
    private func publishCondition(_ condition: RemoteConfigCondition, replacing originalName: String?) async -> Bool {
        guard !uiState.isSaving else { return false }
        let action: AnalyticsAction = originalName == nil ? .createRemoteConfigCondition : .updateRemoteConfigCondition
        let screen: AnalyticsScreen = originalName == nil ? .remoteConfigAddCondition : .remoteConfigEditCondition
        // Only the shape of the template (counts) — never condition names or expressions.
        func track(_ result: AnalyticsResult) {
            analytics.track(.action(action, on: screen, result: result, parameters: [
                AnalyticsParameterKey.conditionCount: .int(uiState.conditions.count)
            ]))
        }
        let failureIcon = "exclamationmark.triangle.fill"
        let failureMessage = originalName == nil
            ? String(localized: "Failed to create condition")
            : String(localized: "Failed to save condition")
        let isNameTaken = uiState.conditions.contains { $0.name == condition.name && $0.name != originalName }
        guard !isNameTaken else {
            uiState.toastMessage = ToastMessage(String(localized: "A condition with this name already exists"), icon: failureIcon)
            track(.failure)
            return false
        }
        guard let provider = createProvider() else {
            uiState.toastMessage = ToastMessage(String(localized: "No credentials found for this account."), icon: failureIcon)
            track(.failure)
            return false
        }
        uiState.isSaving = true
        defer { uiState.isSaving = false }

        do {
            let projectId = uiState.project.projectId
            let (saved, etag): (RemoteConfigTemplate, String)
            // A copy not published yet ("Duplicate") has nothing to replace
            // there: it is published as a new condition.
            if let originalName, published.conditions.contains(where: { $0.name == originalName }) {
                (saved, etag) = try await RemoteConfigTemplateService.replaceCondition(
                    named: originalName, with: condition, provider: provider, projectId: projectId
                )
            } else {
                (saved, etag) = try await RemoteConfigTemplateService.appendCondition(condition, provider: provider, projectId: projectId)
            }
            // Only this condition was published: every other edit stays
            // pending, on top of the template it was published in.
            var base = published
            var edited = draft
            if let originalName {
                base.replaceCondition(named: originalName, with: condition)
                edited.replaceCondition(named: originalName, with: condition)
            }
            adopt(saved, etag: etag, draft: edited, base: base)
            uiState.toastMessage = ToastMessage(
                originalName == nil ? String(localized: "Condition created") : String(localized: "Condition saved"),
                icon: "checkmark.circle.fill"
            )
            Log.print.info("[RemoteConfig] Condition published for \(projectId) (\(self.uiState.conditions.count) conditions, edit: \(originalName != nil))")
            track(.success)
            return true
        } catch {
            track(.failure)
            switch error as? RemoteConfigTemplateService.AppendConditionError {
            case .duplicateName:
                uiState.toastMessage = ToastMessage(String(localized: "A condition with this name already exists"), icon: failureIcon)
            case .conditionNotFound:
                uiState.toastMessage = ToastMessage(String(localized: "This condition was deleted on Firebase. Refresh and try again."), icon: failureIcon)
            case .missingETag, nil:
                if RemoteConfigTemplateService.isConflict(error) {
                    uiState.toastMessage = ToastMessage(String(localized: "Remote Config changed meanwhile. Try again."), icon: failureIcon)
                } else {
                    uiState.toastMessage = ToastMessage(failureMessage, icon: failureIcon)
                    if let prompt = googleAccess.prompt(for: error, feature: .remoteConfig) {
                        // Like a failed publish: resolving it must not reload
                        // (that would drop the unpublished parameter edits).
                        isPromptFromPublish = true
                        uiState.googleAccessPrompt = prompt
                    }
                }
            }
            Log.print.error("[RemoteConfig] Publish condition failed: \(error.localizedDescription)")
            return false
        }
    }

    func updateCondition(at index: Int, with condition: RemoteConfigCondition) {
        guard index < uiState.conditions.count else { return }
        uiState.conditions[index] = condition
        updatePendingChanges()
    }

    func deleteCondition(at index: Int) {
        guard index < uiState.conditions.count else { return }
        var edited = draft
        edited.deleteCondition(at: index)
        apply(edited)
    }

    func moveCondition(from source: IndexSet, to destination: Int) {
        uiState.conditions.move(fromOffsets: source, toOffset: destination)
        updatePendingChanges()
    }

    func duplicateCondition(_ condition: RemoteConfigCondition) {
        // Names are unique: "_copy", then "_copy2", …
        var name = condition.name + "_copy"
        var suffix = 2
        while uiState.conditions.contains(where: { $0.name == name }) {
            name = condition.name + "_copy\(suffix)"
            suffix += 1
        }
        let copy = RemoteConfigCondition(
            name: name,
            expression: condition.expression,
            tagColor: condition.tagColor,
            description: condition.description
        )
        uiState.conditions.append(copy)
        updatePendingChanges()
    }

    // MARK: - Private Helpers

    private func createProvider() -> APIProviderFirebase? {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else { return nil }
        return BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth)
    }
}
