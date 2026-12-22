import SwiftUI
import UIKit

// MARK: - Detail (sheet)

/// A flag: its default value, then the value each audience gets, in
/// evaluation order. "Edit" opens the form inside the sheet.
struct GrowthFlagDetailView: View {

    let model: GrowthFlagDetailModel
    let canEdit: Bool
    let makeEditor: (GrowthFlagsTraits) -> GrowthFlagEditViewModel
    let traits: GrowthFlagsTraits?
    let onSave: (GrowthFlag) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var showDeleteAlert = false

    var body: some View {
        NavigationStack {
            List {
                buildOverviewSection()
                buildDefaultSection()
                buildAudiencesSection()
                if canEdit {
                    buildDangerSection()
                }
            }
            .navigationTitle(model.flag.key)
            .trackScreen(.growthFlagDetail)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .stackNavigationDestination(isPresented: $isEditing) {
                if let traits {
                    GrowthFlagEditEntry(
                        makeViewModel: { makeEditor(traits) },
                        onSave: { flag in
                            onSave(flag)
                            dismiss()
                        },
                        onCancel: { isEditing = false }
                    )
                }
            }
            .alert(String(localized: "Delete Flag", comment: "Growth flag detail: delete confirmation title."), isPresented: $showDeleteAlert) {
                StackTrackedButton(String(localized: "Delete"), button: .confirmDelete, on: .growthFlagDetail, role: .destructive) {
                    onDelete()
                    dismiss()
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .growthFlagDetail, role: .cancel) {}
            } message: {
                Text("Are you sure you want to delete \"\(model.flag.key)\"? This cannot be undone.")
            }
        }
    }

    // MARK: - Sections

    private func buildOverviewSection() -> some View {
        Section {
            HStack {
                Label(String(localized: "Name"), systemImage: "key.fill")
                Spacer()
                Text(model.flag.key)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                StackTrackedButton(.copy, on: .growthFlagDetail) {
                    UIPasteboard.general.string = model.flag.key
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Copy \(String(localized: "Name"))"))
            }

            LabeledContent(String(localized: "Data Type"), value: model.flag.valueType.displayName)

            if let description = model.flag.description, !description.isEmpty {
                LabeledContent(String(localized: "Description"), value: description)
            }

            // Remote Config only.
            if let group = model.group {
                LabeledContent(String(localized: "Parameter Group", comment: "Growth flag detail: the Firebase Remote Config parameter group that owns the flag."), value: group)
            }
        } header: {
            Text(String(localized: "Identity"))
        }
    }

    private func buildDefaultSection() -> some View {
        Section {
            Text(model.defaultValue)
                .font(.system(.body, design: model.flag.valueType == .json ? .monospaced : .default))
                .textSelection(.enabled)
        } header: {
            Text(String(localized: "Default Value"))
        }
    }

    @ViewBuilder
    private func buildAudiencesSection() -> some View {
        Section {
            if model.rows.isEmpty {
                Text(String(localized: "Every user gets the default value.", comment: "Growth flag detail: the flag has no audience-specific value."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.rows) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(row.audienceName)
                                .font(.subheadline)
                                .fontWeight(.medium)
                            Spacer()
                            Text(row.value)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        if let summary = row.audienceSummary, !summary.isEmpty {
                            Text(summary)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .lineLimit(2)
                        }
                    }
                }
            }
        } header: {
            Text(GrowthMenuSection.audiences.title)
        } footer: {
            if !model.rows.isEmpty {
                Text(String(localized: "The first matching audience wins.", comment: "Growth flag detail: footer of the per-audience values, listed in evaluation order."))
            }
        }
    }

    private func buildDangerSection() -> some View {
        Section {
            StackTrackedButton(.delete, on: .growthFlagDetail, role: .destructive) {
                showDeleteAlert = true
            } label: {
                Label(String(localized: "Delete Flag", comment: "Growth flag detail: delete confirmation title."), systemImage: "trash")
                    .foregroundStyle(.red)
            }
        }
    }

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            StackTrackedButton(String(localized: "Done"), button: .done, on: .growthFlagDetail) { dismiss() }
        }
        if canEdit, traits != nil {
            ToolbarItem(placement: .primaryAction) {
                StackTrackedButton(String(localized: "Edit"), button: .edit, on: .growthFlagDetail) {
                    isEditing = true
                }
            }
        }
    }
}

// MARK: - Edit entry

/// Owns the form's ViewModel for as long as the form is shown.
struct GrowthFlagEditEntry: View {
    @StateObject private var viewModel: GrowthFlagEditViewModel
    let onSave: (GrowthFlag) -> Void
    let onCancel: () -> Void

    init(makeViewModel: @escaping () -> GrowthFlagEditViewModel, onSave: @escaping (GrowthFlag) -> Void, onCancel: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        self.onSave = onSave
        self.onCancel = onCancel
    }

    var body: some View {
        GrowthFlagEditView(viewModel: viewModel, onSave: onSave, onCancel: onCancel)
    }
}

// MARK: - Edit form

struct GrowthFlagEditView<ViewModel: GrowthFlagEditViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onSave: (GrowthFlag) -> Void
    let onCancel: () -> Void

    var body: some View {
        List {
            buildIdentitySection()
            buildDefaultSection()
            buildValuesSection()
        }
        .navigationTitle(viewModel.uiState.isNew
                         ? String(localized: "New Flag", comment: "Growth flags: toolbar button that creates a flag.")
                         : String(localized: "Edit Flag", comment: "Growth flag form title when editing."))
        .trackScreen(.growthFlagEdit)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .growthFlagEdit) { onCancel() }
            }
            ToolbarItem(placement: .confirmationAction) {
                StackTrackedButton(
                    viewModel.uiState.isNew ? String(localized: "Create") : String(localized: "Save"),
                    button: viewModel.uiState.isNew ? .create : .save,
                    on: .growthFlagEdit
                ) {
                    if let flag = viewModel.makeFlag() { onSave(flag) }
                }
                .disabled(!viewModel.uiState.isValid)
            }
        }
    }

    private func buildIdentitySection() -> some View {
        Section {
            LabeledContent(String(localized: "Name")) {
                TextField(String(localized: "flag_key", comment: "Growth flag form: placeholder of the flag key field."), text: $viewModel.uiState.key)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }

            LabeledContent(String(localized: "Description")) {
                TextField(String(localized: "Optional"), text: $viewModel.uiState.description)
                    .multilineTextAlignment(.trailing)
            }

            Picker(String(localized: "Data Type"), selection: $viewModel.uiState.valueType) {
                ForEach(FlagValueType.editable, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
        } header: {
            Text(String(localized: "Identity"))
        } footer: {
            if viewModel.uiState.isKeyTaken {
                Text(String(localized: "A flag with this name already exists.", comment: "Growth flag form: the key is taken by another flag of the project."))
                    .foregroundStyle(.red)
            }
        }
    }

    private func buildDefaultSection() -> some View {
        Section {
            if let managed = viewModel.uiState.original.managedDefaultValue {
                StackManagedValueRow(title: managed.title)
            } else if viewModel.uiState.traits.supportsInAppDefault {
                Toggle(String(localized: "Use In-App Default"), isOn: $viewModel.uiState.usesInAppDefault)
            }
            if viewModel.uiState.original.managedDefaultValue == nil,
               !(viewModel.uiState.traits.supportsInAppDefault && viewModel.uiState.usesInAppDefault) {
                LabeledContent(String(localized: "Default Value")) {
                    GrowthFlagValueField(text: $viewModel.uiState.defaultText, type: viewModel.uiState.valueType)
                }
            }
        } header: {
            Text(String(localized: "Default Value"))
        } footer: {
            if viewModel.uiState.usesInAppDefault {
                Text("The app's compiled-in default value will be used.")
            }
        }
    }

    private func buildValuesSection() -> some View {
        Section {
            ForEach($viewModel.uiState.values) { $entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.audienceName)
                        .font(.subheadline)
                        .fontWeight(.medium)
                    if let managed = entry.managedValue {
                        StackManagedValueRow(title: managed.title)
                            .font(.callout)
                    } else if viewModel.uiState.traits.supportsInAppDefault {
                        Toggle(String(localized: "Use In-App Default"), isOn: $entry.usesInAppDefault)
                            .font(.callout)
                    }
                    if entry.managedValue == nil, !entry.usesInAppDefault {
                        GrowthFlagValueField(text: $entry.text, type: viewModel.uiState.valueType)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .deleteDisabled(entry.managedValue != nil)
            }
            .onDelete { viewModel.removeValues(at: $0) }

            if !viewModel.uiState.availableAudiences.isEmpty {
                Menu {
                    ForEach(viewModel.uiState.availableAudiences) { audience in
                        StackTrackedButton(audience.name, button: .add, on: .growthFlagEdit) {
                            viewModel.addValue(for: audience)
                        }
                    }
                } label: {
                    Label(String(localized: "Add Audience Value", comment: "Growth flag form: menu that gives an audience its own value."), systemImage: "plus.circle")
                }
            }
        } header: {
            Text(GrowthMenuSection.audiences.title)
        } footer: {
            Text(String(localized: "An audience's value overrides the default for users in it. The first matching audience wins.", comment: "Growth flag form: footer of the per-audience values."))
        }
    }
}

// MARK: - Value field

/// The text field of a flag value, shaped by its type.
struct GrowthFlagValueField: View {
    @Binding var text: String
    let type: FlagValueType

    var body: some View {
        switch type {
        case .bool:
            Picker("", selection: $text) {
                Text("true").tag("true")
                Text("false").tag("false")
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 120)
        case .number:
            TextField("0", text: $text)
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
        case .json:
            TextField("{}", text: $text)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(.caption, design: .monospaced))
        case .string:
            TextField(String(localized: "value"), text: $text)
                .multilineTextAlignment(.trailing)
        }
    }
}
