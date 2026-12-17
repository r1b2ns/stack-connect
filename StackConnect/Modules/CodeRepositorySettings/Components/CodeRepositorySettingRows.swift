import SwiftUI

/// A Repository Settings toggle in the row's mode: a toggle that saves as it
/// changes (`.edit`), the same toggle disabled (`.locked`), or "On" / "Off"
/// as text with a lock (`.text`, no admin role).
struct CodeRepositorySettingToggleRow: View {

    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    let isOn: Bool
    let mode: CodeRepositorySettingRowMode
    var state: StackSaveState = .idle
    let identifier: String
    let onChange: (Bool) -> Void

    var body: some View {
        switch mode {
        case .text:
            StackListRow(icon: icon, iconColor: iconColor, title: title, subtitle: subtitle,
                         value: isOn ? CodeRepositorySettingsCopy.on : CodeRepositorySettingsCopy.off, accessory: .locked,
                         valueLayout: .adaptive)
                .disabled(true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(identifier)
        case .edit, .locked:
            StackAutosaveToggleRow(icon: icon, iconColor: iconColor, title: title, subtitle: subtitle, isOn: isOn, state: state,
                                   onChange: onChange)
                .disabled(mode == .locked || state.isSaving)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// GitHub's plan limit on branch protection / rulesets (a private repository
/// on the Free plan): what it means, "See GitHub Plans" and its Share
/// button. Shown in the Branch Protection section and the protection sheet;
/// the rest of the screen keeps working.
struct CodeGitHubPlanNotice: View {

    let screen: AnalyticsScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text(CodeRepositorySettingsCopy.planNeededTitle)
                        .font(.subheadline.weight(.semibold))
                    Text(CodeRepositorySettingsCopy.planNeededMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } icon: {
                Image(systemName: "creditcard")
                    .foregroundStyle(.orange)
            }
            StackConsoleLinkActions(link: .gitHubPlans, screen: screen)
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("codeRepositorySettings.planNeeded")
    }
}

/// A Repository Settings picker in the row's mode: a menu that saves as it
/// changes, the same menu disabled, or the chosen title as text with a lock.
struct CodeRepositorySettingPickerRow<Value: Hashable>: View {

    let icon: String
    let iconColor: Color
    let title: String
    let selection: Value
    let options: [(value: Value, title: String)]
    let mode: CodeRepositorySettingRowMode
    var state: StackSaveState = .idle
    let identifier: String
    let onChange: (Value) -> Void

    var body: some View {
        switch mode {
        case .text:
            StackListRow(icon: icon, iconColor: iconColor, title: title,
                         value: options.first { $0.value == selection }?.title, accessory: .locked, valueLayout: .adaptive)
                .disabled(true)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(identifier)
        case .edit, .locked:
            StackAutosavePickerRow(icon: icon, iconColor: iconColor, title: title, selection: selection, options: options,
                                   state: state, onChange: onChange)
                .disabled(mode == .locked || state.isSaving)
                .accessibilityIdentifier(identifier)
        }
    }
}

/// A Repository Settings row that opens a sheet: the value after the title
/// and a chevron, or a lock when it can't be changed here.
struct CodeRepositorySettingNavigationRow: View {

    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    let mode: CodeRepositorySettingRowMode
    var isSaving = false
    let identifier: String
    let action: () -> Void

    var body: some View {
        StackTrackedButton(.repositorySettingRow, on: .codeRepositorySettings, action: action) {
            HStack(spacing: 8) {
                StackListRow(icon: icon, iconColor: iconColor, title: title, subtitle: subtitle, value: value,
                             accessory: mode == .edit ? (isSaving ? StackListRow.Accessory.none : nil) : .locked,
                             valueLayout: .adaptive)
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .disabled(mode != .edit || isSaving)
        .accessibilityIdentifier(identifier)
    }
}

/// An integer that saves as it changes: the title, the value and a
/// stepper; "Saving…" while the host saves; the value with a lock as text.
struct CodeRepositorySettingStepperRow: View {

    let title: String
    let value: Int
    let range: ClosedRange<Int>
    let mode: CodeRepositorySettingRowMode
    var state: StackSaveState = .idle
    let identifier: String
    let onChange: (Int) -> Void

    var body: some View {
        switch mode {
        case .text:
            LabeledContent(title) {
                HStack(spacing: 6) {
                    Text(value.formatted())
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier(identifier)
        case .edit, .locked:
            if case .saving(let label) = state {
                LabeledContent(title) {
                    StackSavingIndicator(label: label)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(identifier)
            } else {
                Stepper(value: Binding(get: { value }, set: { onChange($0) }), in: range) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(title)
                            Spacer(minLength: 8)
                            Text(value.formatted())
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        if let failure = state.failureMessage {
                            Text(failure)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
                .disabled(mode == .locked)
                .accessibilityIdentifier(identifier)
            }
        }
    }
}
