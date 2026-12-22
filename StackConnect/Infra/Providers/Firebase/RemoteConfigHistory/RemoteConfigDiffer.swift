import APIProviderFirebase
import Foundation

/// Compares two versions of a template, always from the older to the newer.
/// Pure: no network, no UI, no localized text. Call it off the main actor, a
/// template can hold thousands of parameters.
enum RemoteConfigDiffer {

    static func diff(from old: RemoteConfigSnapshot, to new: RemoteConfigSnapshot) -> RemoteConfigDiff {
        var diff = diff(from: old.template, to: new.template)
        diff.hasUnrecognizedChanges = diff.isEmpty && old.rawJSON != new.rawJSON
        return diff
    }

    static func diff(from old: RemoteConfigTemplate, to new: RemoteConfigTemplate) -> RemoteConfigDiff {
        let conditions = ConditionPairing(old: old.conditions ?? [], new: new.conditions ?? [])
        let order = conditions.order(parameters: new)
        return RemoteConfigDiff(
            parameters: parameterChanges(from: old, to: new, conditions: conditions),
            conditions: conditions.changes(),
            conditionOrder: order,
            groups: groupChanges(from: old, to: new)
        )
    }

    // MARK: - Parameters

    private static func parameterChanges(from old: RemoteConfigTemplate, to new: RemoteConfigTemplate,
                                         conditions: ConditionPairing) -> [RemoteConfigParameterChange] {
        func items(_ template: RemoteConfigTemplate) -> [String: RemoteConfigParameterItem] {
            RemoteConfigDraft.byName(RemoteConfigDraft(template: template).parameters, \.name)
        }
        let before = items(old).mapValues { item in
            // A renamed condition is still the same one for its values.
            var item = item
            if let values = item.parameter.conditionalValues, values.keys.contains(where: { conditions.newNames[$0] != nil }) {
                item.parameter.conditionalValues = Dictionary(
                    values.map { (conditions.newNames[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: { first, _ in first }
                )
            }
            return item
        }
        let after = items(new)

        return Set(before.keys).union(after.keys).sorted().compactMap { name in
            change(name: name, from: before[name], to: after[name], conditions: conditions)
        }
    }

    private static func change(name: String, from old: RemoteConfigParameterItem?, to new: RemoteConfigParameterItem?,
                               conditions: ConditionPairing) -> RemoteConfigParameterChange? {
        func side(_ item: RemoteConfigParameterItem) -> RemoteConfigParameterChange.Side {
            .init(parameter: item.parameter, group: item.group)
        }
        guard let old, let new else {
            return RemoteConfigParameterChange(name: name, kind: old == nil ? .added : .removed,
                                               old: old.map(side), new: new.map(side), fields: [])
        }
        guard !RemoteConfigDraft.isSame(old, new) else { return nil }
        let fields = fields(from: side(old), to: side(new), conditions: conditions)
        // Nothing the user would see: "no value" written in two ways.
        guard !fields.isEmpty else { return nil }
        let isMove = fields.allSatisfy { if case .group = $0 { true } else { false } }
        return RemoteConfigParameterChange(name: name, kind: isMove ? .moved : .changed, old: side(old), new: side(new), fields: fields)
    }

    private static func fields(from old: RemoteConfigParameterChange.Side, to new: RemoteConfigParameterChange.Side,
                               conditions: ConditionPairing) -> [RemoteConfigParameterChange.Field] {
        let isJSON = old.type == .json || new.type == .json
        func value(_ condition: String?, _ old: RemoteConfigParameterValue?, _ new: RemoteConfigParameterValue?) -> RemoteConfigParameterChange.Field? {
            let old = RemoteConfigValueContent(old), new = RemoteConfigValueContent(new)
            guard old != new else { return nil }
            var text: RemoteConfigTextChange?
            if case .text(let old) = old, case .text(let new) = new {
                text = .make(from: old, to: new, isJSON: isJSON)
            }
            return .value(RemoteConfigValueChange(condition: condition, old: old, new: new, text: text))
        }

        var fields = [value(nil, old.parameter.defaultValue, new.parameter.defaultValue)].compactMap { $0 }
        let before = old.parameter.conditionalValues ?? [:], after = new.parameter.conditionalValues ?? [:]
        fields += conditions.sorted(Set(before.keys).union(after.keys)).compactMap { value($0, before[$0], after[$0]) }
        if old.description != new.description { fields.append(.description(from: old.description, to: new.description)) }
        if old.type != new.type { fields.append(.type(from: old.type, to: new.type)) }
        if old.group != new.group { fields.append(.group(from: old.group, to: new.group)) }
        return fields
    }

    // MARK: - Groups

    private static func groupChanges(from old: RemoteConfigTemplate, to new: RemoteConfigTemplate) -> [RemoteConfigGroupChange] {
        let before = old.parameterGroups ?? [:], after = new.parameterGroups ?? [:]
        return Set(before.keys).union(after.keys).sorted().compactMap { name in
            let oldDescription = before[name]?.description ?? "", newDescription = after[name]?.description ?? ""
            let kind: RemoteConfigChangeKind
            if before[name] == nil {
                kind = .added
            } else if after[name] == nil {
                kind = .removed
            } else if oldDescription != newDescription {
                kind = .changed
            } else {
                return nil
            }
            return RemoteConfigGroupChange(name: name, kind: kind, oldDescription: oldDescription, newDescription: newDescription)
        }
    }
}

// MARK: - Conditions

/// Which condition of the newer template is which of the older one: by name,
/// or a rename.
private struct ConditionPairing {

    let old: [RemoteConfigCondition]
    let new: [RemoteConfigCondition]
    /// Old name → new name, for the renamed conditions only.
    let newNames: [String: String]

    private let oldByNewName: [String: RemoteConfigCondition]
    private let newPositions: [String: Int]

    init(old: [RemoteConfigCondition], new: [RemoteConfigCondition]) {
        self.old = old
        self.new = new

        // A rename: one removed and one added condition with the same
        // expression, and no other candidate on either side.
        let oldNames = Set(old.map(\.name)), currentNames = Set(new.map(\.name))
        let removed = Dictionary(grouping: old.filter { !currentNames.contains($0.name) }) { $0.expression ?? "" }
        let added = Dictionary(grouping: new.filter { !oldNames.contains($0.name) }) { $0.expression ?? "" }
        var newNames: [String: String] = [:]
        for (expression, candidates) in removed {
            guard candidates.count == 1, let match = added[expression], match.count == 1 else { continue }
            newNames[candidates[0].name] = match[0].name
        }
        self.newNames = newNames
        oldByNewName = RemoteConfigDraft.byName(old) { newNames[$0.name] ?? $0.name }
        newPositions = Dictionary(new.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// `names` in the newer template's order, then the ones it doesn't have.
    func sorted(_ names: Set<String>) -> [String] {
        names.sorted { (newPositions[$0] ?? .max, $0) < (newPositions[$1] ?? .max, $1) }
    }

    // MARK: Changes

    func changes() -> [RemoteConfigConditionChange] {
        let current = new.compactMap { condition -> RemoteConfigConditionChange? in
            guard let previous = oldByNewName[condition.name] else {
                return RemoteConfigConditionChange(name: condition.name, kind: .added, old: nil, new: condition, fields: [])
            }
            guard !RemoteConfigDraft.isSame(previous, condition) else { return nil }
            let fields = fields(from: previous, to: condition)
            let isRename = fields.allSatisfy { if case .name = $0 { true } else { false } }
            return RemoteConfigConditionChange(name: condition.name, kind: isRename ? .renamed : .changed,
                                               old: previous, new: condition, fields: fields)
        }
        let removed = old.filter { newPositions[newNames[$0.name] ?? $0.name] == nil }.map {
            RemoteConfigConditionChange(name: $0.name, kind: .removed, old: $0, new: nil, fields: [])
        }
        return current + removed
    }

    private func fields(from old: RemoteConfigCondition, to new: RemoteConfigCondition) -> [RemoteConfigConditionChange.Field] {
        var fields: [RemoteConfigConditionChange.Field] = []
        if old.name != new.name { fields.append(.name(from: old.name, to: new.name)) }
        let oldExpression = old.expression ?? "", newExpression = new.expression ?? ""
        if oldExpression != newExpression { fields.append(.expression(from: oldExpression, to: newExpression)) }
        let oldColor = old.tagColor ?? .unspecified, newColor = new.tagColor ?? .unspecified
        if oldColor != newColor { fields.append(.color(from: oldColor, to: newColor)) }
        let oldDescription = old.description ?? "", newDescription = new.description ?? ""
        if oldDescription != newDescription { fields.append(.description(from: oldDescription, to: newDescription)) }
        return fields
    }

    // MARK: Order

    func order(parameters template: RemoteConfigTemplate) -> RemoteConfigConditionOrderChange? {
        let before = old.map { newNames[$0.name] ?? $0.name }
        let oldPositions = Dictionary(before.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

        // Only the conditions on both sides: adding or removing one moves
        // nothing.
        let shared = new.map(\.name).filter { oldPositions[$0] != nil }
        let kept = Set(LongestIncreasingSubsequence.positions(in: shared.compactMap { oldPositions[$0] }))
        let moved = shared.indices.filter { !kept.contains($0) }.map { index in
            let name = shared[index]
            return RemoteConfigConditionOrderChange.Moved(name: name, from: (oldPositions[name] ?? 0) + 1, to: (newPositions[name] ?? 0) + 1)
        }
        guard !moved.isEmpty else { return nil }

        let affected = RemoteConfigTemplateService.entries(of: template).filter { entry in
            let positions = sorted(Set((entry.parameter.conditionalValues ?? [:]).keys)).compactMap { name in
                newPositions[name] == nil ? nil : oldPositions[name]
            }
            return zip(positions, positions.dropFirst()).contains { $0 > $1 }
        }
        return RemoteConfigConditionOrderChange(before: before, after: new.map(\.name), moved: moved, affectedParameters: affected.map(\.name))
    }
}
