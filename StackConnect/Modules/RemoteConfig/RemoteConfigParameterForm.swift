import Foundation
import APIProviderFirebase

/// The state of the parameter sheet, and the parameter it saves. What the
/// user didn't touch is saved as it was read: a managed value (rollout,
/// personalization, experiment), an in-app default, a missing default value or
/// a missing data type.
struct RemoteConfigParameterForm {

    /// The default value, or the value of one condition.
    struct ValueField: Hashable {
        /// The value as read; `nil` when there was none.
        let original: RemoteConfigParameterValue?
        var text: String
        var usesInAppDefault: Bool

        init(_ original: RemoteConfigParameterValue?) {
            self.original = original
            self.text = original?.value ?? ""
            self.usesInAppDefault = original?.useInAppDefault ?? false
        }

        /// Set when Firebase manages the value: shown, never edited.
        var managedValue: FlagManagedValue? {
            original.flatMap(FirebaseGrowthMapper.managedValue)
        }

        /// The value to save; `nil` when there was none and none was given.
        var value: RemoteConfigParameterValue? {
            if managedValue != nil { return original }
            if usesInAppDefault { return RemoteConfigParameterValue(useInAppDefault: true) }
            let hadNoValue = original?.value == nil && original?.useInAppDefault != true
            if text.isEmpty, hadNoValue { return original }
            return RemoteConfigParameterValue(value: text)
        }
    }

    struct ConditionalEntry: Identifiable {
        let id = UUID()
        let conditionName: String
        var field: ValueField
    }

    private let original: RemoteConfigParameter
    /// Names of the template's other parameters.
    private let takenNames: Set<String>

    var name: String
    var description: String
    var valueType: RemoteConfigParameter.ValueType
    var defaultValue: ValueField
    var conditionalValues: [ConditionalEntry]

    init(item: RemoteConfigParameterItem, existingNames: Set<String>) {
        original = item.parameter
        takenNames = existingNames.subtracting([item.name])
        name = item.name
        description = item.parameter.description ?? ""
        valueType = item.valueType
        defaultValue = ValueField(item.parameter.defaultValue)
        conditionalValues = (item.parameter.conditionalValues ?? [:])
            .sorted { $0.key < $1.key }
            .map { ConditionalEntry(conditionName: $0.key, field: ValueField($0.value)) }
    }

    // MARK: - Validation

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var isNameTaken: Bool { takenNames.contains(trimmedName) }

    var isValid: Bool { !trimmedName.isEmpty && !isNameTaken }

    /// The data types to pick from, with the parameter's own one when this
    /// version doesn't know it.
    var selectableTypes: [RemoteConfigParameter.ValueType] {
        let known = RemoteConfigParameter.ValueType.allCases
        guard let read = original.valueType, !known.contains(read) else { return known }
        return known + [read]
    }

    // MARK: - Condition values

    func availableConditions(_ conditions: [RemoteConfigCondition]) -> [RemoteConfigCondition] {
        conditions.filter { condition in !conditionalValues.contains { $0.conditionName == condition.name } }
    }

    mutating func addConditionalValue(for conditionName: String) {
        conditionalValues.append(ConditionalEntry(conditionName: conditionName, field: ValueField(RemoteConfigParameterValue(value: ""))))
    }

    /// Removes the values at `offsets`, except the managed ones.
    mutating func removeConditionalValues(at offsets: IndexSet) {
        let entries = conditionalValues
        conditionalValues.remove(atOffsets: offsets.filteredIndexSet { entries.indices.contains($0) && entries[$0].field.managedValue == nil })
    }

    // MARK: - Result

    /// The parameter to save.
    var parameter: RemoteConfigParameter {
        var values: [String: RemoteConfigParameterValue] = [:]
        for entry in conditionalValues {
            values[entry.conditionName] = entry.field.value ?? RemoteConfigParameterValue(value: "")
        }
        var parameter = original
        parameter.defaultValue = defaultValue.value
        parameter.conditionalValues = values.isEmpty ? nil : values
        parameter.description = description.isEmpty ? nil : description
        if valueType != (original.valueType ?? RemoteConfigParameter.ValueType.string) {
            parameter.valueType = valueType
        }
        return parameter
    }
}
