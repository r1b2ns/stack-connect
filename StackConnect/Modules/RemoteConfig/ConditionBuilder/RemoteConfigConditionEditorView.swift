import SwiftUI
import APIProviderFirebase

// MARK: - Factory

/// "Define a new condition" / "Edit condition": a rule builder published as
/// soon as it's saved. Present it as a sheet.
@MainActor
struct RemoteConfigConditionEditorViewFactory {
    /// - Parameter editing: the condition to edit; `nil` to create one.
    static func build(
        existingNames: Set<String>,
        editing: RemoteConfigCondition?,
        toastMessage: Binding<ToastMessage?>,
        fetchApps: @escaping () async throws -> [FirebaseAppModel],
        onSave: @escaping (RemoteConfigCondition) async -> Bool,
        onClose: @escaping () -> Void
    ) -> some View {
        RemoteConfigConditionEditorEntry(
            existingNames: existingNames,
            editing: editing,
            toastMessage: toastMessage,
            fetchApps: fetchApps,
            onSave: onSave,
            onClose: onClose
        )
    }
}

// MARK: - Entry

private struct RemoteConfigConditionEditorEntry: View {
    @Binding var toastMessage: ToastMessage?
    let onClose: () -> Void

    @StateObject private var viewModel: RemoteConfigConditionEditorViewModel

    init(
        existingNames: Set<String>,
        editing: RemoteConfigCondition?,
        toastMessage: Binding<ToastMessage?>,
        fetchApps: @escaping () async throws -> [FirebaseAppModel],
        onSave: @escaping (RemoteConfigCondition) async -> Bool,
        onClose: @escaping () -> Void
    ) {
        _toastMessage = toastMessage
        self.onClose = onClose
        _viewModel = StateObject(wrappedValue: RemoteConfigConditionEditorViewModel(
            existingNames: existingNames,
            editing: editing,
            fetchApps: fetchApps,
            onSave: onSave
        ))
    }

    var body: some View {
        RemoteConfigConditionEditorView(viewModel: viewModel, onClose: onClose)
            .toast(message: $toastMessage)
    }
}

// MARK: - View

struct RemoteConfigConditionEditorView<ViewModel: RemoteConfigConditionEditorViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onClose: () -> Void

    private var screen: AnalyticsScreen {
        viewModel.uiState.isEditing ? .remoteConfigEditCondition : .remoteConfigAddCondition
    }

    var body: some View {
        NavigationStack {
            List {
                buildNameSection()
                buildColorSection()
                if viewModel.uiState.isManualExpression {
                    buildManualExpressionSection()
                } else {
                    buildRuleSections()
                    buildAddRuleSection()
                }
                buildExpressionPreviewSection()
                buildSaveSection()
            }
            .navigationTitle(viewModel.uiState.isEditing ? String(localized: "Edit condition") : String(localized: "New Condition"))
            .trackScreen(screen)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .interactiveDismissDisabled(viewModel.uiState.isSaving)
            .task { await viewModel.loadApps() }
        }
        .stackFormSheet()
    }

    // MARK: - Toolbar & save

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: screen) {
                onClose()
            }
            .disabled(viewModel.uiState.isSaving)
        }
    }

    /// The primary action, full width at the end of the form.
    private func buildSaveSection() -> some View {
        Section {
            StackTrackedButton(viewModel.uiState.isEditing ? .save : .create, on: screen) {
                Task {
                    if await viewModel.save() { onClose() }
                }
            } label: {
                if viewModel.uiState.isSaving {
                    ProgressView()
                        .tint(.white)
                } else {
                    Text(viewModel.uiState.isEditing ? String(localized: "Save") : String(localized: "Create condition"))
                }
            }
            .buttonStyle(StackBigButtonStyle())
            .disabled(!viewModel.uiState.canSave || viewModel.uiState.isSaving)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            Text("The condition is published to Firebase as soon as it is saved.")
        }
    }

    // MARK: - Name & color

    private func buildNameSection() -> some View {
        Section {
            TextField(String(localized: "Name"), text: $viewModel.uiState.name)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            TextField(String(localized: "Description (optional)"), text: $viewModel.uiState.conditionDescription, axis: .vertical)
                .lineLimit(1...4)
        } header: {
            Text("Condition")
        } footer: {
            if viewModel.uiState.isDuplicateName {
                Text("A condition with this name already exists")
                    .foregroundStyle(.red)
            } else if viewModel.uiState.isNameTooLong {
                Text("Use up to 100 characters")
                    .foregroundStyle(.red)
            } else if viewModel.uiState.isEditing {
                Text("Renaming also updates the parameters that use this condition.")
            }
        }
    }

    private func buildColorSection() -> some View {
        Section {
            StackColorMenuPicker(
                title: String(localized: "Color"),
                items: RemoteConfigCondition.TagColor.allCases.filter { $0 != .unspecified },
                selection: $viewModel.uiState.tagColor,
                color: { $0.swiftUIColor },
                name: { $0.displayName }
            )
        }
    }

    // MARK: - Rules

    @ViewBuilder
    private func buildRuleSections() -> some View {
        ForEach(Array(viewModel.uiState.rules.enumerated()), id: \.element.id) { index, rule in
            Section {
                buildRuleTypeRow(rule)
                buildRuleFields(index: index, rule: rule)
            } header: {
                if index == 0 {
                    Text("Applies if…")
                } else {
                    StackLogicConnector(title: String(localized: "and"))
                }
            }
        }
    }

    private func buildRuleTypeRow(_ rule: RemoteConfigConditionRule) -> some View {
        HStack {
            Menu {
                ForEach(RemoteConfigRuleType.allCases) { type in
                    Button {
                        viewModel.changeType(of: rule.id, to: type)
                    } label: {
                        Label(type.title, systemImage: type.iconName)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: rule.type.iconName)
                        .frame(width: 22)
                    Text(rule.type.title)
                        .fontWeight(.medium)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel(String(localized: "Rule type: \(rule.type.title)"))

            Spacer()

            if rule.isComplete {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .accessibilityLabel(String(localized: "Rule complete"))
            }

            StackTrackedButton(.remove, on: screen, role: .destructive) {
                withAnimation { viewModel.removeRule(id: rule.id) }
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Remove rule"))
        }
    }

    @ViewBuilder
    private func buildRuleFields(index: Int, rule: RemoteConfigConditionRule) -> some View {
        let binding = ruleBinding(index: index, id: rule.id)
        if rule.type.needsKey {
            TextField(rule.type == .userProperty ? String(localized: "User property name") : String(localized: "Custom signal key"),
                      text: binding.key)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        }
        if rule.type.operators.count > 1 {
            Picker(String(localized: "Operator"), selection: binding.op) {
                ForEach(rule.type.operators) { op in
                    Text(op.title(for: rule.type)).tag(op)
                }
            }
            .pickerStyle(.menu)
        } else if let only = rule.type.operators.first {
            LabeledContent(String(localized: "Operator"), value: only.title(for: rule.type))
        }
        buildValueInput(rule: rule, binding: binding)
    }

    @ViewBuilder
    private func buildValueInput(rule: RemoteConfigConditionRule, binding: Binding<RemoteConfigConditionRule>) -> some View {
        switch rule.input {
        case .text where rule.type == .app:
            buildAppInput(rule: rule, binding: binding)
        case .text:
            TextField(textPlaceholder(for: rule), text: binding.value)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .keyboardType(.numbersAndPunctuation)
        case .list:
            StackTokenField(values: binding.values, placeholder: listPlaceholder(for: rule.type))
        case .platform:
            Picker(String(localized: "Platform"), selection: binding.platform) {
                ForEach(RemoteConfigPlatform.allCases) { platform in
                    Text(verbatim: platform.title).tag(platform)
                }
            }
            .pickerStyle(.segmented)
        case .percent:
            buildPercentField(String(localized: "Percentile"), value: binding.percent)
            buildSeedField(binding)
        case .percentRange:
            buildPercentField(String(localized: "From"), value: binding.percentLower)
            buildPercentField(String(localized: "To"), value: binding.percentUpper)
            buildSeedField(binding)
        case .date:
            buildDateFields(rule: rule, binding: binding)
        }
    }

    // MARK: - App rule

    @ViewBuilder
    private func buildAppInput(rule: RemoteConfigConditionRule, binding: Binding<RemoteConfigConditionRule>) -> some View {
        let state = viewModel.uiState
        if state.usesAppPicker(rule) {
            StackNavigationLink {
                RemoteConfigAppPickerView(
                    apps: state.loadedApps,
                    selectedAppId: rule.value,
                    onSelect: { viewModel.selectApp($0, for: rule.id) },
                    onTypeManually: { viewModel.setManualAppId(true, for: rule.id) }
                )
            } label: {
                buildSelectedAppLabel(rule: rule)
            }
        } else {
            TextField(String(localized: "App ID (1:1234567890:ios:abc123)"), text: binding.value)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            switch state.apps {
            case .idle, .loading:
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Loading the project's apps…")
                        .foregroundStyle(.secondary)
                }
                .font(.footnote)
            case .failed:
                Label(String(localized: "Couldn't load the project's apps. Enter the app ID."), systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            case .loaded(let apps) where apps.isEmpty:
                Text("This project has no apps. Enter the app ID.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            case .loaded:
                Button(String(localized: "Choose from the project's apps")) {
                    viewModel.setManualAppId(false, for: rule.id)
                }
                .font(.footnote)
            }
        }
    }

    @ViewBuilder
    private func buildSelectedAppLabel(rule: RemoteConfigConditionRule) -> some View {
        if let app = viewModel.uiState.selectedApp(of: rule) {
            RemoteConfigAppRow(app: app)
        } else if let appId = RemoteConfigConditionRule.nonEmpty(rule.value) {
            // An app ID that isn't one of the project's apps (edited condition).
            LabeledContent(String(localized: "App ID"), value: appId)
        } else {
            Text("Select an app")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Other inputs

    private func buildPercentField(_ title: String, value: Binding<Double>) -> some View {
        LabeledContent(title) {
            HStack(spacing: 4) {
                TextField(title, value: value, format: .number.precision(.fractionLength(0...6)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                Text(verbatim: "%")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func buildSeedField(_ binding: Binding<RemoteConfigConditionRule>) -> some View {
        TextField(String(localized: "Seed (optional)"), text: binding.percentSeed)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
    }

    @ViewBuilder
    private func buildDateFields(rule: RemoteConfigConditionRule, binding: Binding<RemoteConfigConditionRule>) -> some View {
        // The picker shows (and edits) the wall-clock time of the rule's own
        // time zone, which is what the expression carries.
        DatePicker(String(localized: "Date"), selection: binding.date)
            .environment(\.timeZone, TimeZone(identifier: rule.timeZoneId) ?? .current)
        Picker(String(localized: "Time zone"), selection: binding.timeZoneId) {
            ForEach(Self.timeZoneIdentifiers(including: rule.timeZoneId), id: \.self) { identifier in
                Text(verbatim: identifier).tag(identifier)
            }
        }
        .pickerStyle(.navigationLink)
    }

    private static func timeZoneIdentifiers(including current: String) -> [String] {
        var identifiers = TimeZone.knownTimeZoneIdentifiers
        for extra in ["UTC", current] where !identifiers.contains(extra) {
            identifiers.insert(extra, at: 0)
        }
        return identifiers
    }

    /// A binding to the rule at `index`, safe if the rule was removed meanwhile.
    private func ruleBinding(index: Int, id: UUID) -> Binding<RemoteConfigConditionRule> {
        Binding {
            let rules = viewModel.uiState.rules
            return rules.indices.contains(index) && rules[index].id == id
                ? rules[index]
                : rules.first { $0.id == id } ?? RemoteConfigConditionRule(id: id)
        } set: { newValue in
            guard let current = viewModel.uiState.rules.firstIndex(where: { $0.id == id }) else { return }
            viewModel.uiState.rules[current] = newValue
        }
    }

    private func textPlaceholder(for rule: RemoteConfigConditionRule) -> String {
        switch rule.type {
        case .appVersion: return String(localized: "Version (2.6.0)")
        case .buildNumber: return String(localized: "Build (42)")
        default: return String(localized: "Number")
        }
    }

    private func listPlaceholder(for type: RemoteConfigRuleType) -> String {
        switch type {
        case .country: return String(localized: "Add a country code (us, br)")
        case .language: return String(localized: "Add a language (en-US, pt-BR)")
        case .userAudience: return String(localized: "Add an audience name")
        case .installationId: return String(localized: "Add an installation ID")
        default: return String(localized: "Add a value")
        }
    }

    private func buildAddRuleSection() -> some View {
        Section {
            StackTrackedButton(.addRule, on: screen) {
                withAnimation { viewModel.addRule() }
            } label: {
                Label(String(localized: "Add rule"), systemImage: "plus.circle.fill")
            }
        } footer: {
            if viewModel.uiState.rules.isEmpty {
                Text("Add at least one rule")
            } else {
                Text("All rules must apply (and).")
            }
        }
    }

    // MARK: - Expression

    private func buildManualExpressionSection() -> some View {
        Section {
            TextField("device.os == 'ios'", text: $viewModel.uiState.manualExpression, axis: .vertical)
                .font(.system(.callout, design: .monospaced))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .lineLimit(3...10)
        } header: {
            Text("Expression")
        } footer: {
            if viewModel.uiState.isUnparsedExpression {
                Text("This expression uses forms the rule builder doesn't support, so it is shown as text. Turning manual editing off starts the rules over.")
            }
        }
    }

    private func buildExpressionPreviewSection() -> some View {
        Section {
            if !viewModel.uiState.isManualExpression {
                Group {
                    if let expression = viewModel.uiState.expression {
                        Text(verbatim: expression)
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                    } else {
                        Text("Complete every rule to see the expression")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(.footnote, design: .monospaced))
            }
            Toggle(String(localized: "Edit expression manually"), isOn: Binding(
                get: { viewModel.uiState.isManualExpression },
                set: { viewModel.setManualExpression($0) }
            ))
        } header: {
            Text(viewModel.uiState.isManualExpression ? String(localized: "Advanced") : String(localized: "Expression"))
        }
    }
}

// MARK: - App picker

/// "Select an app": the project's apps with their platform, name and
/// bundle ID / package name, like the console's App rule.
private struct RemoteConfigAppPickerView: View {

    let apps: [FirebaseAppModel]
    let selectedAppId: String
    let onSelect: (FirebaseAppModel) -> Void
    let onTypeManually: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                ForEach(apps) { app in
                    Button {
                        onSelect(app)
                        dismiss()
                    } label: {
                        StackSelectableRow(
                            title: app.displayName,
                            subtitle: app.conditionSubtitle,
                            isSelected: app.appId == selectedAppId
                        ) {
                            StackIconTile(glyph: app.platform.glyph, color: app.platform.tintColor, size: 32)
                        }
                    }
                }
            }
            Section {
                Button(String(localized: "Enter an app ID manually")) {
                    onTypeManually()
                    dismiss()
                }
            }
        }
        .navigationTitle(String(localized: "Select an app"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The selected app in the App rule: platform tile, name, identifier.
private struct RemoteConfigAppRow: View {
    let app: FirebaseAppModel

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(glyph: app.platform.glyph, color: app.platform.tintColor, size: 28, font: .footnote)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.displayName)
                Text(verbatim: app.conditionSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension FirebaseAppModel {
    /// Bundle ID or package name; the app ID for a web app.
    var conditionSubtitle: String {
        bundleId ?? packageName ?? appId
    }
}

private extension FirebaseAppPlatform {
    /// The tile colors of the app list.
    var tintColor: Color {
        switch self {
        case .ios: return .blue
        case .android: return .green
        case .web: return .purple
        case .unknown: return .gray
        }
    }
}

// MARK: - Preview

#Preview {
    RemoteConfigConditionEditorViewFactory.build(
        existingNames: ["iOS users"],
        editing: nil,
        toastMessage: .constant(nil),
        fetchApps: {
            [FirebaseAppModel(id: "1:1:ios:a", displayName: "Stack Connect", appId: "1:1:ios:a", platform: .ios, bundleId: "com.example.stack")]
        },
        onSave: { _ in true },
        onClose: {}
    )
}
