import Foundation
import APIProviderFirebase

// MARK: - Draft

/// The part of a template the Remote Config screen edits: its parameters
/// (with their group) and its conditions, in evaluation order. The screen
/// compares its draft with the one last read or published to know what is
/// left to publish. Pure: no network, no UI.
struct RemoteConfigDraft {

    /// Sorted by name.
    var parameters: [RemoteConfigParameterItem] = []
    var conditions: [RemoteConfigCondition] = []

    init(parameters: [RemoteConfigParameterItem] = [], conditions: [RemoteConfigCondition] = []) {
        self.parameters = parameters
        self.conditions = conditions
    }

    init(template: RemoteConfigTemplate) {
        parameters = RemoteConfigTemplateService.entries(of: template).map {
            RemoteConfigParameterItem(id: $0.name, name: $0.name, parameter: $0.parameter, group: $0.group, publishedName: $0.name)
        }
        conditions = template.conditions ?? []
    }

    /// The template to publish. `groups` are kept even without parameters. A
    /// value for a condition that isn't in the draft is never sent.
    func template(groups: [GrowthParameterGroup]) -> RemoteConfigTemplate {
        RemoteConfigTemplateService.template(
            entries: droppingValuesOfMissingConditions().parameters.map { .init(name: $0.name, parameter: $0.parameter, group: $0.group) },
            conditions: conditions,
            groups: groups
        )
    }

    /// Deletes a condition and its values in the parameters that use it.
    mutating func deleteCondition(at index: Int) {
        conditions.remove(at: index)
        self = droppingValuesOfMissingConditions()
    }

    /// Without the conditional values of conditions that aren't in the draft.
    private func droppingValuesOfMissingConditions() -> RemoteConfigDraft {
        let names = Set(conditions.map(\.name))
        var result = self
        for index in parameters.indices {
            result.parameters[index].parameter = RemoteConfigTemplateService.keepingConditions(names, in: parameters[index].parameter)
        }
        return result
    }

    /// Replaces the condition named `name`, renaming it in the parameters'
    /// conditional values.
    mutating func replaceCondition(named name: String, with condition: RemoteConfigCondition) {
        guard let index = conditions.firstIndex(where: { $0.name == name }) else { return }
        conditions[index] = condition
        for index in parameters.indices {
            parameters[index].parameter = RemoteConfigTemplateService.renamingCondition(name, to: condition.name, in: parameters[index].parameter)
        }
    }
}

// MARK: - Same content

extension RemoteConfigDraft {

    /// Same parameter for the users: a missing data type is a string, a
    /// missing description an empty one.
    static func isSame(_ lhs: RemoteConfigParameterItem, _ rhs: RemoteConfigParameterItem) -> Bool {
        lhs.group == rhs.group
            && normalizedType(lhs.parameter.valueType) == normalizedType(rhs.parameter.valueType)
            && (lhs.parameter.description ?? "") == (rhs.parameter.description ?? "")
            && lhs.parameter.defaultValue == rhs.parameter.defaultValue
            && (lhs.parameter.conditionalValues ?? [:]) == (rhs.parameter.conditionalValues ?? [:])
    }

    /// Same parameter as `published`, apart from its values for conditions that
    /// aren't in the draft: losing those is part of deleting the condition,
    /// not an edit of the parameter.
    private static func isSame(_ item: RemoteConfigParameterItem, asPublished published: RemoteConfigParameterItem, conditions: Set<String>) -> Bool {
        var item = item
        var published = published
        item.parameter = RemoteConfigTemplateService.keepingConditions(conditions, in: item.parameter)
        published.parameter = RemoteConfigTemplateService.keepingConditions(conditions, in: published.parameter)
        return isSame(item, published)
    }

    /// Same condition: an unspecified color is a missing one.
    static func isSame(_ lhs: RemoteConfigCondition, _ rhs: RemoteConfigCondition) -> Bool {
        lhs.name == rhs.name
            && (lhs.expression ?? "") == (rhs.expression ?? "")
            && (lhs.tagColor ?? .unspecified) == (rhs.tagColor ?? .unspecified)
            && (lhs.description ?? "") == (rhs.description ?? "")
    }

    /// A missing or unspecified data type is a string.
    static func normalizedType(_ type: RemoteConfigParameter.ValueType?) -> RemoteConfigParameter.ValueType {
        guard let type, type.rawValue != FirebaseGrowthMapper.unspecifiedValueType else { return .string }
        return type
    }

    static func byName<Item>(_ items: [Item], _ name: (Item) -> String) -> [String: Item] {
        Dictionary(items.map { (name($0), $0) }, uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - Pending changes

/// What a draft changes in the published template.
struct RemoteConfigPendingChanges: Equatable {
    /// Parameters of the draft that are new or different (its "Edited" rows).
    var editedParameters: Set<String> = []
    /// Everything left to publish, deletions included. A renamed parameter or
    /// a moved condition counts once.
    var count = 0

    var isEmpty: Bool { count == 0 }
}

extension RemoteConfigDraft {

    func pendingChanges(since published: RemoteConfigDraft) -> RemoteConfigPendingChanges {
        var changes = RemoteConfigPendingChanges()
        let conditionNames = Set(conditions.map(\.name))

        let before = Self.byName(published.parameters, \.name)
        var removed = Set(before.keys).subtracting(parameters.map(\.name))
        var deletions = removed.count
        for item in parameters {
            if let previous = before[item.name] {
                if !Self.isSame(item, asPublished: previous, conditions: conditionNames) { changes.editedParameters.insert(item.name) }
            } else {
                changes.editedParameters.insert(item.name)
                // A rename: its old name isn't one more change.
                if let publishedName = item.publishedName, removed.remove(publishedName) != nil { deletions -= 1 }
            }
        }

        changes.count = changes.editedParameters.count + deletions + conditionChanges(since: published)
        return changes
    }

    private func conditionChanges(since published: RemoteConfigDraft) -> Int {
        let before = Self.byName(published.conditions, \.name)
        let now = Self.byName(conditions, \.name)
        let removed = before.keys.filter { now[$0] == nil }.count
        let added = now.keys.filter { before[$0] == nil }.count
        let edited = now.values.filter { condition in before[condition.name].map { !Self.isSame(condition, $0) } ?? false }.count

        // The fewest conditions to move to get from one order to the other.
        let positions = Dictionary(published.conditions.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        let order = conditions.compactMap { positions[$0.name] }
        let moved = order.count - LongestIncreasingSubsequence.positions(in: order).count
        return removed + added + edited + moved
    }
}

// MARK: - Rebase

extension RemoteConfigDraft {

    /// The same edits on top of a newer template: what the user changed since
    /// `base` is kept, everything else follows `latest`. So a publish or a
    /// read never drops an edit, and never takes someone else's change for
    /// one of the user's. No parameter keeps a value for a condition deleted
    /// on either side.
    func rebased(from base: RemoteConfigDraft, onto latest: RemoteConfigDraft) -> RemoteConfigDraft {
        RemoteConfigDraft(parameters: rebasedParameters(from: base, onto: latest), conditions: rebasedConditions(from: base, onto: latest))
            .droppingValuesOfMissingConditions()
    }

    private func rebasedParameters(from base: RemoteConfigDraft, onto latest: RemoteConfigDraft) -> [RemoteConfigParameterItem] {
        let mine = Self.byName(parameters, \.name)
        let before = Self.byName(base.parameters, \.name)
        let theirs = Self.byName(latest.parameters, \.name)
        let conditionNames = Set(conditions.map(\.name))
        func isEdited(_ item: RemoteConfigParameterItem) -> Bool {
            before[item.name].map { !Self.isSame(item, asPublished: $0, conditions: conditionNames) } ?? true
        }

        // Skipped: deleted (or renamed) by the user.
        var result = latest.parameters.compactMap { item -> RemoteConfigParameterItem? in
            guard let own = mine[item.name] else { return before[item.name] == nil ? item : nil }
            return isEdited(own) ? own : item
        }
        // Skipped: deleted elsewhere, and the user hadn't touched it.
        result += parameters.filter { theirs[$0.name] == nil && isEdited($0) }

        for index in result.indices where theirs[result[index].name] != nil {
            result[index].publishedName = result[index].name
        }
        return result.sorted { $0.name < $1.name }
    }

    private func rebasedConditions(from base: RemoteConfigDraft, onto latest: RemoteConfigDraft) -> [RemoteConfigCondition] {
        let mine = Self.byName(conditions, \.name)
        let before = Self.byName(base.conditions, \.name)
        let theirs = Self.byName(latest.conditions, \.name)
        func isEdited(_ condition: RemoteConfigCondition) -> Bool {
            before[condition.name].map { !Self.isSame(condition, $0) } ?? true
        }

        let fromLatest = latest.conditions.compactMap { condition -> RemoteConfigCondition? in
            guard let own = mine[condition.name] else { return before[condition.name] == nil ? condition : nil }
            return isEdited(own) ? own : condition
        }
        let fromMine = conditions.compactMap { condition -> RemoteConfigCondition? in
            if isEdited(condition) { return condition }
            return theirs[condition.name]
        }

        // The user's order when they moved conditions, else the latest one.
        let shared = Set(mine.keys).intersection(before.keys).intersection(theirs.keys)
        let isReordered = conditions.map(\.name).filter(shared.contains) != base.conditions.map(\.name).filter(shared.contains)
        return isReordered ? Self.merging(fromLatest, into: fromMine) : Self.merging(fromMine, into: fromLatest)
    }

    /// `conditions` plus the ones only `others` has, each before the condition
    /// that follows it there (last when none does).
    private static func merging(_ others: [RemoteConfigCondition], into conditions: [RemoteConfigCondition]) -> [RemoteConfigCondition] {
        var result = conditions
        var names = Set(conditions.map(\.name))
        for (index, condition) in others.enumerated() where !names.contains(condition.name) {
            let next = others[(index + 1)...].first { names.contains($0.name) }
            let position = next.flatMap { next in result.firstIndex { $0.name == next.name } } ?? result.endIndex
            result.insert(condition, at: position)
            names.insert(condition.name)
        }
        return result
    }
}
