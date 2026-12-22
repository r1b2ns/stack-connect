import APIProviderFirebase
import Foundation

/// A whole template to read: its conditions in order and its parameters by
/// group. Build it off the main actor (it formats every JSON value).
struct RemoteConfigContents: Equatable, Sendable {

    struct Parameter: Identifiable, Equatable, Sendable {
        let name: String
        let content: RemoteConfigParameterChange.Side
        /// Lines of the formatted default value, when it is JSON.
        let jsonLineCount: Int?

        var id: String { name }
    }

    struct Group: Identifiable, Equatable, Sendable {
        /// `nil`: the parameters outside every group.
        let name: String?
        let description: String
        var parameters: [Parameter]

        var id: String { name.map { "group.\($0)" } ?? "none" }
    }

    struct Condition: Equatable, Sendable {
        /// From 1: the first one that matches wins.
        let priority: Int
        let condition: RemoteConfigCondition
    }

    var conditions: [Condition]
    /// By name; the parameters without a group last.
    var groups: [Group]

    init(template: RemoteConfigTemplate) {
        conditions = (template.conditions ?? []).enumerated().map { Condition(priority: $0.offset + 1, condition: $0.element) }
        let entries = Dictionary(grouping: RemoteConfigTemplateService.entries(of: template)) { $0.group }
        func parameters(of group: String?) -> [Parameter] {
            (entries[group] ?? []).map { entry in
                let side = RemoteConfigParameterChange.Side(parameter: entry.parameter, group: entry.group)
                var lineCount: Int?
                if side.type == .json, case .text(let value) = RemoteConfigValueContent(entry.parameter.defaultValue) {
                    lineCount = CodeLineDiff.lines(of: JSONTextFormatter.canonical(value) ?? value).count
                }
                return Parameter(name: entry.name, content: side, jsonLineCount: lineCount)
            }
        }
        groups = (template.parameterGroups ?? [:]).sorted { $0.key < $1.key }.map {
            Group(name: $0.key, description: $0.value.description ?? "", parameters: parameters(of: $0.key))
        }
        let ungrouped = parameters(of: nil)
        if !ungrouped.isEmpty { groups.append(Group(name: nil, description: "", parameters: ungrouped)) }
    }

    var isEmpty: Bool { conditions.isEmpty && groups.isEmpty }

    var parameterCount: Int { groups.reduce(0) { $0 + $1.parameters.count } }

    /// What names `query`: parameters, conditions, or a whole group.
    func filtered(query: String) -> RemoteConfigContents {
        guard StackSearch.isActive(query) else { return self }
        var result = self
        result.conditions = conditions.filter { StackSearch.matches(query, in: [$0.condition.name]) }
        result.groups = groups.compactMap { group in
            if StackSearch.matches(query, in: [group.name]) { return group }
            var group = group
            group.parameters = StackSearch.filter(group.parameters, query: query) { [$0.name] }
            return group.parameters.isEmpty ? nil : group
        }
        return result
    }
}
