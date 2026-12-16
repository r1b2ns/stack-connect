import SwiftUI

/// The version chips of a tag name ("Patch v2.6.1", "Minor v2.7.0", "Major
/// v3.0.0"), wrapping, the one matching the name highlighted. Shared by New
/// Tag and the New Release wizard.
struct CodeVersionChips: View {

    let form: CodeTagNameForm
    let screen: AnalyticsScreen
    let onPick: (CodeVersionSuggestion) -> Void
    @Environment(\.analytics) private var analytics

    var body: some View {
        StackFlowLayout(spacing: 8, lineSpacing: 8) {
            ForEach(form.suggestions) { suggestion in
                StackSelectableChip(title: CodeReleaseCreationCopy.suggestion(suggestion), isSelected: form.isSelected(suggestion),
                                    showsCheckmark: false, identifier: "codeTagName.bump.\(suggestion.bump.rawValue)") {
                    analytics.track(.buttonTap(.tagVersionSuggestion, on: screen,
                                               parameters: [AnalyticsParameterKey.kind: .string(suggestion.bump.rawValue)]))
                    onPick(suggestion)
                }
            }
        }
    }
}

/// The tag name field: monospaced, no autocorrection or capitalization.
struct CodeTagNameField: View {

    let name: String
    var placeholder = "v1.0.0"
    let onChange: (String) -> Void

    var body: some View {
        TextField(placeholder, text: Binding(get: { name }, set: { onChange($0) }))
            .font(.body.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityLabel(CodeReleaseCreationCopy.nameAccessibility)
            .accessibilityIdentifier("codeTagName.field")
    }
}

/// The tag name's problem in red, when there is one.
struct CodeTagNameIssueText: View {

    let form: CodeTagNameForm

    var body: some View {
        if let issue = form.issue {
            Text(CodeReleaseCreationCopy.nameIssue(issue, name: form.name))
                .foregroundStyle(.red)
                .accessibilityIdentifier("codeTagName.issue")
        }
    }
}

/// A rule refused the tag (ruleset, protected tag, Create tag permission):
/// its title and why, on an orange wash, as a Form section.
struct CodeTagBlockedSection: View {

    let host: CodeHostKind

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(CodeReleaseCreationCopy.blockedTitle(host))
                    .font(.headline)
                Text(CodeReleaseCreationCopy.blockedMessage(host))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 4)
            .listRowBackground(Color.orange.opacity(0.14))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("codeTag.blocked")
        }
    }
}
