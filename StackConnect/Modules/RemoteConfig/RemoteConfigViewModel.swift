import Foundation
import APIProviderFirebase
import StackProtocols

// MARK: - Protocol

@MainActor
protocol RemoteConfigViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigUiState { get set }
    func load() async
    func refresh() async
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

// MARK: - UiState

struct RemoteConfigUiState {
    var project: FirebaseProjectModel
    var account: AccountModel
    var parameters: [RemoteConfigParameterItem] = []
    var conditions: [RemoteConfigCondition] = []
    var version: RemoteConfigVersion?
    var isLoading = false
    var isSaving = false
    var error: String?
    var toastMessage: ToastMessage?
    var selectedParameter: RemoteConfigParameterItem?
    var showCreateParameter = false
    var etag: String = "*"
    var searchQuery = ""
    /// Set instead of loading for a Google sign-in account that hasn't granted
    /// Remote Config's scope, or whose sign-in expired (`GoogleAccessRecovery`).
    var googleAccessPrompt: GoogleAccessPrompt?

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

    // Internal template (the full template we work with)
    private var currentTemplate: RemoteConfigTemplate = RemoteConfigTemplate()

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

    func load() async {
        await performLoad()
    }

    /// Pull-to-refresh: same load, tracked as a `refresh` action with its outcome.
    func refresh() async {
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

    private func performLoad() async {
        uiState.isLoading = true
        uiState.error = nil
        isPromptFromPublish = false

        // Google sign-in without Remote Config's scope: explain and ask first,
        // never call the API for a certain 403 (plan G3).
        uiState.googleAccessPrompt = googleAccess.promptBeforeLoading(.remoteConfig)
        guard uiState.googleAccessPrompt == nil else {
            uiState.isLoading = false
            return
        }

        guard let provider = createProvider() else {
            uiState.error = String(localized: "No credentials found for this account.")
            uiState.isLoading = false
            return
        }

        do {
            let (template, etag) = try await RemoteConfigTemplateService.fetch(provider: provider, projectId: uiState.project.projectId)

            currentTemplate = template
            uiState.etag = etag
            uiState.version = template.version
            uiState.conditions = template.conditions ?? []
            uiState.parameters = buildParameterItems(from: template)

            Log.print.info("[RemoteConfig] Loaded \(self.uiState.parameters.count) parameters, \(self.uiState.conditions.count) conditions for project \(self.uiState.project.projectId)")
        } catch {
            if let prompt = googleAccess.prompt(for: error, feature: .remoteConfig) {
                uiState.googleAccessPrompt = prompt
                Log.print.error("[RemoteConfig] Load failed: \(error.localizedDescription)")
            } else if let message = googleAccess.unavailableMessage(for: error) {
                uiState.error = message
            } else {
                uiState.error = error.userFacingMessage
                Log.print.error("[RemoteConfig] Load failed: \(error.localizedDescription)")
            }
        }

        uiState.isLoading = false
    }

    // MARK: - Save

    func saveTemplate() async {
        analytics.track(.buttonTap(.publish, on: .remoteConfig))
        // Only the shape of the template (counts) — never parameter keys or values.
        let parameters: [String: AnalyticsValue] = [
            AnalyticsParameterKey.count: .int(uiState.parameters.count),
            AnalyticsParameterKey.conditionCount: .int(uiState.conditions.count)
        ]
        guard let provider = createProvider() else {
            analytics.track(.action(.publishRemoteConfig, on: .remoteConfig, result: .failure, parameters: parameters))
            return
        }
        uiState.isSaving = true

        // Rebuild template from current state
        let updatedTemplate = buildTemplate()

        do {
            let (saved, etag) = try await RemoteConfigTemplateService.publish(
                updatedTemplate,
                etag: uiState.etag,
                provider: provider,
                projectId: uiState.project.projectId
            )

            currentTemplate = saved
            uiState.etag = etag
            uiState.version = saved.version
            uiState.conditions = saved.conditions ?? []
            uiState.parameters = buildParameterItems(from: saved)

            uiState.toastMessage = ToastMessage(String(localized: "Config published"), icon: "checkmark.circle.fill")
            Log.print.info("[RemoteConfig] Template saved for \(self.uiState.project.projectId)")
            analytics.track(.action(.publishRemoteConfig, on: .remoteConfig, result: .success, parameters: parameters))
        } catch {
            analytics.track(.action(.publishRemoteConfig, on: .remoteConfig, result: .failure, parameters: parameters))
            uiState.toastMessage = ToastMessage(String(localized: "Failed to publish"), icon: "exclamationmark.triangle.fill")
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
    }

    @discardableResult
    func updateParameter(_ name: String, renamedTo newName: String, parameter: RemoteConfigParameter) -> Bool {
        guard let idx = uiState.parameters.firstIndex(where: { $0.name == name }) else { return false }
        guard newName == name || !uiState.parameters.contains(where: { $0.name == newName }) else {
            uiState.toastMessage = ToastMessage(RemoteConfigCopy.parameterNameTaken, icon: "exclamationmark.triangle.fill")
            return false
        }
        let group = uiState.parameters[idx].group
        uiState.parameters[idx] = RemoteConfigParameterItem(id: newName, name: newName, parameter: parameter, group: group)
        uiState.parameters.sort { $0.name < $1.name }
        return true
    }

    func deleteParameter(_ name: String) {
        uiState.parameters.removeAll { $0.name == name }
        if uiState.selectedParameter?.name == name {
            uiState.selectedParameter = nil
        }
    }

    // MARK: - Conditions

    func addCondition(_ condition: RemoteConfigCondition) {
        guard !uiState.conditions.contains(where: { $0.name == condition.name }) else { return }
        uiState.conditions.append(condition)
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
            if let originalName {
                (saved, etag) = try await RemoteConfigTemplateService.replaceCondition(
                    named: originalName, with: condition, provider: provider, projectId: projectId
                )
            } else {
                (saved, etag) = try await RemoteConfigTemplateService.appendCondition(condition, provider: provider, projectId: projectId)
            }
            // The parameters keep the user's unpublished edits: only the
            // template's revision and conditions follow the published one,
            // plus a rename of the edited condition.
            currentTemplate = saved
            uiState.etag = etag
            uiState.version = saved.version
            uiState.conditions = saved.conditions ?? []
            if let originalName, originalName != condition.name {
                uiState.parameters = uiState.parameters.map { item in
                    var item = item
                    item.parameter = RemoteConfigTemplateService.renamingCondition(originalName, to: condition.name, in: item.parameter)
                    return item
                }
            }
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
    }

    func deleteCondition(at index: Int) {
        guard index < uiState.conditions.count else { return }
        uiState.conditions.remove(at: index)
    }

    func moveCondition(from source: IndexSet, to destination: Int) {
        uiState.conditions.move(fromOffsets: source, toOffset: destination)
    }

    func duplicateCondition(_ condition: RemoteConfigCondition) {
        var copy = condition
        copy = RemoteConfigCondition(
            name: condition.name + "_copy",
            expression: condition.expression,
            tagColor: condition.tagColor,
            description: condition.description
        )
        uiState.conditions.append(copy)
    }

    // MARK: - Private Helpers

    private func buildParameterItems(from template: RemoteConfigTemplate) -> [RemoteConfigParameterItem] {
        RemoteConfigTemplateService.entries(of: template).map {
            RemoteConfigParameterItem(id: $0.name, name: $0.name, parameter: $0.parameter, group: $0.group)
        }
    }

    private func buildTemplate() -> RemoteConfigTemplate {
        RemoteConfigTemplateService.template(
            entries: uiState.parameters.map { .init(name: $0.name, parameter: $0.parameter, group: $0.group) },
            conditions: uiState.conditions,
            groups: RemoteConfigTemplateService.groups(of: currentTemplate)
        )
    }

    private func createProvider() -> APIProviderFirebase? {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(uiState.account.id)") else { return nil }
        return BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth)
    }
}
