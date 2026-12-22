import APIProviderFirebase
import Foundation

/// What changed from an older template to a newer one. Facts only: the screens
/// turn them into text.
struct RemoteConfigDiff: Equatable, Sendable {

    /// Sorted by name.
    var parameters: [RemoteConfigParameterChange] = []
    /// In the newer template's order, then the removed ones.
    var conditions: [RemoteConfigConditionChange] = []
    /// `nil` when the conditions both versions have kept their order.
    var conditionOrder: RemoteConfigConditionOrderChange?
    /// Sorted by name.
    var groups: [RemoteConfigGroupChange] = []
    /// The raw JSON differs and nothing above says why: a field this version
    /// of the app doesn't know. Never to be shown as "no changes".
    var hasUnrecognizedChanges = false

    /// Nothing the app can describe changed (see `hasUnrecognizedChanges`).
    var isEmpty: Bool { parameters.isEmpty && conditions.isEmpty && conditionOrder == nil && groups.isEmpty }

    /// Conditions with any change, each counted once.
    var changedConditionCount: Int {
        Set(conditions.map(\.name)).union(conditionOrder?.moved.map(\.name) ?? []).count
    }
}

// MARK: - Kind

enum RemoteConfigChangeKind: String, Hashable, Sendable, CaseIterable {
    case added
    case removed
    case changed
    /// Only its group changed.
    case moved
    /// Only its name changed.
    case renamed
}

// MARK: - Parameters

struct RemoteConfigParameterChange: Identifiable, Equatable, Sendable {

    /// One side of the change: the parameter and the group that owns it.
    struct Side: Equatable, Sendable {
        let parameter: RemoteConfigParameter
        /// `nil` for a parameter outside every group.
        let group: String?

        var type: RemoteConfigParameter.ValueType { RemoteConfigDraft.normalizedType(parameter.valueType) }
        var description: String { parameter.description ?? "" }
    }

    enum Field: Equatable, Sendable {
        case value(RemoteConfigValueChange)
        case type(from: RemoteConfigParameter.ValueType, to: RemoteConfigParameter.ValueType)
        case description(from: String, to: String)
        case group(from: String?, to: String?)
    }

    let name: String
    let kind: RemoteConfigChangeKind
    /// `nil` for an added parameter.
    let old: Side?
    /// `nil` for a removed parameter.
    let new: Side?
    /// Empty for an added or removed parameter: its whole content is new or gone.
    let fields: [Field]

    var id: String { name }
}

/// The default value (`condition == nil`) or a conditional one.
struct RemoteConfigValueChange: Hashable, Sendable {
    let condition: String?
    let old: RemoteConfigValueContent
    let new: RemoteConfigValueContent
    /// How to show it when both sides are texts; `nil` otherwise.
    let text: RemoteConfigTextChange?
}

/// A parameter value, by kind: "use in-app default" is not an empty text.
enum RemoteConfigValueContent: Hashable, Sendable {
    /// There is no value (the conditional value was added or removed).
    case none
    case text(String)
    case inAppDefault
    /// A rollout, a personalization or an experiment.
    case managed(FlagManagedValue)

    init(_ value: RemoteConfigParameterValue?) {
        guard let value else {
            self = .none
            return
        }
        if let managed = FirebaseGrowthMapper.managedValue(value) {
            self = .managed(managed)
        } else if value.useInAppDefault == true {
            self = .inAppDefault
        } else {
            self = value.value.map(Self.text) ?? .none
        }
    }
}

// MARK: - Conditions

struct RemoteConfigConditionChange: Identifiable, Equatable, Sendable {

    enum Field: Equatable, Sendable {
        case name(from: String, to: String)
        case expression(from: String, to: String)
        case color(from: RemoteConfigCondition.TagColor, to: RemoteConfigCondition.TagColor)
        case description(from: String, to: String)
    }

    /// Its name in the newer template (the older one's when removed).
    let name: String
    let kind: RemoteConfigChangeKind
    let old: RemoteConfigCondition?
    let new: RemoteConfigCondition?
    let fields: [Field]

    var id: String { "\(kind.rawValue).\(name)" }
}

/// The first condition that matches wins, so their order is content.
struct RemoteConfigConditionOrderChange: Equatable, Sendable {

    struct Moved: Identifiable, Equatable, Sendable {
        let name: String
        /// Priorities: positions in each whole list, from 1.
        let from: Int
        let to: Int

        var id: String { name }
    }

    /// Every condition's name (the newer one for a renamed condition), in
    /// each template's order.
    let before: [String]
    let after: [String]
    /// The fewest conditions that moved, in the newer order.
    let moved: [Moved]
    /// Parameters with values for two or more conditions whose relative order
    /// changed: another value may win now. Sorted.
    let affectedParameters: [String]
}

// MARK: - Groups

struct RemoteConfigGroupChange: Identifiable, Equatable, Sendable {
    let name: String
    /// `added`, `removed` or `changed` (its description).
    let kind: RemoteConfigChangeKind
    let oldDescription: String
    let newDescription: String

    var id: String { name }
}
