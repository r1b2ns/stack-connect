import SwiftUI

/// The read-only "Profile: Developer" line of the export contents and the
/// import preview: the onboarding profile always travels in a backup, so it
/// is shown but never a checkbox.
struct BackupProfileRow: View {

    let profile: OnboardingProfile
    /// What happens to it ("Always included", "Always imported").
    let subtitle: String

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: "person.crop.circle.fill", color: .indigo)
            VStack(alignment: .leading, spacing: 2) {
                Text(String(localized: "backup.profile.title", defaultValue: "Profile: \(profile.title)",
                            comment: "Backup export and import preview: read-only line with the onboarding profile; the argument is the profile name (Developer, Marketing…)."))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
