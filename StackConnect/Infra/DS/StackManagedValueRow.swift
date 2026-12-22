import SwiftUI

/// A value the service manages itself, shown where an editable field would
/// be: `{lock} {title}` and why it can't be edited. Used by the Remote Config
/// parameter sheet and the Growth flag form (a rollout, a personalization or
/// an experiment, edited in the Firebase console).
struct StackManagedValueRow: View {

    /// What the value is ("Rollout", "Experiment", …).
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(title)
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(String(localized: "remoteConfig.managed.note", defaultValue: "Managed in the Firebase console. It can't be edited here.",
                        comment: "Remote Config: under a parameter value served by a rollout, a personalization or an A/B test, which the app shows but doesn't edit."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    List {
        StackManagedValueRow(title: "Rollout")
    }
}
