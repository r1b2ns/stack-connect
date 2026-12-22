import SwiftUI
import APIProviderFirebase

// MARK: - Factory

@MainActor
struct RemoteConfigViewFactory {
    static func build(project: FirebaseProjectModel, account: AccountModel) -> some View {
        RemoteConfigEntry(project: project, account: account)
    }
}

// MARK: - Entry

private struct RemoteConfigEntry: View {
    let project: FirebaseProjectModel
    let account: AccountModel

    @StateObject private var viewModel: RemoteConfigViewModel

    init(project: FirebaseProjectModel, account: AccountModel) {
        self.project = project
        self.account = account
        _viewModel = StateObject(wrappedValue: RemoteConfigViewModel(project: project, account: account))
    }

    var body: some View {
        RemoteConfigView(viewModel: viewModel)
    }
}

// MARK: - View

struct RemoteConfigView<ViewModel: RemoteConfigViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        buildContent()
            // Inside the fixed bar's inset, so the toast shows above Publish.
            .toast(message: $viewModel.uiState.toastMessage)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if viewModel.uiState.canEdit { buildPublishBar() }
            }
            .searchable(
                text: $viewModel.uiState.searchQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: String(localized: "Search parameters")
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: viewModel.uiState.searchQuery, resultCount: viewModel.uiState.filteredParameters.count, on: .remoteConfig)
            .toolbar { buildToolbar() }
            // Search and toolbar actions belong to the content: hidden while the
            // Google access prompt replaces it (they would call the API without access).
            .googleAccessPrompt(viewModel.uiState.googleAccessPrompt) { await viewModel.resolveGoogleAccess() }
            .navigationTitle(String(localized: "Remote Config"))
            .trackScreen(.remoteConfig)
            .navigationBarTitleDisplayMode(.inline)
            // Outside the access prompt: the edits are still there behind it.
            .stackGuardedBack(!viewModel.uiState.pendingChanges.isEmpty, identifier: "remoteConfig.back") {
                if viewModel.requestLeave() { dismiss() }
            }
            .stackConfirmationAlert(
                presenting: viewModel.uiState.discardRequest,
                confirmation: RemoteConfigCopy.discard,
                isPresented: Binding(
                    get: { viewModel.uiState.discardRequest != nil },
                    set: { if !$0 { viewModel.uiState.discardRequest = nil } }
                ),
                onCancel: { viewModel.keepEditing() },
                onConfirm: { request in
                    Task {
                        if await viewModel.confirmDiscard(request) { dismiss() }
                    }
                }
            )
            .task { await viewModel.loadIfNeeded() }
            .refreshable { await refresh() }
            .sheet(item: $viewModel.uiState.selectedParameter) { item in
                RemoteConfigParameterDetailSheet(
                    item: item,
                    conditions: viewModel.uiState.conditions,
                    existingNames: Set(viewModel.uiState.parameters.map(\.name)),
                    onSave: { name, newName, param in
                        viewModel.updateParameter(name, renamedTo: newName, parameter: param)
                    },
                    onDelete: { name in
                        viewModel.deleteParameter(name)
                    }
                )
            }
            .sheet(isPresented: $viewModel.uiState.showCreateParameter) {
                RemoteConfigCreateParameterSheet(
                    conditions: viewModel.uiState.conditions,
                    existingNames: Set(viewModel.uiState.parameters.map(\.name))
                ) { name, param in
                    viewModel.addParameter(name, parameter: param)
                    viewModel.uiState.showCreateParameter = false
                } onCancel: {
                    viewModel.uiState.showCreateParameter = false
                }
            }
            // The access prompt hides the content, and its toast with it.
            .toast(message: viewModel.uiState.googleAccessPrompt == nil ? .constant(nil) : $viewModel.uiState.toastMessage)
    }

    /// Pull to refresh. While the discard question is open the refresh stays
    /// open too: ending it as the alert comes up leaves the system spinner
    /// stuck above the list.
    private func refresh() async {
        await viewModel.refresh()
        while viewModel.uiState.discardRequest != nil || viewModel.uiState.isLoading {
            guard (try? await Task.sleep(for: .milliseconds(100))) != nil else { return }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isLoading && viewModel.uiState.parameters.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.uiState.error {
            buildError(error)
        } else {
            buildList()
        }
    }

    private func buildError(_ message: String) -> some View {
        ContentUnavailableView {
            Label(String(localized: "Error"), systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: .remoteConfig) {
                Task { await viewModel.load() }
            }
        }
    }

    private func buildList() -> some View {
        List {
            buildNavigationSection()
            buildParametersSection()
            buildVersionSection()
        }
        .safeAreaInset(edge: .top, spacing: 0) { buildUnpublishedNotice() }
        .animation(.default, value: viewModel.uiState.pendingChanges.isEmpty)
    }

    // MARK: - Unpublished Changes

    /// Fixed above the list: how many edits wait for Publish.
    @ViewBuilder
    private func buildUnpublishedNotice() -> some View {
        let changes = viewModel.uiState.pendingChanges
        if !changes.isEmpty {
            StackNoteBox(
                title: RemoteConfigCopy.unpublishedTitle(changes.count),
                text: RemoteConfigCopy.unpublishedMessage,
                systemImage: "pencil.circle.fill"
            )
            // Always on screen: the largest sizes would leave no room for the list.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityIdentifier("remoteConfig.unpublished")
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(.bar)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - Publish Bar

    /// Fixed at the bottom, enabled only with something to publish.
    /// `saveTemplate()` tracks the tap itself, so this is a plain `Button`.
    private func buildPublishBar() -> some View {
        let isSaving = viewModel.uiState.isSaving
        return StackActionBar(isBusy: isSaving) {
            Button {
                Task { await viewModel.saveTemplate() }
            } label: {
                StackActionButtonLabel(
                    title: String(localized: "Publish"),
                    icon: "arrow.up.circle.fill",
                    color: .accentColor,
                    style: viewModel.uiState.canPublish ? .filled : .disabled
                )
                // While publishing, the bar's spinner takes the title's place.
                .opacity(isSaving ? 0 : 1)
                .background(isSaving ? StackActionButtonLabel.disabledFill : .clear, in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(StackActionButtonStyle())
            .disabled(!viewModel.uiState.canPublish)
            .accessibilityIdentifier("remoteConfig.publish")
        }
    }

    // MARK: - Conditions and History Rows

    private func buildNavigationSection() -> some View {
        Section {
            StackNavigationLink {
                RemoteConfigConditionsView(
                    conditions: $viewModel.uiState.conditions,
                    toastMessage: $viewModel.uiState.toastMessage,
                    onCreate: { await viewModel.createCondition($0) },
                    onSaveEdit: { await viewModel.saveConditionEdit(originalName: $0, condition: $1) },
                    fetchApps: { try await viewModel.loadProjectApps() },
                    onDelete: { viewModel.deleteCondition(at: $0) },
                    onMove: { viewModel.moveCondition(from: $0, to: $1) },
                    onDuplicate: { viewModel.duplicateCondition($0) }
                )
            } label: {
                StackRowLabel(
                    icon: "line.3.horizontal.decrease.circle.fill",
                    iconColor: .indigo,
                    title: String(localized: "Conditions"),
                    subtitle: viewModel.uiState.conditions.isEmpty
                        ? String(localized: "No conditions")
                        : String(localized: "\(viewModel.uiState.conditions.count) conditions")
                )
            }

            // Pushed on top: the unpublished edits stay here.
            StackNavigationLink {
                RemoteConfigHistoryViewFactory.build(project: viewModel.uiState.project, account: viewModel.uiState.account)
            } label: {
                StackRowLabel(
                    icon: "clock.arrow.circlepath",
                    iconColor: .teal,
                    title: RemoteConfigHistoryCopy.title,
                    subtitle: viewModel.uiState.version.flatMap(RemoteConfigVersionInfo.init).map(RemoteConfigHistoryCopy.entrySubtitle)
                )
            }
            .accessibilityIdentifier("remoteConfig.history")
        }
    }

    // MARK: - Parameters Section

    @ViewBuilder
    private func buildParametersSection() -> some View {
        Section {
            if viewModel.uiState.filteredParameters.isEmpty {
                if !viewModel.uiState.searchQuery.isEmpty {
                    Text(String(localized: "No results for \"\(viewModel.uiState.searchQuery)\""))
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                } else {
                    Text(String(localized: "No parameters defined"))
                        .foregroundStyle(.secondary)
                        .font(.subheadline)
                }
            } else {
                ForEach(viewModel.uiState.filteredParameters) { item in
                    StackTrackedButton(.parameter, on: .remoteConfig) {
                        viewModel.uiState.selectedParameter = item
                    } label: {
                        buildParameterRow(item)
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { indexSet in
                    let names = indexSet.map { viewModel.uiState.filteredParameters[$0].name }
                    names.forEach { viewModel.deleteParameter($0) }
                }
            }
        } header: {
            HStack {
                Text("Parameters")
                Spacer()
                Text("\(viewModel.uiState.filteredParameters.count)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func buildParameterRow(_ item: RemoteConfigParameterItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.valueType.iconName)
                .font(.body)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(item.valueType.color)
                .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                buildParameterName(item)

                HStack(spacing: 4) {
                    Text(item.displayValue)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !item.conditionNames.isEmpty {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text("\(item.conditionNames.count) conditions")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }

                if let desc = item.parameter.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)

            Spacer()

            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }

    /// The name, with "Edited" beside it, or below when both don't fit.
    @ViewBuilder
    private func buildParameterName(_ item: RemoteConfigParameterItem) -> some View {
        let name = Text(item.name)
            .font(.body)
            .fontWeight(.medium)
        if viewModel.uiState.pendingChanges.editedParameters.contains(item.name) {
            let badge = StackCapsuleBadge(title: RemoteConfigCopy.edited, color: .orange)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    name.lineLimit(1)
                    badge
                }
                VStack(alignment: .leading, spacing: 2) {
                    name
                    badge
                }
            }
        } else {
            name
        }
    }

    // MARK: - Version Section

    @ViewBuilder
    private func buildVersionSection() -> some View {
        if let version = viewModel.uiState.version {
            Section {
                if let number = version.versionNumber {
                    HStack {
                        Label(String(localized: "Version"), systemImage: "clock.arrow.circlepath")
                        Spacer()
                        Text("#\(number)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let email = version.updateUser?.email {
                    HStack {
                        Label(String(localized: "Last Published By"), systemImage: "person.fill")
                        Spacer()
                        Text(email)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if let time = version.updateTime {
                    HStack {
                        Label(String(localized: "Published At"), systemImage: "calendar")
                        Spacer()
                        Text(time.formattedPublishDate)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Last Published Version")
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            StackTrackedButton(.add, on: .remoteConfig) {
                viewModel.uiState.showCreateParameter = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel(String(localized: "New Parameter"))
            .disabled(!viewModel.uiState.canEdit)
        }
    }
}

// MARK: - Conditions Screen

struct RemoteConfigConditionsView: View {

    @Binding var conditions: [RemoteConfigCondition]
    @Binding var toastMessage: ToastMessage?

    /// Publishes a new condition right away (rule builder), `true` once saved.
    let onCreate: (RemoteConfigCondition) async -> Bool
    /// Publishes the edit of the condition named by the first argument right away.
    let onSaveEdit: (String, RemoteConfigCondition) async -> Bool
    /// The project's apps, for the "App" rule.
    let fetchApps: () async throws -> [FirebaseAppModel]
    let onDelete: (Int) -> Void
    let onMove: (IndexSet, Int) -> Void
    let onDuplicate: (RemoteConfigCondition) -> Void

    @State private var editorSheet: RemoteConfigConditionEditorSheet?

    var body: some View {
        List {
            if conditions.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "No Conditions"), systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Add a condition to target specific users or environments.")
                }
            } else {
                ForEach(Array(conditions.enumerated()), id: \.element.id) { index, condition in
                    buildConditionRow(condition, index: index)
                }
                .onMove(perform: onMove)
                .onDelete { indexSet in
                    indexSet.sorted(by: >).forEach { onDelete($0) }
                }
            }
        }
        .navigationTitle(String(localized: "Conditions"))
        .trackScreen(.remoteConfigConditions)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                StackTrackedButton(.add, on: .remoteConfigConditions) {
                    editorSheet = .create
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(String(localized: "New Condition"))
            }
            ToolbarItem(placement: .topBarLeading) {
                EditButton()
            }
        }
        .toast(message: $toastMessage)
        .sheet(item: $editorSheet) { sheet in
            RemoteConfigConditionEditorViewFactory.build(
                existingNames: Set(conditions.map(\.name)),
                editing: sheet.condition,
                toastMessage: $toastMessage,
                fetchApps: fetchApps,
                onSave: { condition in
                    if let original = sheet.condition {
                        return await onSaveEdit(original.name, condition)
                    }
                    return await onCreate(condition)
                },
                onClose: { editorSheet = nil }
            )
        }
    }

    private func buildConditionRow(_ condition: RemoteConfigCondition, index: Int) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(condition.tagColor.swiftUIColor)
                .frame(width: 10, height: 10)

            VStack(alignment: .leading, spacing: 2) {
                Text(condition.name)
                    .font(.body)
                    .fontWeight(.medium)

                if let expr = condition.expression, !expr.isEmpty {
                    Text(expr)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let desc = condition.description, !desc.isEmpty {
                    Text(desc)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture {
            editorSheet = .edit(condition)
        }
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            StackTrackedButton(.edit, on: .remoteConfigConditions) {
                editorSheet = .edit(condition)
            } label: {
                Label(String(localized: "Edit"), systemImage: "pencil")
            }

            StackTrackedButton(.duplicate, on: .remoteConfigConditions) {
                onDuplicate(condition)
            } label: {
                Label(String(localized: "Duplicate"), systemImage: "doc.on.doc")
            }

            Divider()

            StackTrackedButton(.delete, on: .remoteConfigConditions, role: .destructive) {
                onDelete(index)
            } label: {
                Label(String(localized: "Delete"), systemImage: "trash")
            }
        }
    }
}

// MARK: - Parameter Detail Sheet

struct RemoteConfigParameterDetailSheet: View {

    let item: RemoteConfigParameterItem
    let conditions: [RemoteConfigCondition]
    let onSave: (_ name: String, _ newName: String, RemoteConfigParameter) -> Void
    let onDelete: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var form: RemoteConfigParameterForm
    @State private var showDeleteAlert = false

    /// - existingNames: names of every parameter of the template.
    /// - onSave: the name when the sheet opened, the name to save (another one
    ///   for a rename) and the parameter.
    init(
        item: RemoteConfigParameterItem,
        conditions: [RemoteConfigCondition],
        existingNames: Set<String>,
        onSave: @escaping (_ name: String, _ newName: String, RemoteConfigParameter) -> Void,
        onDelete: @escaping (String) -> Void
    ) {
        self.item = item
        self.conditions = conditions
        self.onSave = onSave
        self.onDelete = onDelete
        _form = State(initialValue: RemoteConfigParameterForm(item: item, existingNames: existingNames))
    }

    var body: some View {
        NavigationStack {
            List {
                buildIdentitySection()
                buildDefaultValueSection()
                buildConditionalValuesSection()
                buildDangerSection()
            }
            .navigationTitle(item.name)
            .trackScreen(.remoteConfigParameterDetail)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .remoteConfigParameterDetail) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    StackTrackedButton(String(localized: "Save"), button: .save, on: .remoteConfigParameterDetail) { saveAndDismiss() }
                        .disabled(!form.isValid)
                }
            }
            .alert(String(localized: "Delete Parameter"), isPresented: $showDeleteAlert) {
                StackTrackedButton(String(localized: "Delete"), button: .confirmDelete, on: .remoteConfigParameterDetail, role: .destructive) {
                    onDelete(item.name)
                    dismiss()
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .remoteConfigParameterDetail, role: .cancel) {}
            } message: {
                Text("Are you sure you want to delete \"\(item.name)\"? This cannot be undone.")
            }
        }
    }

    private func buildIdentitySection() -> some View {
        Section {
            LabeledContent(String(localized: "Name")) {
                TextField(String(localized: "parameter_name"), text: $form.name)
                    .multilineTextAlignment(.trailing)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }

            LabeledContent(String(localized: "Description")) {
                TextField(String(localized: "Optional description"), text: $form.description)
                    .multilineTextAlignment(.trailing)
            }

            Picker(String(localized: "Data Type"), selection: $form.valueType) {
                ForEach(form.selectableTypes, id: \.self) { type in
                    Text(type.displayName).tag(type)
                }
            }
        } header: {
            Text("Identity")
        } footer: {
            if form.isNameTaken {
                Text(RemoteConfigCopy.parameterNameTaken)
                    .foregroundStyle(.red)
            }
        }
    }

    private func buildDefaultValueSection() -> some View {
        Section {
            if let managed = form.defaultValue.managedValue {
                StackManagedValueRow(title: managed.title)
            } else {
                Toggle(String(localized: "Use In-App Default"), isOn: $form.defaultValue.usesInAppDefault)

                if !form.defaultValue.usesInAppDefault {
                    LabeledContent(String(localized: "Default Value")) {
                        buildValueField(value: $form.defaultValue.text, type: form.valueType)
                    }
                }
            }
        } header: {
            Text("Default Value")
        } footer: {
            if form.defaultValue.usesInAppDefault {
                Text("The app's compiled-in default value will be used.")
            }
        }
    }

    private func buildConditionalValuesSection() -> some View {
        Section {
            ForEach($form.conditionalValues) { $entry in
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.conditionName)
                        .font(.subheadline)
                        .fontWeight(.medium)
                    if let managed = entry.field.managedValue {
                        StackManagedValueRow(title: managed.title)
                            .font(.callout)
                    } else {
                        Toggle(String(localized: "Use In-App Default"), isOn: $entry.field.usesInAppDefault)
                            .font(.callout)
                        if !entry.field.usesInAppDefault {
                            buildValueField(value: $entry.field.text, type: form.valueType)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .deleteDisabled(entry.field.managedValue != nil)
            }
            .onDelete { indexSet in
                form.removeConditionalValues(at: indexSet)
            }

            let available = form.availableConditions(conditions)

            if !available.isEmpty {
                Menu {
                    ForEach(available) { condition in
                        StackTrackedButton(condition.name, button: .add, on: .remoteConfigParameterDetail) {
                            form.addConditionalValue(for: condition.name)
                        }
                    }
                } label: {
                    Label(String(localized: "Add Condition Value"), systemImage: "plus.circle")
                }
            }
        } header: {
            Text("Condition Values")
        } footer: {
            Text("Condition values override the default when the condition is matched.")
        }
    }

    private func buildDangerSection() -> some View {
        Section {
            StackTrackedButton(.delete, on: .remoteConfigParameterDetail, role: .destructive) {
                showDeleteAlert = true
            } label: {
                Label(String(localized: "Delete Parameter"), systemImage: "trash")
                    .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func buildValueField(value: Binding<String>, type: RemoteConfigParameter.ValueType) -> some View {
        switch type {
        case .boolean:
            Picker("", selection: value) {
                Text("true").tag("true")
                Text("false").tag("false")
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 120)
        case .number:
            TextField("0", text: value)
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
        case .json:
            TextField("{}", text: value)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(.caption, design: .monospaced))
        case .string, .unknown:
            TextField(String(localized: "value"), text: value)
                .multilineTextAlignment(.trailing)
        }
    }

    private func saveAndDismiss() {
        guard form.isValid else { return }
        onSave(item.name, form.trimmedName, form.parameter)
        dismiss()
    }
}

// MARK: - Create Parameter Sheet

struct RemoteConfigCreateParameterSheet: View {

    let conditions: [RemoteConfigCondition]
    let existingNames: Set<String>
    let onCreate: (String, RemoteConfigParameter) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var description = ""
    @State private var valueType: RemoteConfigParameter.ValueType = .string
    @State private var defaultValue = ""
    @State private var useInAppDefault = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent(String(localized: "Name")) {
                        TextField(String(localized: "parameter_name"), text: $name)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    }

                    LabeledContent(String(localized: "Description")) {
                        TextField(String(localized: "Optional"), text: $description)
                            .multilineTextAlignment(.trailing)
                    }

                    Picker(String(localized: "Data Type"), selection: $valueType) {
                        ForEach(RemoteConfigParameter.ValueType.allCases, id: \.self) { type in
                            Text(type.displayName).tag(type)
                        }
                    }
                } header: {
                    Text("Parameter")
                }

                Section {
                    Toggle(String(localized: "Use In-App Default"), isOn: $useInAppDefault)

                    if !useInAppDefault {
                        LabeledContent(String(localized: "Default Value")) {
                            buildValueField()
                        }
                    }
                } header: {
                    Text("Default Value")
                }
            }
            .navigationTitle(String(localized: "New Parameter"))
            .trackScreen(.remoteConfigCreateParameter)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .remoteConfigCreateParameter) {
                        dismiss()
                        onCancel()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    StackTrackedButton(String(localized: "Create"), button: .create, on: .remoteConfigCreateParameter) { createAndClose() }
                        .disabled(!isValid)
                }
            }
        }
    }

    @ViewBuilder
    private func buildValueField() -> some View {
        switch valueType {
        case .boolean:
            Picker("", selection: $defaultValue) {
                Text("true").tag("true")
                Text("false").tag("false")
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 120)
        case .number:
            TextField("0", text: $defaultValue)
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
        case .json:
            TextField("{}", text: $defaultValue)
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(.caption, design: .monospaced))
        case .string, .unknown:
            TextField(String(localized: "value"), text: $defaultValue)
                .multilineTextAlignment(.trailing)
        }
    }

    private var isValid: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && !existingNames.contains(trimmed)
    }

    private func createAndClose() {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }

        let defaultVal: RemoteConfigParameterValue = useInAppDefault
            ? RemoteConfigParameterValue(useInAppDefault: true)
            : RemoteConfigParameterValue(value: defaultValue)

        let param = RemoteConfigParameter(
            defaultValue: defaultVal,
            description: description.isEmpty ? nil : description,
            valueType: valueType
        )

        onCreate(trimmedName, param)
    }
}

// MARK: - Condition editor sheet

/// What the conditions screen's builder sheet edits.
enum RemoteConfigConditionEditorSheet: Identifiable {
    case create
    case edit(RemoteConfigCondition)

    var id: String {
        switch self {
        case .create: return "create"
        case .edit(let condition): return "edit." + condition.name
        }
    }

    var condition: RemoteConfigCondition? {
        if case .edit(let condition) = self { return condition }
        return nil
    }
}

// MARK: - Extensions

extension RemoteConfigParameter.ValueType {
    var displayName: String {
        switch self {
        case .string: return "String"
        case .number: return "Number"
        case .boolean: return "Boolean"
        case .json: return "JSON"
        case .unknown(let raw): return raw
        }
    }

    var iconName: String {
        switch self {
        case .string: return "textformat"
        case .number: return "number"
        case .boolean: return "togglepower"
        case .json: return "curlybraces"
        case .unknown: return "questionmark"
        }
    }

    var color: Color {
        switch self {
        case .string: return .blue
        case .number: return .orange
        case .boolean: return .green
        case .json: return .purple
        case .unknown: return .gray
        }
    }
}

extension Optional where Wrapped == RemoteConfigCondition.TagColor {
    var swiftUIColor: Color {
        self?.swiftUIColor ?? .gray
    }
}

extension RemoteConfigCondition.TagColor {
    var swiftUIColor: Color {
        switch self {
        case .unspecified, .unknown: return .gray
        case .blue: return .blue
        case .brown: return .brown
        case .cyan: return .cyan
        case .deepOrange: return Color(red: 1, green: 0.34, blue: 0.13)
        case .green: return .green
        case .indigo: return .indigo
        case .lime: return Color(red: 0.80, green: 0.96, blue: 0.28)
        case .orange: return .orange
        case .pink: return .pink
        case .purple: return .purple
        case .teal: return .teal
        }
    }

    var displayName: String {
        switch self {
        case .unspecified: return String(localized: "Default")
        case .blue: return String(localized: "Blue")
        case .brown: return String(localized: "Brown")
        case .cyan: return String(localized: "Cyan")
        case .deepOrange: return String(localized: "Deep Orange")
        case .green: return String(localized: "Green")
        case .indigo: return String(localized: "Indigo")
        case .lime: return String(localized: "Lime")
        case .orange: return String(localized: "Orange")
        case .pink: return String(localized: "Pink")
        case .purple: return String(localized: "Purple")
        case .teal: return String(localized: "Teal")
        case .unknown(let raw): return raw
        }
    }
}

extension String {
    var formattedPublishDate: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)

        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
            "yyyy-MM-dd'T'HH:mm:ssXXXXX",
            "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'",
            "yyyy-MM-dd'T'HH:mm:ss'Z'"
        ]

        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: self) {
                let display = DateFormatter()
                display.locale = .app
                display.dateStyle = .medium
                display.timeStyle = .short
                return display.string(from: date)
            }
        }
        return self
    }
}

