import Foundation

enum RemoteConfigChangeFilter: String, CaseIterable, Hashable, Sendable {
    case all
    case added
    case changed
    case removed

    /// A move, a reorder and a rename are changes too.
    fileprivate func includes(_ kind: RemoteConfigChangeKind) -> Bool {
        switch (self, kind) {
        case (.all, _), (.added, .added), (.removed, .removed), (.changed, .changed), (.changed, .moved), (.changed, .renamed): return true
        case (.added, _), (.changed, _), (.removed, _): return false
        }
    }
}

extension RemoteConfigDiff {

    /// Parameters, conditions and groups with a change.
    var changeCount: Int { parameters.count + changedConditionCount + groups.count }

    /// The changes of `filter` naming `query` (a parameter, a condition or a
    /// group).
    func filtered(_ filter: RemoteConfigChangeFilter, query: String = "") -> RemoteConfigDiff {
        var result = self
        result.parameters = parameters.filter { change in
            filter.includes(change.kind) && StackSearch.matches(query, in: [change.name] + change.conditionNames)
        }
        result.conditions = conditions.filter { filter.includes($0.kind) && StackSearch.matches(query, in: [$0.name, $0.old?.name]) }
        result.conditionOrder = conditionOrder.flatMap { order in
            filter.includes(.moved) && StackSearch.matches(query, in: order.moved.map(\.name)) ? order : nil
        }
        result.groups = groups.filter { filter.includes($0.kind) && StackSearch.matches(query, in: [$0.name]) }
        return result
    }

    /// Too many changes to take in at a glance.
    var isSearchable: Bool { changeCount > 5 }

    /// The filters worth offering: only the kinds there are, and none for a
    /// list that fits on a screen.
    var filters: [RemoteConfigChangeFilter] {
        guard isSearchable else { return [] }
        let kinds = RemoteConfigChangeFilter.allCases.filter { $0 != .all && !filtered($0).isEmpty }
        return kinds.count > 1 ? [.all] + kinds : []
    }
}

private extension RemoteConfigParameterChange {
    /// The conditions with a value of their own, on either side.
    var conditionNames: [String] {
        [old, new].compactMap { $0?.parameter.conditionalValues?.keys }.flatMap { $0 }
    }
}
