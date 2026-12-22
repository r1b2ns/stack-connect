import Foundation

// MARK: - Protocol

/// The "New Flag" / "Edit Flag" form: the flag's key, description, type,
/// default value and the value served to each audience.
@MainActor
protocol GrowthFlagEditViewModelProtocol: ObservableObject {
    var uiState: GrowthFlagEditUiState { get set }
    func addValue(for audience: Audience)
    func removeValues(at offsets: IndexSet)
    /// The flag the form describes, or `nil` while it isn't valid.
    func makeFlag() -> GrowthFlag?
}

// MARK: - UiState

struct GrowthFlagEditUiState {

    /// One audience's value.
    struct AudienceValue: Identifiable, Hashable {
        var id: String { audienceName }
        let audienceName: String
        var text: String
        /// The audience gets the value compiled into the app.
        var usesInAppDefault: Bool
        /// The value is managed by the service (rollout, personalization,
        /// experiment): shown as such, never edited nor removed.
        var managedValue: FlagManagedValue? = nil
    }

    let isNew: Bool
    /// The flag as it was opened (or a blank one for a new flag).
    let original: GrowthFlag
    let traits: GrowthFlagsTraits
    /// The project's audiences, in evaluation order.
    let audiences: [Audience]
    /// Keys taken by the project's other flags.
    let takenKeys: Set<String>

    var key: String
    var description: String
    var valueType: FlagValueType
    var defaultText: String
    var usesInAppDefault: Bool
    /// In the audiences' evaluation order.
    var values: [AudienceValue]

    init(flag: GrowthFlag, isNew: Bool, traits: GrowthFlagsTraits, audiences: [Audience], takenKeys: Set<String>) {
        self.isNew = isNew
        self.original = flag
        self.traits = traits
        self.audiences = audiences
        self.takenKeys = takenKeys.subtracting(isNew ? [] : [flag.key])
        self.key = flag.key
        self.description = flag.description ?? ""
        self.valueType = flag.valueType
        self.defaultText = flag.defaultValue?.text ?? ""
        self.usesInAppDefault = flag.usesInAppDefault
        let variants = Dictionary(flag.variants.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        // Values follow the rules (evaluation order); a variant without a rule
        // keeps its place after them.
        var ordered = flag.rules.compactMap { variants[$0.variantKey] }
        ordered += flag.variants.filter { variant in !ordered.contains { $0.key == variant.key } }
        self.values = ordered.map {
            AudienceValue(audienceName: $0.key, text: $0.value?.text ?? "",
                          usesInAppDefault: $0.value == nil && $0.managedValue == nil, managedValue: $0.managedValue)
        }
    }

    var trimmedKey: String { key.trimmingCharacters(in: .whitespaces) }

    var isKeyTaken: Bool { takenKeys.contains(trimmedKey) }

    var isValid: Bool { !trimmedKey.isEmpty && !isKeyTaken }

    /// Audiences without a value yet, for "Add Audience Value".
    var availableAudiences: [Audience] {
        audiences.filter { audience in !values.contains { $0.audienceName == audience.name } }
    }
}

// MARK: - Implementation

@MainActor
final class GrowthFlagEditViewModel: GrowthFlagEditViewModelProtocol {

    @Published var uiState: GrowthFlagEditUiState

    init(flag: GrowthFlag, isNew: Bool, traits: GrowthFlagsTraits, audiences: [Audience], takenKeys: Set<String>) {
        self.uiState = GrowthFlagEditUiState(flag: flag, isNew: isNew, traits: traits, audiences: audiences, takenKeys: takenKeys)
    }

    func addValue(for audience: Audience) {
        guard !uiState.values.contains(where: { $0.audienceName == audience.name }) else { return }
        uiState.values.append(.init(audienceName: audience.name, text: uiState.valueType == .bool ? "true" : "", usesInAppDefault: false))
        let order = Dictionary(uiState.audiences.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        uiState.values.sort { (order[$0.audienceName] ?? .max) < (order[$1.audienceName] ?? .max) }
    }

    func removeValues(at offsets: IndexSet) {
        // A managed value belongs to its rollout or experiment: it stays.
        let removable = offsets.filteredIndexSet { uiState.values.indices.contains($0) && uiState.values[$0].managedValue == nil }
        uiState.values.remove(atOffsets: removable)
    }

    func makeFlag() -> GrowthFlag? {
        let state = uiState
        guard state.isValid else { return nil }
        var flag = state.original
        flag.key = state.trimmedKey
        flag.description = state.description.isEmpty ? nil : state.description
        flag.valueType = state.valueType
        let isDefaultManaged = state.original.managedDefaultValue != nil
        let usesInAppDefault = state.traits.supportsInAppDefault && state.usesInAppDefault && !isDefaultManaged
        flag.usesInAppDefault = usesInAppDefault
        if usesInAppDefault || isDefaultManaged {
            // `managedDefaultValue`, kept from the original, is published.
            flag.defaultValue = nil
        } else if state.original.hasNoDefaultValue, state.defaultText.isEmpty {
            // The parameter had no default and the user typed none: it keeps
            // having none (an empty field never adds an empty-string default).
            flag.defaultValue = nil
        } else {
            flag.defaultValue = FlagValue(text: state.defaultText, as: state.valueType)
        }

        let audiencesByName = Dictionary(state.audiences.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let previousRules = Dictionary(state.original.rules.map { ($0.variantKey, $0) }, uniquingKeysWith: { first, _ in first })
        flag.variants = state.values.map { value in
            guard value.managedValue == nil else {
                return FlagVariant(key: value.audienceName, name: nil, value: nil, managedValue: value.managedValue)
            }
            return FlagVariant(
                key: value.audienceName,
                name: nil,
                value: value.usesInAppDefault && state.traits.supportsInAppDefault ? nil : FlagValue(text: value.text, as: state.valueType)
            )
        }
        flag.rules = state.values.compactMap { value in
            if let audience = audiencesByName[value.audienceName] {
                return FlagRule(audienceId: audience.id, variantKey: value.audienceName, rolloutFraction: nil)
            }
            // A value for an audience the project doesn't have: keep its rule.
            return previousRules[value.audienceName]
        }
        return flag
    }
}

// MARK: - Detail

/// What the flag detail shows: the default value, then each audience's value
/// in evaluation order (the first matching audience wins).
struct GrowthFlagDetailModel: Equatable {

    struct Row: Equatable, Identifiable {
        var id: String { audienceName }
        let audienceName: String
        /// `nil` when the audience is unknown to the project.
        let audienceSummary: String?
        let value: String
    }

    let flag: GrowthFlag
    let defaultValue: String
    let rows: [Row]
    /// Remote Config: the parameter group that owns the flag.
    let group: String?

    init(flag: GrowthFlag, document: GrowthFlagsDocument) {
        self.flag = flag
        self.defaultValue = flag.displayValue
        self.group = flag.parameterGroup
        let variants = Dictionary(flag.variants.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let inAppDefault = String(localized: "(in-app default)")
        var rows: [Row] = flag.rules.map { rule in
            let audience = document.audience(id: rule.audienceId)
            let variant = variants[rule.variantKey]
            let value = variant?.managedValue?.title ?? variant?.value?.text ?? inAppDefault
            return Row(audienceName: audience?.name ?? rule.variantKey, audienceSummary: audience?.summary, value: value)
        }
        let ruled = Set(flag.rules.map(\.variantKey))
        rows += flag.variants.filter { !ruled.contains($0.key) }.map {
            Row(audienceName: $0.key, audienceSummary: nil, value: $0.managedValue?.title ?? $0.value?.text ?? inAppDefault)
        }
        self.rows = rows
    }
}
