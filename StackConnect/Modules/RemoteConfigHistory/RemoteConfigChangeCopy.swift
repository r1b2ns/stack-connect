import APIProviderFirebase
import Foundation

/// The texts of what changed between two versions, and of a template's
/// content.
enum RemoteConfigChangeCopy {

    // MARK: - Counts

    /// "6 parameters · 1 condition · 1 group": only what there is.
    static func summary(_ diff: RemoteConfigDiff) -> String {
        func part(_ count: Int, _ text: (Int) -> String) -> String? { count > 0 ? text(count) : nil }
        return RemoteConfigHistoryCopy.joined([
            part(diff.parameters.count, parameterCount), part(diff.changedConditionCount, conditionCount), part(diff.groups.count, groupCount)
        ])
    }

    static func parameterCount(_ count: Int) -> String {
        String(localized: "remoteConfig.count.parameters", defaultValue: "\(count) parameters",
               comment: "Remote Config version history: how many parameters changed.")
    }

    static func conditionCount(_ count: Int) -> String {
        String(localized: "\(count) conditions")
    }

    static func groupCount(_ count: Int) -> String {
        String(localized: "remoteConfig.count.groups", defaultValue: "\(count) groups",
               comment: "Remote Config version history: how many parameter groups changed.")
    }

    static func filter(_ filter: RemoteConfigChangeFilter, count: Int) -> String {
        let title: String
        switch filter {
        case .all: title = String(localized: "All")
        case .added: title = StackChangeBadge.Kind.added.title
        case .changed: title = StackChangeBadge.Kind.changed.title
        case .removed: title = StackChangeBadge.Kind.removed.title
        }
        return "\(title) \(count.formatted(.number.locale(.app)))"
    }

    // MARK: - Values

    static func text(_ content: RemoteConfigValueContent) -> String {
        switch content {
        case .none:
            return String(localized: "remoteConfig.value.none", defaultValue: "No value",
                          comment: "Remote Config: the parameter has no value at all (not even an empty one).")
        case .text(let text):
            return text.isEmpty ? emptyValue : text
        case .inAppDefault:
            return String(localized: "(in-app default)")
        case .managed(let managed):
            return text(managed)
        }
    }

    private static var emptyValue: String {
        String(localized: "remoteConfig.value.empty", defaultValue: "(empty)", comment: "Remote Config: the value is an empty text.")
    }

    /// Shown as code only when it is the value itself.
    static func isCode(_ content: RemoteConfigValueContent) -> Bool {
        if case .text(let text) = content { return !text.isEmpty }
        return false
    }

    /// "Rollout · 10% · true · rollout_1": whatever can change is in it.
    private static func text(_ managed: FlagManagedValue) -> String {
        func percent(_ value: Double?) -> String? {
            value.map { ($0 / 100).formatted(.percent.precision(.fractionLength(0...6)).locale(.app)) }
        }
        switch managed {
        case .rollout(let id, let value, let share):
            return RemoteConfigHistoryCopy.joined([managed.title, percent(share), value, id])
        case .personalization(let id):
            return RemoteConfigHistoryCopy.joined([managed.title, id])
        case .experiment(let id, let variants, let share):
            let variantTexts = (variants ?? []).map { variant in
                "\(variant.id ?? "–"): \(variant.noChange == true ? noChange : variant.value ?? "–")"
            }
            return RemoteConfigHistoryCopy.joined([managed.title, percent(share)] + variantTexts + [id])
        }
    }

    private static var noChange: String {
        String(localized: "remoteConfig.value.noChange", defaultValue: "no change",
               comment: "Remote Config: this variant of an A/B test keeps the value users already have. After the variant's name and a colon.")
    }

    static func type(_ type: RemoteConfigParameter.ValueType) -> String {
        switch type {
        case .string:
            return String(localized: "remoteConfig.type.string", defaultValue: "Text", comment: "Remote Config: data type of a parameter (STRING).")
        case .number:
            return String(localized: "remoteConfig.type.number", defaultValue: "Number", comment: "Remote Config: data type of a parameter (NUMBER).")
        case .boolean:
            return String(localized: "remoteConfig.type.boolean", defaultValue: "Boolean", comment: "Remote Config: data type of a parameter (BOOLEAN).")
        case .json, .unknown:
            return type.displayName
        }
    }

    static var noGroup: String {
        String(localized: "remoteConfig.noGroup", defaultValue: "No group", comment: "Remote Config: the parameter is outside every group.")
    }

    static func color(_ color: RemoteConfigCondition.TagColor) -> String { color.displayName }

    // MARK: - In one line

    /// "Default: 5 → 8", "No group → Tracking", "Default was: Winter sale".
    static func line(_ change: RemoteConfigParameterChange) -> String {
        switch change.kind {
        case .added: return "\(defaultShort): \(singleLine(RemoteConfigValueContent(change.new?.parameter.defaultValue)))"
        case .removed: return "\(defaultWas): \(singleLine(RemoteConfigValueContent(change.old?.parameter.defaultValue)))"
        case .changed, .moved, .renamed: return RemoteConfigHistoryCopy.joined(change.fields.map(line))
        }
    }

    private static func line(_ field: RemoteConfigParameterChange.Field) -> String {
        switch field {
        case .value(let value): return "\(value.condition ?? defaultShort): \(line(value))"
        case .type(let old, let new): return "\(type(old)) → \(type(new))"
        case .description: return description
        case .group(let old, let new): return "\(old ?? noGroup) → \(new ?? noGroup)"
        }
    }

    private static func line(_ value: RemoteConfigValueChange) -> String {
        switch value.text {
        case .lines(let diff, let isJSON):
            return RemoteConfigHistoryCopy.joined([isJSON ? "JSON" : nil, "+\(diff.additions) \u{2212}\(diff.deletions)"])
        case .formattingOnly:
            return StackChangeBadge.Kind.formattingOnly.title
        case .tooLarge, .short, nil:
            return "\(singleLine(value.old, limit: 40)) → \(singleLine(value.new, limit: 40))"
        }
    }

    static func line(_ change: RemoteConfigConditionChange) -> String {
        guard change.kind != .added, change.kind != .removed else { return (change.new ?? change.old)?.expression ?? "" }
        return RemoteConfigHistoryCopy.joined(change.fields.map { field in
            switch field {
            case .name(let old, let new): return "\(old) → \(new)"
            case .expression: return expression
            case .color(let old, let new): return "\(color(old)) → \(color(new))"
            case .description: return description
            }
        })
    }

    static func line(_ change: RemoteConfigGroupChange) -> String {
        change.kind == .changed ? description : (change.kind == .added ? change.newDescription : change.oldDescription)
    }

    // MARK: - Fields

    static var defaultValue: String { String(localized: "Default Value") }

    static func value(for condition: String?) -> String {
        guard let condition else { return defaultValue }
        return String(localized: "remoteConfig.field.valueFor", defaultValue: "Value for \(condition)",
                      comment: "Remote Config: the value of a parameter for the users of a condition. Argument: the condition's name.")
    }

    static var defaultShort: String {
        String(localized: "remoteConfig.field.default", defaultValue: "Default",
               comment: "Remote Config: short label before a parameter's default value.")
    }

    static var defaultWas: String {
        String(localized: "remoteConfig.field.defaultWas", defaultValue: "Default was",
               comment: "Remote Config: short label before the default value of a parameter that was removed.")
    }

    static var before: String {
        String(localized: "remoteConfig.field.before", defaultValue: "Before", comment: "Remote Config version history: label of the old value.")
    }

    static var after: String {
        String(localized: "remoteConfig.field.after", defaultValue: "After", comment: "Remote Config version history: label of the new value.")
    }

    static var now: String {
        String(localized: "remoteConfig.field.now", defaultValue: "Now", comment: "Remote Config version history: label of a value that didn't exist before.")
    }

    static var was: String {
        String(localized: "remoteConfig.field.was", defaultValue: "Was", comment: "Remote Config version history: label of a value that no longer exists.")
    }

    static var value: String {
        String(localized: "remoteConfig.field.value", defaultValue: "Value", comment: "Remote Config: label of a parameter's value for a condition.")
    }

    static var description: String { String(localized: "Description") }
    static var dataType: String { String(localized: "Data Type") }
    static var expression: String { String(localized: "Expression") }
    static var colorField: String { String(localized: "Color") }
    static var name: String { String(localized: "Name") }

    static var group: String {
        String(localized: "remoteConfig.field.group", defaultValue: "Group", comment: "Remote Config: the parameter group a parameter is in.")
    }

    static var groups: String {
        String(localized: "remoteConfig.groups", defaultValue: "Groups", comment: "Remote Config version history: section of the parameter groups that changed.")
    }

    static var noDescription: String {
        String(localized: "remoteConfig.value.noDescription", defaultValue: "No description",
               comment: "Remote Config version history: there was, or is, no description.")
    }

    // MARK: - VoiceOver

    /// "welcome_message, Default Value, from A to B".
    static func accessibility(name: String, field: String, from old: String, to new: String) -> String {
        String(localized: "remoteConfig.accessibility.change", defaultValue: "\(name), \(field), from \(old) to \(new)",
               comment: "Remote Config version history, VoiceOver: a change as a sentence. Arguments: the parameter or condition, what changed, the old value, the new value.")
    }

    static func accessibility(name: String, field: String, label: String, value: String) -> String {
        "\(name), \(field), \(label): \(value)"
    }

    // MARK: - Condition order

    static var orderTitle: String {
        String(localized: "remoteConfig.order.title", defaultValue: "Condition Order",
               comment: "Remote Config version history: title of the card when conditions were reordered.")
    }

    static var orderNote: String {
        String(localized: "remoteConfig.order.note",
               defaultValue: "The first true condition wins. This may change which value wins for someone who matches more than one.",
               comment: "Remote Config version history: what reordering conditions does.")
    }

    static func orderAffects(_ names: [String]) -> String {
        let list = names.prefix(5).formatted(.list(type: .and).locale(.app)) + (names.count > 5 ? "…" : "")
        return String(localized: "remoteConfig.order.affects", defaultValue: "It can affect \(list).",
                      comment: "Remote Config version history: parameters a condition reorder can affect. Argument: a list of parameter names.")
    }

    static func priority(from old: Int, to new: Int) -> String {
        String(localized: "remoteConfig.order.priority", defaultValue: "Priority \(old) → \(new)",
               comment: "Remote Config version history: a condition's position before and after a reorder (1 is evaluated first).")
    }

    // MARK: - Long values

    static var viewFullDiff: String {
        String(localized: "remoteConfig.value.viewFullDiff", defaultValue: "View Full Diff",
               comment: "Remote Config version history: opens the line by line difference of a long value.")
    }

    static var viewFullValue: String {
        String(localized: "remoteConfig.value.viewFull", defaultValue: "View Full Value",
               comment: "Remote Config version history: opens a value too long to show in place.")
    }

    static var viewOriginals: String {
        String(localized: "remoteConfig.value.viewOriginals", defaultValue: "View Original Texts",
               comment: "Remote Config version history: opens the old and the new text as they were written.")
    }

    static var formattingNote: String {
        String(localized: "remoteConfig.value.formattingNote",
               defaultValue: "The content is the same. Only spaces, line breaks or the order of keys changed.",
               comment: "Remote Config version history: a value whose formatting alone changed.")
    }

    static var tooLongNote: String {
        String(localized: "remoteConfig.value.tooLong", defaultValue: "Too long to compare line by line.",
               comment: "Remote Config version history: a very long value; both texts can be opened whole.")
    }

    static var sortedKeysNote: String {
        String(localized: "remoteConfig.value.sortedKeys",
               defaultValue: "Keys are in alphabetical order, to compare only the content. Lists keep their order.",
               comment: "Remote Config version history: under the line by line difference of two JSON values.")
    }

    static var copyNewValue: String {
        String(localized: "remoteConfig.value.copyNew", defaultValue: "Copy New Value",
               comment: "Remote Config version history: copies the value after the change.")
    }

    static var copyValue: String {
        String(localized: "remoteConfig.value.copy", defaultValue: "Copy Value", comment: "Remote Config: copies the value shown.")
    }

    static var templateJSON: String {
        String(localized: "remoteConfig.value.template", defaultValue: "Template JSON",
               comment: "Remote Config version history: title of the difference between the original JSON of two versions.")
    }

    static func lineCount(_ count: Int) -> String {
        String(localized: "remoteConfig.value.lines", defaultValue: "\(count) lines", comment: "Remote Config: how many lines a formatted JSON value has. After “JSON ·”.")
    }

    // MARK: - Contents

    /// "8 · Premium: 50", "JSON · 12 lines", "Find your next trail · 3 conditions".
    static func summary(_ parameter: RemoteConfigContents.Parameter) -> String {
        let value = parameter.jsonLineCount.map { RemoteConfigHistoryCopy.joined(["JSON", lineCount($0)]) }
            ?? singleLine(RemoteConfigValueContent(parameter.content.parameter.defaultValue))
        let conditional = (parameter.content.parameter.conditionalValues ?? [:]).sorted { $0.key < $1.key }
        guard !conditional.isEmpty else { return value }
        guard conditional.count <= 2, parameter.jsonLineCount == nil else {
            return RemoteConfigHistoryCopy.joined([value, conditionCount(conditional.count)])
        }
        return RemoteConfigHistoryCopy.joined([value] + conditional.map { "\($0.key): \(singleLine(RemoteConfigValueContent($0.value)))" })
    }

    private static func singleLine(_ content: RemoteConfigValueContent, limit: Int = 120) -> String {
        let text = text(content)
        return String(text.prefix(limit)).replacingOccurrences(of: "\n", with: " ") + (text.count > limit ? "…" : "")
    }
}
