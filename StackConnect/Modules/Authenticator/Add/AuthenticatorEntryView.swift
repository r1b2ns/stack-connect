import SwiftUI

// MARK: - Factory

@MainActor
struct AuthenticatorEntryViewFactory {

    /// The form inside the Add sheet's stack. `showsCancel` when it is the
    /// sheet's root (empty state's "Enter setup key").
    static func build(mode: AuthenticatorEntryMode, showsCancel: Bool, onFinish: @escaping () -> Void) -> some View {
        AuthenticatorEntryEntry(mode: mode, showsCancel: showsCancel, onFinish: onFinish)
    }

    /// Edit (detail screen): a sheet with its own stack.
    static func buildEditSheet(account: AuthenticatorAccount, onFinish: @escaping () -> Void) -> some View {
        NavigationStack {
            AuthenticatorEntryEntry(mode: .edit(account), showsCancel: true, onFinish: onFinish)
        }
    }
}

// MARK: - Entry

private struct AuthenticatorEntryEntry: View {
    @StateObject private var viewModel: AuthenticatorEntryViewModel
    let showsCancel: Bool
    let onFinish: () -> Void

    init(mode: AuthenticatorEntryMode, showsCancel: Bool, onFinish: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: AuthenticatorEntryViewModel(mode: mode))
        self.showsCancel = showsCancel
        self.onFinish = onFinish
    }

    var body: some View {
        AuthenticatorEntryView(viewModel: viewModel, showsCancel: showsCancel, onFinish: onFinish)
    }
}

// MARK: - View

struct AuthenticatorEntryView<ViewModel: AuthenticatorEntryViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let showsCancel: Bool
    let onFinish: () -> Void

    private var state: AuthenticatorEntryUiState { viewModel.uiState }

    var body: some View {
        Form {
            buildNameSection()
            if state.isManual {
                buildKeySection()
            }
            buildLinkSection()
            if !state.isEditing {
                buildAdvancedSection()
            }
        }
        .navigationTitle(state.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildToolbar() }
        .alert(
            String(localized: "Authenticator", comment: "Authenticator tab title and screen title."),
            isPresented: Binding(
                get: { viewModel.uiState.errorMessage != nil },
                set: { if !$0 { viewModel.uiState.errorMessage = nil } }
            ),
            presenting: viewModel.uiState.errorMessage
        ) { _ in
            Button(String(localized: "OK")) {}
        } message: { message in
            Text(message)
        }
        .task { await viewModel.load() }
        .trackScreen(.authenticatorEntry)
    }

    // MARK: - Sections

    private func buildNameSection() -> some View {
        Section {
            buildLabeledField(String(localized: "Service", comment: "Authenticator form: the service a code signs in to (e.g. GitHub).")) {
                TextField(
                    String(localized: "Service", comment: "Authenticator form: the service a code signs in to (e.g. GitHub)."),
                    text: $viewModel.uiState.issuer,
                    prompt: Text(String(localized: "e.g. GitHub", comment: "Authenticator form: placeholder of the Service field."))
                )
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .accessibilityIdentifier("authenticator.entry.service")
            }

            buildLabeledField(String(localized: "Account", comment: "Authenticator form: the login at the service (e-mail or user name).")) {
                TextField(
                    String(localized: "Account", comment: "Authenticator form: the login at the service (e-mail or user name)."),
                    text: $viewModel.uiState.accountName,
                    prompt: Text(String(localized: "e-mail or user name", comment: "Authenticator form: placeholder of the Account field."))
                )
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("authenticator.entry.account")
            }
        }
    }

    private func buildKeySection() -> some View {
        Section {
            buildLabeledField(String(localized: "Key", comment: "A label for a key: a key-value pair's key, or the Authenticator form's setup key field.")) {
                TextField(
                    String(localized: "Setup Key", comment: "Authenticator form: the Base32 setup key field."),
                    text: $viewModel.uiState.secretKey,
                    prompt: Text(String(localized: "Setup key", comment: "Authenticator form: placeholder of the setup key field.")),
                    axis: .vertical
                )
                .font(.body.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("authenticator.entry.key")
            }
        } footer: {
            if let message = state.keyMessage {
                Text(message)
                    .foregroundStyle(.red)
            } else {
                Text(String(localized: "The key the service shows next to its QR code. Spaces are ignored.", comment: "Authenticator form: footer of the setup key field."))
            }
        }
    }

    private func buildLinkSection() -> some View {
        Section {
            Picker(selection: $viewModel.uiState.linkedAccountId) {
                Text(String(localized: "None", comment: "Authenticator form: no linked account.")).tag(String?.none)
                ForEach(state.linkableAccounts) { account in
                    Text("\(account.name) · \(account.providerType.displayName)").tag(String?.some(account.id))
                }
            } label: {
                Text(String(localized: "Link to an Account", comment: "Authenticator form: picker linking a code to a connected account."))
            }
        } footer: {
            Text(String(localized: "Optional. Shows which connected account this code signs in to.", comment: "Authenticator form: footer of the link picker."))
        }
    }

    @ViewBuilder
    private func buildAdvancedSection() -> some View {
        Section {
            LabeledContent(
                String(localized: "Type", comment: "Authenticator: the kind of one-time password."),
                value: String(localized: "Time-based (TOTP)", comment: "Authenticator: TOTP type name.")
            )
            if state.isManual {
                Picker(String(localized: "Algorithm", comment: "Authenticator: HMAC algorithm."), selection: $viewModel.uiState.algorithm) {
                    ForEach(OTPAlgorithm.allCases, id: \.self) { algorithm in
                        Text(algorithm.displayName).tag(algorithm)
                    }
                }
                Picker(String(localized: "Digits", comment: "Authenticator: number of digits of a code."), selection: $viewModel.uiState.digits) {
                    ForEach(TOTPGenerator.supportedDigits, id: \.self) { digits in
                        Text("\(digits)").tag(digits)
                    }
                }
                Picker(String(localized: "Period", comment: "Authenticator: how long a code lasts."), selection: $viewModel.uiState.period) {
                    ForEach(TOTPGenerator.supportedPeriods, id: \.self) { period in
                        Text(String(localized: "\(Int(period)) seconds", comment: "Authenticator: a code period, e.g. 30 seconds.")).tag(period)
                    }
                }
            } else {
                LabeledContent(String(localized: "Algorithm", comment: "Authenticator: HMAC algorithm."), value: state.algorithm.displayName)
                LabeledContent(String(localized: "Digits", comment: "Authenticator: number of digits of a code."), value: "\(state.digits)")
                LabeledContent(String(localized: "Period", comment: "Authenticator: how long a code lasts."), value: String(localized: "\(Int(state.period)) seconds", comment: "Authenticator: a code period, e.g. 30 seconds."))
            }
        } header: {
            Text(String(localized: "Advanced", comment: "Authenticator form: section with algorithm, digits and period."))
        } footer: {
            if state.isManual {
                Text(String(localized: "Leave these as they are unless the service says otherwise. Counter-based (HOTP) codes aren't supported yet.", comment: "Authenticator form: footer of the Advanced section."))
            }
        }
    }

    /// A form row in the iOS Settings style: the label on the leading edge,
    /// the field filling the rest of the row (its placeholder stays a hint).
    ///
    /// Top-aligned, not `.firstTextBaseline`: a `TextField(axis: .vertical)`
    /// doesn't report a usable first baseline, so baseline alignment pushed
    /// the setup key field onto a second line below its label. Label and
    /// field share the body text size, so their tops line their text up, and
    /// a wrapping key grows downwards with its first line beside the label.
    private func buildLabeledField<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // The field carries the same name as its accessibility label.
            Text(label)
                .frame(minWidth: 72, alignment: .leading)
                .accessibilityHidden(true)
            field()
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if showsCancel {
            ToolbarItem(placement: .cancellationAction) {
                Button(String(localized: "Cancel"), action: onFinish)
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button(String(localized: "Save")) {
                Task {
                    if await viewModel.save() {
                        onFinish()
                    }
                }
            }
            .disabled(!state.canSave)
            .accessibilityIdentifier("authenticator.entry.save")
        }
    }
}
