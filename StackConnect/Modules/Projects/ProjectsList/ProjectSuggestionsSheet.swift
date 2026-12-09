import SwiftUI

/// The groups of the projects list's "apps without a project" card: one row
/// per group (its app, the services it spans, its items). Tapping a group
/// opens the new project wizard prefilled from it.
struct ProjectSuggestionsSheet: View {

    let groups: [SuggestionGroup]
    let onSelect: (SuggestionGroup) -> Void
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(groups) { group in
                        buildRow(group)
                    }
                } footer: {
                    Text(String(localized: "Apps that belong to no project and match an item in another account: the same bundle ID or package name, a Firebase project that registers it, or a similar name.", comment: "Project suggestions sheet: footer explaining how the groups are found."))
                }
            }
            .navigationTitle(String(localized: "Suggestions", comment: "Project suggestions sheet: navigation title."))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(String(localized: "Close"), action: onClose)
                }
            }
        }
        .trackScreen(.projectSuggestions)
        .stackFormSheet()
    }

    private func buildRow(_ group: SuggestionGroup) -> some View {
        Button {
            onSelect(group)
        } label: {
            HStack(spacing: 12) {
                ProjectItemIcon(service: group.origin.item.service, iconURL: group.origin.iconURL, size: 40)

                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(group.linkSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    ProjectServiceBadges(services: group.services)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .stackDataRow()
        .accessibilityIdentifier("projectSuggestions.group")
    }
}
