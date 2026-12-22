import APIProviderFirebase
import SwiftUI

/// What a change card needs to know about the screen around it.
struct RemoteConfigChangeContext {
    /// "#46 → #47".
    let versions: String
    let screen: AnalyticsScreen
    let openValue: (RemoteConfigValueRoute) -> Void
}

/// One value inside a card (the default one, or a condition's): a caption,
/// the value before and after, and the way to see it whole when it is long.
struct RemoteConfigValueSection: View {

    let parameter: String
    let condition: String?
    let isJSON: Bool
    let change: RemoteConfigValueChange
    let context: RemoteConfigChangeContext

    private var field: String { RemoteConfigChangeCopy.value(for: condition) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            buildCaption()
            switch change.text {
            case .lines(let diff, _):
                StackDiffPreview(diff)
                buildLink(RemoteConfigChangeCopy.viewFullDiff)
            case .formattingOnly:
                buildNote(RemoteConfigChangeCopy.formattingNote)
                buildLink(RemoteConfigChangeCopy.viewOriginals)
            case .tooLarge:
                buildNote(RemoteConfigChangeCopy.tooLongNote)
                buildLink(RemoteConfigChangeCopy.viewOriginals)
            case .short, nil:
                buildValues()
            }
        }
    }

    private func buildCaption() -> some View {
        HStack(spacing: 6) {
            Text(RemoteConfigHistoryCopy.joined([field, isJSON ? "JSON" : nil, presence]))
                .font(.caption)
                .foregroundStyle(.secondary)
            if case .lines(let diff, _) = change.text {
                StackLineCounts(additions: diff.additions, deletions: diff.deletions)
            } else if case .formattingOnly = change.text {
                StackChangeBadge(kind: .formattingOnly)
            }
        }
    }

    /// "Added" / "Removed" for a conditional value on one side only.
    private var presence: String? {
        switch (change.old, change.new) {
        case (.none, .none): return nil
        case (.none, _): return StackChangeBadge.Kind.added.title
        case (_, .none): return StackChangeBadge.Kind.removed.title
        default: return nil
        }
    }

    // MARK: - Short values

    @ViewBuilder
    private func buildValues() -> some View {
        let old = RemoteConfigChangeCopy.text(change.old), new = RemoteConfigChangeCopy.text(change.new)
        switch (change.old, change.new) {
        case (.none, _):
            StackValueChange(rows: [buildRow(RemoteConfigChangeCopy.now, change.new, .after)],
                             accessibilityLabel: RemoteConfigChangeCopy.accessibility(name: parameter, field: field, label: RemoteConfigChangeCopy.now, value: new))
        case (_, .none):
            StackValueChange(rows: [buildRow(RemoteConfigChangeCopy.was, change.old, .before)],
                             accessibilityLabel: RemoteConfigChangeCopy.accessibility(name: parameter, field: field, label: RemoteConfigChangeCopy.was, value: old))
        default:
            StackValueChange(rows: [buildRow(RemoteConfigChangeCopy.before, change.old, .before), buildRow(RemoteConfigChangeCopy.after, change.new, .after)],
                             accessibilityLabel: RemoteConfigChangeCopy.accessibility(name: parameter, field: field, from: old, to: new))
        }
        if let long = longText {
            buildLink(RemoteConfigChangeCopy.viewFullValue, content: .single(long))
        }
    }

    private func buildRow(_ label: String, _ content: RemoteConfigValueContent, _ side: StackValueChange.Side) -> StackValueChange.Row {
        .init(label: label, value: String(RemoteConfigChangeCopy.text(content).prefix(1_000)), side: side, isCode: RemoteConfigChangeCopy.isCode(content))
    }

    /// The only side with a text, when it doesn't fit.
    private var longText: String? {
        for content in [change.new, change.old] {
            if case .text(let text) = content, !RemoteConfigTextChange.isShort(text) { return text }
        }
        return nil
    }

    // MARK: - Long values

    private func buildNote(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func buildLink(_ title: String, content: RemoteConfigValueRoute.Content? = nil) -> some View {
        if let content = content ?? changeContent {
            StackTrackedButton(.openValue, on: context.screen) {
                context.openValue(RemoteConfigValueRoute(parameter: parameter, title: field, versions: context.versions, isJSON: isJSON, content: content))
            } label: {
                Text(title)
                    .font(.subheadline)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityHint(parameter)
            .accessibilityIdentifier("remoteConfigHistory.openValue.\(parameter)")
        }
    }

    private var changeContent: RemoteConfigValueRoute.Content? {
        guard case .text(let old) = change.old, case .text(let new) = change.new, let text = change.text else { return nil }
        return .change(from: old, to: new, text)
    }
}

/// A text or a name that changed: a caption and both sides.
struct RemoteConfigTextFieldChange: View {
    let name: String
    let field: String
    let old: String
    let new: String
    var isCode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(field)
                .font(.caption)
                .foregroundStyle(.secondary)
            StackValueChange(
                rows: [.init(label: RemoteConfigChangeCopy.before, value: old, side: .before, isCode: isCode),
                       .init(label: RemoteConfigChangeCopy.after, value: new, side: .after, isCode: isCode)],
                accessibilityLabel: RemoteConfigChangeCopy.accessibility(name: name, field: field, from: old, to: new)
            )
        }
    }
}

/// Everything a parameter holds: type, group and description, the default
/// value and each condition's. For an added or removed parameter
/// (`.after` / `.before`) and for the read-only contents (`.neutral`).
struct RemoteConfigParameterContent: View {

    let name: String
    let content: RemoteConfigParameterChange.Side
    let side: StackValueChange.Side
    let context: RemoteConfigChangeContext

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(RemoteConfigHistoryCopy.joined([RemoteConfigChangeCopy.type(content.type), content.group ?? RemoteConfigChangeCopy.noGroup]))
                .font(.caption)
                .foregroundStyle(.secondary)
            if !content.description.isEmpty {
                Text(verbatim: content.description)
                    .font(.subheadline)
            }
            buildValue(content.parameter.defaultValue, condition: nil,
                       label: side == .before ? RemoteConfigChangeCopy.defaultWas : RemoteConfigChangeCopy.defaultShort)
            ForEach((content.parameter.conditionalValues ?? [:]).sorted { $0.key < $1.key }, id: \.key) { condition, value in
                Text(RemoteConfigChangeCopy.value(for: condition))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                buildValue(value, condition: condition, label: side == .before ? RemoteConfigChangeCopy.was : RemoteConfigChangeCopy.value)
            }
        }
    }

    @ViewBuilder
    private func buildValue(_ value: RemoteConfigParameterValue?, condition: String?, label: String) -> some View {
        let content = RemoteConfigValueContent(value)
        let text = RemoteConfigChangeCopy.text(content)
        let field = RemoteConfigChangeCopy.value(for: condition)
        StackValueChange(
            rows: [.init(label: label, value: String(text.prefix(1_000)), side: side, isCode: RemoteConfigChangeCopy.isCode(content))],
            accessibilityLabel: RemoteConfigChangeCopy.accessibility(name: name, field: field, label: label, value: text)
        )
        if case .text(let long) = content, !RemoteConfigTextChange.isShort(long) {
            StackTrackedButton(.openValue, on: context.screen) {
                context.openValue(RemoteConfigValueRoute(parameter: name, title: field, versions: context.versions,
                                                         isJSON: self.content.type == .json, content: .single(long)))
            } label: {
                Text(RemoteConfigChangeCopy.viewFullValue)
                    .font(.subheadline)
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
        }
    }
}
