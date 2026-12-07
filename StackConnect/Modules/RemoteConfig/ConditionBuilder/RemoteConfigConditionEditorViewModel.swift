import Foundation
import APIProviderFirebase

// MARK: - Protocol

@MainActor
protocol RemoteConfigConditionEditorViewModelProtocol: ObservableObject {
    var uiState: RemoteConfigConditionEditorUiState { get set }
    /// Loads the project's apps for the "App" rule picker.
    func loadApps() async
    func addRule()
    func removeRule(id: UUID)
    func changeType(of id: UUID, to type: RemoteConfigRuleType)
    /// App rule: picks `app` (its app ID goes in `app.id == '…'`).
    func selectApp(_ app: FirebaseAppModel, for id: UUID)
    /// App rule: types the app ID instead of picking it (or back).
    func setManualAppId(_ isManual: Bool, for id: UUID)
    /// Switches between the rule builder and a raw expression field, which
    /// starts from the compiled rules.
    func setManualExpression(_ isManual: Bool)
    /// Publishes the condition; `true` once it is saved (the sheet closes).
    func save() async -> Bool
}

// MARK: - UiState

struct RemoteConfigConditionEditorUiState {
    /// Condition names are limited to 100 characters by Remote Config.
    static let maxNameLength = 100

    enum Mode: Equatable {
        case create
        /// Editing the condition named `originalName`.
        case edit(originalName: String)
    }

    /// The project's apps for the "App" rule.
    enum AppsState: Equatable {
        case idle
        case loading
        case loaded([FirebaseAppModel])
        case failed
    }

    var mode: Mode = .create
    var name = ""
    /// Purple, like the console's "Define a new condition".
    var tagColor: RemoteConfigCondition.TagColor = .purple
    var conditionDescription = ""
    var rules: [RemoteConfigConditionRule] = [RemoteConfigConditionRule()]
    var isManualExpression = false
    var manualExpression = ""
    /// The edited expression isn't a form the builder writes: it is shown
    /// raw, in manual mode.
    var isUnparsedExpression = false
    var isSaving = false
    var apps: AppsState = .idle
    /// Names of the other conditions of the template (the edited one excluded).
    var existingNames: Set<String> = []

    var isEditing: Bool { mode != .create }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var isDuplicateName: Bool {
        existingNames.contains(trimmedName)
    }

    var isNameTooLong: Bool {
        trimmedName.count > Self.maxNameLength
    }

    /// The loaded apps; empty while loading or after a failure.
    var loadedApps: [FirebaseAppModel] {
        if case .loaded(let apps) = apps { return apps }
        return []
    }

    /// The App rule picks from the project's apps (some were loaded and the
    /// user didn't choose to type the ID).
    func usesAppPicker(_ rule: RemoteConfigConditionRule) -> Bool {
        rule.type == .app && !rule.usesManualAppId && !loadedApps.isEmpty
    }

    /// The loaded app whose app ID the rule holds.
    func selectedApp(of rule: RemoteConfigConditionRule) -> FirebaseAppModel? {
        guard rule.type == .app, !rule.value.isEmpty else { return nil }
        return loadedApps.first { $0.appId == rule.value }
    }

    /// The expression to publish: the raw field in manual mode, the compiled
    /// rules otherwise (`nil` while a rule is incomplete or there is none).
    var expression: String? {
        if isManualExpression {
            return RemoteConfigConditionRule.nonEmpty(manualExpression)
        }
        return RemoteConfigConditionExpression.compile(rules)
    }

    var canSave: Bool {
        !trimmedName.isEmpty && !isDuplicateName && !isNameTooLong && expression != nil
    }

    /// The condition to publish; `nil` until `canSave`.
    var condition: RemoteConfigCondition? {
        guard canSave, let expression else { return nil }
        let description = conditionDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return RemoteConfigCondition(
            name: trimmedName,
            expression: expression,
            tagColor: tagColor,
            description: description.isEmpty ? nil : description
        )
    }
}

// MARK: - Implementation

@MainActor
final class RemoteConfigConditionEditorViewModel: RemoteConfigConditionEditorViewModelProtocol {

    @Published var uiState: RemoteConfigConditionEditorUiState

    private let fetchApps: () async throws -> [FirebaseAppModel]
    private let onSave: (RemoteConfigCondition) async -> Bool

    /// - Parameters:
    ///   - existingNames: names of the template's conditions.
    ///   - editing: the condition being edited; `nil` to create one. Its
    ///     expression is parsed back into rules, or shown raw when the
    ///     builder can't represent it.
    ///   - fetchApps: the project's apps (`RemoteConfigViewModelProtocol.loadProjectApps`).
    ///   - onSave: publishes the condition, `true` on success
    ///     (`createCondition` / `saveConditionEdit`).
    init(
        existingNames: Set<String>,
        editing: RemoteConfigCondition? = nil,
        fetchApps: @escaping () async throws -> [FirebaseAppModel],
        onSave: @escaping (RemoteConfigCondition) async -> Bool
    ) {
        var state = RemoteConfigConditionEditorUiState(existingNames: existingNames)
        if let editing {
            state.mode = .edit(originalName: editing.name)
            state.existingNames.remove(editing.name)
            state.name = editing.name
            state.conditionDescription = editing.description ?? ""
            if let tagColor = editing.tagColor, tagColor != .unspecified {
                state.tagColor = tagColor
            }
            let expression = editing.expression ?? ""
            if let rules = RemoteConfigConditionParser.parse(expression) {
                state.rules = rules
            } else {
                state.rules = []
                state.isManualExpression = true
                state.isUnparsedExpression = !expression.isEmpty
                state.manualExpression = expression
            }
        }
        self.uiState = state
        self.fetchApps = fetchApps
        self.onSave = onSave
    }

    func loadApps() async {
        guard uiState.apps != .loading else { return }
        uiState.apps = .loading
        do {
            let apps = try await fetchApps()
            uiState.apps = .loaded(apps)
        } catch {
            uiState.apps = .failed
            Log.print.error("[RemoteConfig] Condition editor apps load failed: \(error.localizedDescription)")
        }
    }

    func addRule() {
        uiState.rules.append(RemoteConfigConditionRule())
    }

    func removeRule(id: UUID) {
        uiState.rules.removeAll { $0.id == id }
    }

    func changeType(of id: UUID, to type: RemoteConfigRuleType) {
        guard let index = uiState.rules.firstIndex(where: { $0.id == id }) else { return }
        uiState.rules[index] = uiState.rules[index].changingType(to: type)
    }

    func selectApp(_ app: FirebaseAppModel, for id: UUID) {
        guard let index = uiState.rules.firstIndex(where: { $0.id == id }), uiState.rules[index].type == .app else { return }
        uiState.rules[index].value = app.appId
        uiState.rules[index].usesManualAppId = false
    }

    func setManualAppId(_ isManual: Bool, for id: UUID) {
        guard let index = uiState.rules.firstIndex(where: { $0.id == id }) else { return }
        uiState.rules[index].usesManualAppId = isManual
    }

    func setManualExpression(_ isManual: Bool) {
        if isManual, RemoteConfigConditionRule.nonEmpty(uiState.manualExpression) == nil {
            uiState.manualExpression = RemoteConfigConditionExpression.compile(uiState.rules) ?? ""
        }
        if !isManual, uiState.isUnparsedExpression {
            // Back to the builder: start over from what it can represent.
            uiState.isUnparsedExpression = false
            if uiState.rules.isEmpty { uiState.rules = [RemoteConfigConditionRule()] }
        }
        uiState.isManualExpression = isManual
    }

    func save() async -> Bool {
        guard !uiState.isSaving, let condition = uiState.condition else { return false }
        uiState.isSaving = true
        let saved = await onSave(condition)
        uiState.isSaving = false
        Log.print.info("[RemoteConfig] Condition editor save finished (rules: \(self.uiState.rules.count), edit: \(self.uiState.isEditing), success: \(saved))")
        return saved
    }
}
