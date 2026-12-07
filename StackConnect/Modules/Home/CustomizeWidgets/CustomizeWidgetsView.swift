import SwiftUI

struct CustomizeWidgetsView<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    /// The Firebase Analytics kind whose project is being picked.
    @State private var pickingFirebaseKind: HomeWidgetKind?

    var body: some View {
        NavigationStack {
            List {
                buildActiveSection()
                buildAvailableSection()
            }
            .navigationTitle(String(localized: "Customize Widgets"))
            .trackScreen(.customizeWidgets)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .environment(\.editMode, .constant(isEditing ? .active : .inactive))
            .navigationDestination(item: $pickingFirebaseKind) { kind in
                FirebaseWidgetProjectPicker(kind: kind, projects: viewModel.uiState.firebaseWidgetProjects) { project in
                    viewModel.addFirebaseWidget(kind, project: project)
                    pickingFirebaseKind = nil
                }
            }
            .task { await viewModel.loadFirebaseWidgetProjects() }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func buildActiveSection() -> some View {
        Section {
            if viewModel.uiState.widgets.isEmpty {
                buildEmptyActiveRow()
            } else {
                ForEach(viewModel.uiState.widgets, id: \.id) { widget in
                    buildActiveRow(kind: widget.kind, subtitle: widget.configuration.firebaseProject?.displayName)
                }
                .onDelete { indexSet in
                    for index in indexSet {
                        let widget = viewModel.uiState.widgets[index]
                        viewModel.removeWidget(id: widget.id)
                    }
                }
                .onMove { source, destination in
                    viewModel.moveWidgets(from: source, to: destination)
                }
            }
        } header: {
            Text(String(localized: "Active"))
        }
    }

    @ViewBuilder
    private func buildAvailableSection() -> some View {
        let available = viewModel.availableWidgetKinds()
        let simple = available.filter { !$0.requiresFirebaseProject }
        let firebase = available.filter(\.requiresFirebaseProject)
        if !simple.isEmpty {
            Section {
                ForEach(simple) { kind in
                    Button {
                        viewModel.addWidget(kind)
                    } label: {
                        buildAvailableRow(kind: kind)
                    }
                    .foregroundStyle(.primary)
                }
            } header: {
                Text(String(localized: "Add Widgets"))
            }
        }
        if !firebase.isEmpty {
            Section {
                ForEach(firebase) { kind in
                    Button {
                        pickingFirebaseKind = kind
                    } label: {
                        buildAvailableRow(kind: kind)
                    }
                    .foregroundStyle(.primary)
                    .disabled(viewModel.uiState.firebaseWidgetProjects.isEmpty)
                }
            } header: {
                Text(String(localized: "Firebase Analytics", comment: "Customize Widgets: section of the widgets that pin a Firebase project."))
            } footer: {
                if let hint = firebaseHint {
                    Text(hint)
                }
            }
        }
    }

    /// Why the Firebase widgets can't be added yet, if they can't.
    private var firebaseHint: String? {
        guard viewModel.uiState.firebaseWidgetProjects.isEmpty else { return nil }
        if viewModel.uiState.hasFirebaseAccounts {
            return String(localized: "Open your Firebase projects once so they can be picked here.",
                          comment: "Customize Widgets: Firebase accounts are stored but no project is known yet.")
        }
        return String(localized: "Connect a Firebase account to add these widgets.",
                      comment: "Customize Widgets: no Firebase account, so the Firebase Analytics widgets can't be added.")
    }

    // MARK: - Rows

    /// - Parameter subtitle: the pinned Firebase project, else the summary.
    private func buildActiveRow(kind: HomeWidgetKind, subtitle: String?) -> some View {
        HStack(spacing: 12) {
            buildIcon(kind: kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.displayName)
                    .font(.body)
                    .fontWeight(.medium)
                Text(subtitle ?? kind.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func buildAvailableRow(kind: HomeWidgetKind) -> some View {
        HStack(spacing: 12) {
            buildIcon(kind: kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.displayName)
                    .font(.body)
                    .fontWeight(.medium)
                Text(kind.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "plus.circle.fill")
                .font(.title3)
                .foregroundStyle(.blue)
        }
        .padding(.vertical, 4)
    }

    private func buildIcon(kind: HomeWidgetKind) -> some View {
        Image(systemName: kind.systemImage)
            .font(.title3)
            .foregroundStyle(.white)
            .frame(width: 36, height: 36)
            .background(kind.tintColor)
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func buildEmptyActiveRow() -> some View {
        HStack(spacing: 8) {
            Image(systemName: "rectangle.dashed")
                .foregroundStyle(.tertiary)
            Text(String(localized: "No active widgets"))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            if !viewModel.uiState.widgets.isEmpty {
                StackTrackedButton(isEditing ? String(localized: "Done") : String(localized: "Edit"), button: isEditing ? .done : .edit, on: .customizeWidgets) {
                    isEditing.toggle()
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            StackTrackedButton(String(localized: "Close"), button: .close, on: .customizeWidgets) {
                dismiss()
            }
        }
    }
}

// MARK: - Firebase project picker

/// Picks the Firebase project a Firebase Analytics widget shows, among the
/// projects the app has stored (grouped by account when there are several).
private struct FirebaseWidgetProjectPicker: View {

    let kind: HomeWidgetKind
    let projects: [HomeWidgetFirebaseTarget]
    let onPick: (HomeWidgetFirebaseTarget) -> Void

    private var groups: [(account: String, projects: [HomeWidgetFirebaseTarget])] {
        let grouped = Dictionary(grouping: projects) { $0.accountName ?? $0.accountId }
        return grouped.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            .map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        List {
            ForEach(groups, id: \.account) { group in
                Section {
                    ForEach(group.projects) { project in
                        Button {
                            onPick(project)
                        } label: {
                            buildRow(project)
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    if groups.count > 1 {
                        Text(group.account)
                    }
                }
            }
        }
        .navigationTitle(String(localized: "Choose Project", comment: "Customize Widgets: title of the Firebase project picker of a Firebase Analytics widget."))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func buildRow(_ project: HomeWidgetFirebaseTarget) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "flame.fill")
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.orange)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(project.displayName)
                    .font(.body)
                Text(project.projectId)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "plus.circle.fill")
                .font(.title3)
                .foregroundStyle(.blue)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
