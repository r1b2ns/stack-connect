import SwiftUI

/// Where a row that saves as it changes is: idle, saving ("Saving…" with a
/// spinner instead of the control), or failed (a red line under the title:
/// the value was restored). The texts come from the caller.
enum StackSaveState: Equatable {
    case idle
    case saving(String)
    case failed(String)

    var isSaving: Bool {
        if case .saving = self { return true }
        return false
    }

    /// The red line under the title, when failed.
    var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

/// A toggle that saves as it changes, like iOS Settings: `StackRowLabel`
/// with a trailing `Toggle`, a spinner with "Saving…" while the host saves,
/// and "Didn't save. Value restored." under the title after a failure.
/// Apply `.disabled(_:)` / `.accessibilityIdentifier(_:)` from the caller.
struct StackAutosaveToggleRow: View {

    let icon: String
    let iconColor: Color
    let title: String
    var subtitle: String? = nil
    let isOn: Bool
    var state: StackSaveState = .idle
    let onChange: (Bool) -> Void

    var body: some View {
        if case .saving(let label) = state {
            HStack(spacing: 12) {
                StackRowLabel(icon: icon, iconColor: iconColor, title: title, subtitle: subtitle)
                Spacer(minLength: 8)
                StackSavingIndicator(label: label)
            }
            .accessibilityElement(children: .combine)
        } else {
            Toggle(isOn: Binding(get: { isOn }, set: { onChange($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    StackRowLabel(icon: icon, iconColor: iconColor, title: title, subtitle: subtitle)
                    if let failure = state.failureMessage {
                        StackSaveFailureText(message: failure)
                    }
                }
            }
        }
    }
}

/// A picker that saves as it changes: the label, the chosen option in a
/// menu, "Saving…" while the host saves and the failure line after.
struct StackAutosavePickerRow<Value: Hashable>: View {

    let icon: String
    let iconColor: Color
    let title: String
    let selection: Value
    /// The options, in order, with their titles.
    let options: [(value: Value, title: String)]
    var state: StackSaveState = .idle
    let onChange: (Value) -> Void

    var body: some View {
        if case .saving(let label) = state {
            HStack(spacing: 12) {
                StackRowLabel(icon: icon, iconColor: iconColor, title: title)
                Spacer(minLength: 8)
                StackSavingIndicator(label: label)
            }
            .accessibilityElement(children: .combine)
        } else {
            Picker(selection: Binding(get: { selection }, set: { onChange($0) })) {
                ForEach(options, id: \.value) { option in
                    Text(option.title).tag(option.value)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    StackRowLabel(icon: icon, iconColor: iconColor, title: title)
                    if let failure = state.failureMessage {
                        StackSaveFailureText(message: failure)
                    }
                }
            }
            .pickerStyle(.menu)
        }
    }
}

/// A spinner and "Saving…".
struct StackSavingIndicator: View {
    let label: String

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// "Didn't save. Value restored." under a row's title.
struct StackSaveFailureText: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(.red)
            .padding(.leading, 44)
    }
}

#Preview {
    Form {
        StackAutosaveToggleRow(icon: "book", iconColor: .orange, title: "Wiki", isOn: true) { _ in }
        StackAutosaveToggleRow(icon: "bolt", iconColor: .yellow, title: "Auto-merge", isOn: true, state: .saving("Saving…")) { _ in }
        StackAutosaveToggleRow(icon: "trash", iconColor: .red, title: "Delete Branch After Merge", isOn: false,
                               state: .failed("Didn't save. Value restored.")) { _ in }
        StackAutosavePickerRow(icon: "arrow.triangle.merge", iconColor: .purple, title: "Merge Method", selection: 0,
                               options: [(0, "Merge Commit"), (1, "Fast-forward")]) { _ in }
    }
}
