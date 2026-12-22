import APIProviderFirebase
import SwiftUI

/// What changed, as `List` sections: conditions, parameters, then groups,
/// each change a card with its badge.
struct RemoteConfigChangeSections: View {

    let diff: RemoteConfigDiff
    let context: RemoteConfigChangeContext

    var body: some View {
        Group {
            buildSections(title: String(localized: "Conditions"), isEmpty: diff.conditions.isEmpty && diff.conditionOrder == nil) { header in
                if let order = diff.conditionOrder {
                    Section { RemoteConfigConditionOrderCard(order: order) } header: { header }
                }
                ForEach(Array(diff.conditions.enumerated()), id: \.element.id) { index, change in
                    Section { RemoteConfigConditionChangeCard(change: change) } header: {
                        if index == 0, diff.conditionOrder == nil { header }
                    }
                }
            }
            buildSections(title: String(localized: "Parameters"), isEmpty: diff.parameters.isEmpty) { header in
                ForEach(Array(diff.parameters.enumerated()), id: \.element.id) { index, change in
                    Section { RemoteConfigParameterChangeCard(change: change, context: context) } header: {
                        if index == 0 { header }
                    }
                }
            }
            buildSections(title: RemoteConfigChangeCopy.groups, isEmpty: diff.groups.isEmpty) { header in
                ForEach(Array(diff.groups.enumerated()), id: \.element.id) { index, change in
                    Section { RemoteConfigGroupChangeCard(change: change) } header: {
                        if index == 0 { header }
                    }
                }
            }
        }
        .listSectionSpacing(10)
    }

    @ViewBuilder
    private func buildSections(title: String, isEmpty: Bool, @ViewBuilder content: (Text) -> some View) -> some View {
        if !isEmpty { content(Text(title)) }
    }
}

// MARK: - Card

/// `{name} [badge]` and the content under it.
struct RemoteConfigChangeCard<Content: View>: View {
    let name: String
    let badge: StackChangeBadge.Kind?
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    buildName().lineLimit(1)
                    Spacer(minLength: 8)
                    buildBadge()
                }
                VStack(alignment: .leading, spacing: 4) {
                    buildName()
                    buildBadge()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildName() -> some View {
        Text(verbatim: name)
            .font(.system(.subheadline, design: .monospaced, weight: .bold))
    }

    @ViewBuilder
    private func buildBadge() -> some View {
        if let badge { StackChangeBadge(kind: badge) }
    }
}

extension RemoteConfigChangeKind {
    var badge: StackChangeBadge.Kind {
        switch self {
        case .added: return .added
        case .removed: return .removed
        case .changed: return .changed
        case .moved: return .moved
        case .renamed: return .renamed
        }
    }
}

// MARK: - Parameter

struct RemoteConfigParameterChangeCard: View {

    let change: RemoteConfigParameterChange
    let context: RemoteConfigChangeContext

    var body: some View {
        RemoteConfigChangeCard(name: change.name, badge: change.kind.badge) {
            if let content = change.kind == .added ? change.new : change.kind == .removed ? change.old : nil {
                RemoteConfigParameterContent(name: change.name, content: content, side: change.kind == .added ? .after : .before, context: context)
            } else {
                ForEach(Array(change.fields.enumerated()), id: \.offset) { _, field in
                    buildField(field)
                }
            }
        }
    }

    @ViewBuilder
    private func buildField(_ field: RemoteConfigParameterChange.Field) -> some View {
        switch field {
        case .value(let value):
            RemoteConfigValueSection(parameter: change.name, condition: value.condition,
                                     isJSON: change.new?.type == .json, change: value, context: context)
        case .description(let old, let new):
            RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.description, old: Self.text(old), new: Self.text(new))
        case .type(let old, let new):
            RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.dataType,
                                        old: RemoteConfigChangeCopy.type(old), new: RemoteConfigChangeCopy.type(new))
        case .group(let old, let new):
            RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.group,
                                        old: old ?? RemoteConfigChangeCopy.noGroup, new: new ?? RemoteConfigChangeCopy.noGroup)
        }
    }

    fileprivate static func text(_ description: String) -> String {
        description.isEmpty ? RemoteConfigChangeCopy.noDescription : description
    }
}

// MARK: - Conditions

struct RemoteConfigConditionChangeCard: View {

    let change: RemoteConfigConditionChange

    var body: some View {
        RemoteConfigChangeCard(name: change.name, badge: change.kind.badge) {
            if let condition = change.kind == .added ? change.new : change.kind == .removed ? change.old : nil {
                let expression = condition.expression ?? ""
                StackValueChange(
                    rows: [.init(label: RemoteConfigChangeCopy.expression, value: expression, side: change.kind == .added ? .after : .before)],
                    accessibilityLabel: "\(change.name), \(RemoteConfigChangeCopy.expression): \(expression)"
                )
                if let description = condition.description, !description.isEmpty {
                    Text(verbatim: description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(Array(change.fields.enumerated()), id: \.offset) { _, field in
                    buildField(field)
                }
            }
        }
    }

    @ViewBuilder
    private func buildField(_ field: RemoteConfigConditionChange.Field) -> some View {
        switch field {
        case .name(let old, let new):
            RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.name, old: old, new: new)
        case .expression(let old, let new):
            RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.expression, old: old, new: new, isCode: true)
        case .color(let old, let new):
            RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.colorField,
                                        old: RemoteConfigChangeCopy.color(old), new: RemoteConfigChangeCopy.color(new))
        case .description(let old, let new):
            RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.description,
                                        old: RemoteConfigParameterChangeCard.text(old), new: RemoteConfigParameterChangeCard.text(new))
        }
    }
}

/// The order before and after, side by side, with the moved ones in bold; a
/// long list only shows the ones that moved.
struct RemoteConfigConditionOrderCard: View {

    static let maxListed = 12

    let order: RemoteConfigConditionOrderChange
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        RemoteConfigChangeCard(name: RemoteConfigChangeCopy.orderTitle, badge: .reordered) {
            if max(order.before.count, order.after.count) <= Self.maxListed, !dynamicTypeSize.isAccessibilitySize {
                HStack(alignment: .top, spacing: 12) {
                    buildList(RemoteConfigChangeCopy.before, order.before)
                    buildList(RemoteConfigChangeCopy.after, order.after)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(order.moved.map(Self.sentence).joined(separator: ". "))
            } else {
                ForEach(order.moved) { moved in
                    Text(verbatim: Self.sentence(moved))
                        .font(.subheadline)
                }
            }
            Text(RemoteConfigHistoryCopy.sentences([RemoteConfigChangeCopy.orderNote,
                                                    order.affectedParameters.isEmpty ? nil : RemoteConfigChangeCopy.orderAffects(order.affectedParameters)]))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private static func sentence(_ moved: RemoteConfigConditionOrderChange.Moved) -> String {
        "\(moved.name): \(RemoteConfigChangeCopy.priority(from: moved.from, to: moved.to))"
    }

    private func buildList(_ title: String, _ names: [String]) -> some View {
        let moved = Set(order.moved.map(\.name))
        return VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                Text(verbatim: "\(index + 1) \(name)")
                    .font(.subheadline.weight(moved.contains(name) ? .bold : .regular))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Group

struct RemoteConfigGroupChangeCard: View {

    let change: RemoteConfigGroupChange

    var body: some View {
        RemoteConfigChangeCard(name: change.name, badge: change.kind.badge) {
            if change.kind == .changed {
                RemoteConfigTextFieldChange(name: change.name, field: RemoteConfigChangeCopy.description,
                                            old: RemoteConfigParameterChangeCard.text(change.oldDescription),
                                            new: RemoteConfigParameterChangeCard.text(change.newDescription))
            } else {
                let description = change.kind == .added ? change.newDescription : change.oldDescription
                if !description.isEmpty {
                    Text(verbatim: description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
