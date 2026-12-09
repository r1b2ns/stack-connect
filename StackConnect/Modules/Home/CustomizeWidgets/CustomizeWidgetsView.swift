import SwiftUI

/// Add, remove, reorder (and, on a project dashboard, size) widgets: the
/// global Home's or a project's (`WidgetCustomizing`).
struct CustomizeWidgetsView<ViewModel: WidgetCustomizing>: View {

    @ObservedObject var viewModel: ViewModel
    /// The dashboard shows sizes where it was presented from (a project's
    /// two-column grid on regular width). On compact width every widget is
    /// full width, so the size menu would have no effect and is hidden.
    var offersSizes = true
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    /// The Firebase Analytics kind whose project is being picked.
    @State private var pickingFirebaseKind: HomeWidgetKind?

    private var state: WidgetCustomizationState { viewModel.widgetCustomization }

    var body: some View {
        NavigationStack {
            List {
                buildActiveSection()
                buildAvailableSection()
            }
            .navigationTitle(String(localized: "Customize Widgets"))
            .trackScreen(state.screen)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .environment(\.editMode, .constant(isEditing ? .active : .inactive))
            .navigationDestination(item: $pickingFirebaseKind) { kind in
                FirebaseWidgetProjectPicker(kind: kind, projects: state.firebaseProjects) { project in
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
            if state.widgets.isEmpty {
                buildEmptyActiveRow()
            } else {
                ForEach(state.widgets) { widget in
                    buildActiveRow(widget)
                }
                .onDelete { indexSet in
                    let ids = indexSet.map { state.widgets[$0].id }
                    for id in ids {
                        viewModel.removeWidget(id: id)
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

    /// The gallery: one section per account category (Stores, Analytics,
    /// Code), empty ones hidden. The Firebase project kinds open the project
    /// picker; the others are added straight away.
    @ViewBuilder
    private func buildAvailableSection() -> some View {
        ForEach(WidgetGallery.sections(for: viewModel.availableWidgetKinds())) { section in
            Section {
                ForEach(section.simpleKinds) { kind in
                    Button {
                        viewModel.addWidget(kind)
                    } label: {
                        buildAvailableRow(kind: kind)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("customizeWidgets.add.\(kind.rawValue)")
                }
                ForEach(section.firebaseProjectKinds) { kind in
                    Button {
                        pickingFirebaseKind = kind
                    } label: {
                        buildAvailableRow(kind: kind)
                    }
                    .foregroundStyle(.primary)
                    .disabled(state.firebaseProjects.isEmpty)
                    .accessibilityIdentifier("customizeWidgets.add.\(kind.rawValue)")
                }
            } header: {
                Label(section.category.widgetGalleryTitle, systemImage: section.category.groupIconName)
                    .accessibilityIdentifier("customizeWidgets.section.\(section.category.rawValue)")
            } footer: {
                if !section.firebaseProjectKinds.isEmpty, let hint = firebaseHint {
                    Text(hint)
                }
            }
        }
    }

    /// Why the Firebase widgets can't be added yet, if they can't.
    private var firebaseHint: String? {
        guard state.firebaseProjects.isEmpty else { return nil }
        if state.hasFirebaseAccounts {
            return String(localized: "Open your Firebase projects once so they can be picked here.",
                          comment: "Customize Widgets: Firebase accounts are stored but no project is known yet.")
        }
        return String(localized: "Connect a Firebase account to add these widgets.",
                      comment: "Customize Widgets: no Firebase account, so the Firebase Analytics widgets can't be added.")
    }

    // MARK: - Rows

    /// The pinned Firebase project as the subtitle, else the summary; the
    /// size menu when the dashboard lays widgets out by size.
    private func buildActiveRow(_ widget: HomeWidgetConfiguration) -> some View {
        HStack(spacing: 12) {
            buildIcon(kind: widget.kind)
            VStack(alignment: .leading, spacing: 2) {
                Text(widget.kind.displayName)
                    .font(.body)
                    .fontWeight(.medium)
                Text(widget.firebaseProject?.displayName ?? widget.kind.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if state.supportsSizes && offersSizes && !isEditing && widget.kind.supportedSizes.count > 1 {
                buildSizeMenu(widget)
            }
        }
        .padding(.vertical, 4)
        // The row is the element (its size menu stays its own): on a plain
        // stack the identifier would land on every child instead.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("customizeWidgets.active.\(widget.kind.rawValue)")
    }

    private func buildSizeMenu(_ widget: HomeWidgetConfiguration) -> some View {
        Menu {
            Picker(
                String(localized: "Size", comment: "Customize Widgets: menu that picks a widget's size on a project dashboard."),
                selection: Binding(
                    get: { widget.size },
                    set: { viewModel.setWidgetSize(id: widget.id, to: $0) }
                )
            ) {
                ForEach(widget.kind.supportedSizes) { size in
                    Label(size.displayName, systemImage: size.systemImage)
                        .tag(size)
                }
            }
        } label: {
            Label(widget.size.displayName, systemImage: widget.size.systemImage)
                .font(.caption)
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("customizeWidgets.size")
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
            if !state.widgets.isEmpty {
                StackTrackedButton(isEditing ? String(localized: "Done") : String(localized: "Edit"), button: isEditing ? .done : .edit, on: state.screen) {
                    isEditing.toggle()
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            StackTrackedButton(String(localized: "Close"), button: .close, on: state.screen) {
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
