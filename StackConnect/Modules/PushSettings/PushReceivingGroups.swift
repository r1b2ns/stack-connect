import Foundation

/// An item of a Settings › Push list screen (an app or a repository) that is
/// receiving alerts, shown in the "Receiving alerts" group with the account
/// it belongs to.
struct PushReceivingItem<Section: Identifiable & Equatable, Row: Identifiable & Equatable>: Identifiable, Equatable
where Section.ID == String, Row.ID == String {
    /// The item's account section, without its rows: its account (the
    /// caption), eligibility and the id every action needs.
    let section: Section
    let row: Row

    /// Unique across accounts (the same repository can be in two).
    var id: String { "\(section.id)/\(row.id)" }
}

/// The list of a Settings › Push screen (App Store Connect, GitHub, GitLab,
/// Azure DevOps): every item receiving alerts first, in one group, then the
/// others grouped by account as before.
struct PushReceivingGroups<Section: Identifiable & Equatable, Row: Identifiable & Equatable>: Equatable
where Section.ID == String, Row.ID == String {
    /// The items receiving alerts, in the accounts' order, each account's in
    /// its own order. Empty: the "Receiving alerts" group hides.
    var receiving: [PushReceivingItem<Section, Row>] = []
    /// The accounts with the items not receiving alerts. An account whose
    /// items all receive alerts hides; one without any item stays (its
    /// "no items yet" notice or error).
    var others: [Section] = []

    var showsReceiving: Bool { !receiving.isEmpty }

    /// Splits `sections` (already filtered by the search, if any) into the
    /// two groups. Pure: the order of the sections and of their rows is kept
    /// in both groups.
    static func split(_ sections: [Section], rows: WritableKeyPath<Section, [Row]>,
                      isReceiving: (Row) -> Bool) -> PushReceivingGroups {
        var groups = PushReceivingGroups()
        for section in sections {
            let all = section[keyPath: rows]
            var bare = section
            bare[keyPath: rows] = []
            groups.receiving += all.filter(isReceiving).map { PushReceivingItem(section: bare, row: $0) }
            let remaining = all.filter { !isReceiving($0) }
            guard all.isEmpty || !remaining.isEmpty else { continue }
            var other = section
            other[keyPath: rows] = remaining
            groups.others.append(other)
        }
        return groups
    }
}
