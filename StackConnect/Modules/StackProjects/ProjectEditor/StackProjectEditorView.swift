import SwiftUI
import UIKit

// MARK: - Factory

@MainActor
struct StackProjectEditorViewFactory {
    /// The create / edit sheet. `onFinish` gets the saved project, or `nil`
    /// when cancelled.
    static func build(mode: StackProjectEditorMode, onFinish: @escaping (StackProject?) -> Void) -> some View {
        StackProjectEditorEntry(mode: mode, onFinish: onFinish)
    }
}

// MARK: - Entry

private struct StackProjectEditorEntry: View {
    @StateObject private var coordinator = StackProjectEditorCoordinator()
    @StateObject private var viewModel: StackProjectEditorViewModel
    let onFinish: (StackProject?) -> Void

    init(mode: StackProjectEditorMode, onFinish: @escaping (StackProject?) -> Void) {
        _viewModel = StateObject(wrappedValue: StackProjectEditorViewModel(mode: mode))
        self.onFinish = onFinish
    }

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            StackProjectEditorView(viewModel: viewModel, onFinish: onFinish)
                .navigationDestination(for: StackProjectEditorRoute.self) { route in
                    switch route {
                    case .linkItems:
                        StackProjectItemPickerViewFactory.build(makeViewModel: viewModel.makePickerViewModel)
                    case .pushSettings(let scope):
                        ProjectPushSettingsViewFactory.build(scope: scope, navigator: coordinator)
                    case .scopedPushSettings(let destination):
                        ScopedPushSettingsView(destination: destination)
                    }
                }
        }
        // "Push" without a subscription: the subscription flow over the sheet.
        .pushSubscriptionGate(coordinator.pushGate)
        .environmentObject(coordinator)
        .stackFormSheet()
    }
}

// MARK: - View

/// Name (required) and the linked items, grouped by store; "Link Items"
/// opens the picker of every account's items.
struct StackProjectEditorView<ViewModel: StackProjectEditorViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onFinish: (StackProject?) -> Void
    @EnvironmentObject private var coordinator: StackProjectEditorCoordinator
    @FocusState private var isNameFocused: Bool
    @FocusState private var isDescriptionFocused: Bool
    /// A new project's name is focused once, on the sheet's first
    /// appearance: never again when coming back from "Link Items".
    @State private var hasAutoFocusedName = false

    private var state: StackProjectEditorUiState { viewModel.uiState }

    var body: some View {
        Form {
            buildIconSection()
            buildNameSection()
            buildDescriptionSection()
            buildLinkSection()
            buildChangeIconSection()
            ForEach(state.groups) { group in
                buildGroupSection(group)
            }
            if state.showsPush {
                buildPushSection()
            }
            if let error = state.errorMessage {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(state.title)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.projectEditor)
        .toolbar { buildToolbar() }
        // Again when the picker closes (a Firebase list it loaded live).
        .onAppear { Task { await viewModel.load() } }
        .task {
            // `.task` runs on every appearance (the picker's pop included):
            // only the first one of a new project focuses the name.
            guard state.isNew, !hasAutoFocusedName else { return }
            hasAutoFocusedName = true
            isNameFocused = true
        }
        // Covered by the picker (or closing): the keyboard goes with it and
        // nothing brings it back on return.
        .onDisappear {
            isNameFocused = false
            isDescriptionFocused = false
        }
        .interactiveDismissDisabled(state.isSaving)
        .sheet(isPresented: $coordinator.isShowingIconPicker) {
            StackProjectIconPickerViewFactory.build(
                makeViewModel: {
                    viewModel.makeIconPickerViewModel(isCameraAvailable: UIImagePickerController.isSourceTypeAvailable(.camera))
                },
                onClose: coordinator.dismissIconPicker
            )
        }
    }

    // MARK: - Sections

    /// The project's tile: opens the "Project Icon" sheet, like the
    /// "Change Icon" row under "Link Items".
    private func buildIconSection() -> some View {
        Section {
            Button(action: showIconPicker) {
                StackProjectIconView(tile: state.tile, size: 96)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(StackProjectIconCopy.sheetTitle)
            .accessibilityValue(state.tile.accessibilityDescription)
            .accessibilityHint(StackProjectIconCopy.change)
            .accessibilityIdentifier("projectEditor.icon")
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .listRowBackground(Color.clear)
        }
    }

    /// "Change Icon" after "Link Items": an app's icon is picked once the
    /// project's items are linked. Same layout as `StackListRow`, with the
    /// project's own tile in place of the symbol tile.
    private func buildChangeIconSection() -> some View {
        Section {
            Button(action: showIconPicker) {
                HStack(spacing: 12) {
                    StackProjectIconView(tile: state.tile)
                        .accessibilityHidden(true)
                    Text(StackProjectIconCopy.change)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityValue(state.tile.accessibilityDescription)
            .accessibilityIdentifier("projectEditor.changeIcon")
        } footer: {
            Text(StackProjectIconCopy.editorCaption)
        }
    }

    private func showIconPicker() {
        isNameFocused = false
        isDescriptionFocused = false
        coordinator.showIconPicker()
    }

    private func buildNameSection() -> some View {
        Section {
            TextField(
                String(localized: "Project Name", comment: "Projects: placeholder of the project name field."),
                text: Binding(get: { viewModel.uiState.name }, set: { viewModel.setName($0) })
            )
            .focused($isNameFocused)
            .textInputAutocapitalization(.words)
            .submitLabel(.done)
            .accessibilityIdentifier("projectEditor.name")
        } header: {
            HStack {
                Text("Name", comment: "Projects: header of the project name field.")
                Spacer(minLength: 8)
                StackProjectCopy.nameCounter(for: state.name)
                    .textCase(nil)
            }
        }
    }

    private func buildDescriptionSection() -> some View {
        Section {
            TextField(StackProjectCopy.descriptionPlaceholder, text: $viewModel.uiState.description, axis: .vertical)
                .lineLimit(3...5)
                .focused($isDescriptionFocused)
                .accessibilityIdentifier("projectEditor.description")
        } header: {
            Text(StackProjectCopy.descriptionTitle)
        }
    }

    private func buildLinkSection() -> some View {
        Section {
            StackTrackedButton(.linkItems, on: .projectEditor) {
                // Dismiss the keyboard before pushing the picker.
                isNameFocused = false
                isDescriptionFocused = false
                coordinator.showLinkItems()
            } label: {
                StackListRow(
                    icon: "link",
                    iconColor: .blue,
                    title: String(localized: "Link Items", comment: "Projects: opens the picker of the apps, Firebase projects and repositories to link to a project."),
                    value: StackProjectCopy.itemCount(state.selectedCount)
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("projectEditor.linkItems")
        } footer: {
            Text("Apps, Firebase projects and repositories from any of your accounts. An item can belong to more than one project.",
                 comment: "Projects: footer of the Link Items row of the project editor.")
        }
    }

    /// "Push": the push settings of the project's items only, once the
    /// subscription is verified.
    private func buildPushSection() -> some View {
        Section {
            StackTrackedButton(.projectPush, on: .projectEditor) {
                isNameFocused = false
                isDescriptionFocused = false
                coordinator.showPushSettings(state.pushScope)
            } label: {
                PushScopeEntryRowLabel()
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("projectEditor.push")
        }
    }

    private func buildGroupSection(_ group: StackProjectItemGroup) -> some View {
        Section {
            ForEach(group.items) { item in
                StackProjectItemRow(item: item, showsChevron: false)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            viewModel.remove(item.item)
                        } label: {
                            Label(String(localized: "Unlink", comment: "Projects: removes an item from the project being edited (the item stays in its account)."),
                                  systemImage: "minus.circle")
                        }
                    }
            }
        } header: {
            StackAccountGroupHeader(projectGroup: group)
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .projectEditor) {
                viewModel.discardDraft()
                onFinish(nil)
            }
            .accessibilityIdentifier("projectEditor.cancel")
        }
        ToolbarItem(placement: .confirmationAction) {
            if state.isSaving {
                ProgressView()
            } else {
                Button(state.isNew
                       ? String(localized: "Create", comment: "Projects: saves a new project.")
                       : String(localized: "Save")) {
                    Task {
                        if let saved = await viewModel.save() {
                            onFinish(saved)
                        }
                    }
                }
                .fontWeight(.semibold)
                .disabled(!state.canSave)
                .accessibilityIdentifier("projectEditor.save")
            }
        }
    }
}
