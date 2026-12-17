import SwiftUI

/// "Add to Project" (flag `projects`): the user's StackConnect projects,
/// a checkmark on those holding this repository; a tap links or unlinks it
/// at once.
struct CodeRepositoryProjectsSheet: View {

    @ObservedObject var center: CodeRepositoryActionCenter

    private var state: CodeRepositoryActionsState { center.state }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !state.hasLoadedProjects {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else if state.projects.isEmpty {
                        Text(CodeRepositoryActionsCopy.noProjects)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("codeProjects.empty")
                    } else {
                        ForEach(state.projects) { project in
                            buildRow(project)
                        }
                    }
                } footer: {
                    Text(CodeRepositoryActionsCopy.projectsFooter)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(CodeRepositoryActionsCopy.projectsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(CodeRepositoryActionsCopy.done) { center.dismissProjects() }
                        .accessibilityIdentifier("codeProjects.done")
                }
            }
        }
        .trackScreen(.codeRepositoryProjects)
        .accessibilityIdentifier("codeProjects.sheet")
    }

    private func buildRow(_ project: CodeRepositoryProjectChoice) -> some View {
        StackTrackedButton(.repositoryProjectRow, on: .codeRepositoryProjects) {
            center.toggleProject(project.id)
        } label: {
            HStack(spacing: 12) {
                StackProjectIconView(tile: project.tile)
                    .accessibilityHidden(true)
                Text(project.name)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if project.isLinked {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityAddTraits(project.isLinked ? .isSelected : [])
        .accessibilityIdentifier("codeProjects.row.\(project.name)")
    }
}
