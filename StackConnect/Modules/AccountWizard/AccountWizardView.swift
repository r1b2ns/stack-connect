import SwiftUI

// MARK: - Factory

@MainActor
struct AccountWizardViewFactory {
    /// The account wizard, to present full screen. `onClose` dismisses it
    /// (Cancel, or "View in List" / "OK" once done). `origin` is
    /// `.onboarding` when an onboarding connect step opens it: its done
    /// screen then offers only "OK".
    /// `source` is where it was opened from (`source` on its events); a
    /// wizard opened without one reports `onboarding` for that origin,
    /// `other` otherwise.
    /// `importFileURL`: a `.scexport` already picked elsewhere (the backup
    /// import found one): the import starts with it, asking its password.
    static func build(
        entry: AccountWizardEntry,
        origin: AccountWizardOrigin = .standard,
        source: AccountWizardSource? = nil,
        importFileURL: URL? = nil,
        onClose: @escaping () -> Void
    ) -> some View {
        AccountWizardEntryView(entry: entry, origin: origin, source: source, importFileURL: importFileURL, onClose: onClose)
    }
}

// MARK: - Entry

private struct AccountWizardEntryView: View {
    @StateObject private var coordinator: AccountWizardCoordinator
    @StateObject private var viewModel: AccountWizardViewModel
    private let importFileURL: URL?

    init(entry: AccountWizardEntry, origin: AccountWizardOrigin, source: AccountWizardSource?, importFileURL: URL?, onClose: @escaping () -> Void) {
        _coordinator = StateObject(wrappedValue: AccountWizardCoordinator(onClose: onClose))
        _viewModel = StateObject(wrappedValue: AccountWizardViewModel(entry: entry, origin: origin, source: source))
        self.importFileURL = importFileURL
    }

    var body: some View {
        AccountWizardView(viewModel: viewModel)
            .environmentObject(coordinator)
            .onAppear {
                if let importFileURL { viewModel.preselectImportFile(importFileURL) }
            }
            // The steps' `screen_view`s carry `source` and `provider` too.
            .environment(\.analytics, viewModel.wizardAnalytics)
    }
}

// MARK: - View

/// One wizard for every account type (plan `unified-accounts.md` §3): a
/// progress bar, the step's title and caption, the step, and its primary
/// button as a section of the step's form, so it scrolls with the content
/// (plan `account-connection-conversion.md` §2.3). On a selection step
/// (repositories, apps, projects, teams) the list can be long, so the button
/// is pinned to the bottom of the screen instead. Back and Cancel sit in the
/// navigation bar.
struct AccountWizardView<ViewModel: AccountWizardViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    /// Redraws the step captions when a flag changes (Remote Config, live).
    @ObservedObject private var featureFlagsStore = FeatureFlagsStore.shared
    @EnvironmentObject private var coordinator: AccountWizardCoordinator
    /// The key file picker (`.p8` / `.json`), shared by the fields, whose
    /// `StackKeyFileInput` holds the only `.fileImporter`, and the tutorial's
    /// "Import" step button below Continue.
    @State private var isKeyFileImporterPresented = false

    private var state: AccountWizardUiState { viewModel.uiState }

    var body: some View {
        NavigationStack {
            Group {
                if let result = state.result {
                    AccountWizardDoneView(
                        result: result,
                        origin: state.origin,
                        closeAction: state.doneCloseAction,
                        offersAddAnother: state.offersAddAnother,
                        onClose: { coordinator.close() },
                        onAddAnother: { viewModel.addAnotherAccount() }
                    )
                } else {
                    buildStep()
                }
            }
            .navigationTitle(AccountWizardCopy.headerTitle(for: state))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden()
            .toolbar { buildToolbar() }
        }
        // Half-typed credentials must not go away with a stray swipe.
        .interactiveDismissDisabled()
        .sheet(item: Binding(
            get: { viewModel.uiState.guide },
            set: { if $0 == nil { viewModel.dismissConnectionGuide() } }
        )) { guide in
            buildGuide(guide)
        }
        .sheet(isPresented: $coordinator.isShowingImportTutorial, onDismiss: {
            coordinator.importTutorialDidDismiss()
        }) {
            ImportTutorialView(onImportFile: { coordinator.chooseFileFromImportTutorial() })
        }
        .alert(
            AccountWizardCopy.rescueTitle,
            isPresented: Binding(
                get: { viewModel.uiState.isShowingCancelRescue },
                // SwiftUI may clear the binding before or after a button's
                // action runs. Deferred to a later main-actor turn, the
                // dismissal sees the answer already given (prompt closed,
                // nothing reported) and only a prompt closed without one
                // reports `rescue_dismissed`.
                set: { isPresented in
                    guard !isPresented else { return }
                    Task { viewModel.dismissCancelRescue() }
                }
            )
        ) {
            Button(AccountWizardCopy.rescueAccept) {
                viewModel.acceptCancelRescue()
            }
            .accessibilityIdentifier("accountWizard.rescue.useEmailAndPassword")
            Button(AccountWizardCopy.rescueCancelAnyway, role: .cancel) {
                viewModel.declineCancelRescue()
                coordinator.close()
            }
            .accessibilityIdentifier("accountWizard.rescue.cancelAnyway")
        } message: {
            Text(AccountWizardCopy.rescueMessage)
        }
        .onDisappear {
            Task { await viewModel.discard() }
        }
    }

    // MARK: - Step

    private func buildStep() -> some View {
        Form {
            buildHeaderSection()
            if let connection = keyFileConnection {
                // A key file: the button right after the fields, before the
                // long "how to generate" tutorial and How It Works.
                buildKeyFileCredentials(connection)
            } else if let apple = emailAndPasswordCredentials {
                // Email and password: same idea, the fields and Continue
                // above the fold, then the trust panel and How It Works.
                buildEmailAndPasswordCredentials(apple)
            } else if let codeHost = codeHostCredentials {
                // A personal access token: the fields and Continue, then
                // what the token needs and the host's token page.
                buildCodeHostCredentials(codeHost)
            } else {
                buildContent()
                buildErrorSection()
                if !pinsPrimaryButton {
                    buildPrimaryButtonSection()
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            AccountWizardProgressHeader(progress: state.progress, label: AccountWizardCopy.stepLabel(for: state), tint: tint)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if pinsPrimaryButton, viewModel.primaryTitle != nil {
                StackActionBar {
                    buildPrimaryButton()
                }
            }
        }
        .disabled(state.isWorking)
        .appleSignInLifecycle(state.method == .appleIdSignIn ? viewModel.appleSignIn : nil)
        // A new step is a new screen. The appear-driven modifiers must sit
        // *inside* `.id(state.step)`: the id recreates this subtree on every
        // step change, so their `onAppear` runs once per step shown (going
        // back counts again). Applied outside the id, they would belong to a
        // view whose identity never changes and fire for the first step only.
        .trackScreen(state.step.analyticsScreen)
        .onAppear {
            if state.step == .credentials { viewModel.credentialsStepDidAppear() }
        }
        // The method too: switching from an API key to email and password
        // stays on Credentials but is a new screen.
        .id(AccountWizardStepIdentity(step: state.step, method: state.method))
        .animation(.default, value: state.step)
    }

    private func buildHeaderSection() -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(AccountWizardCopy.title(for: state))
                    .font(.title2)
                    .fontWeight(.bold)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let caption = AccountWizardCopy.caption(for: state) {
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Clear of the row's rounded corners: the row still clips to
            // them, and with 4 pt a caption's last line could lose its first
            // letter's left edge and descender.
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch state.step {
        case .type:
            AccountWizardTypeStepView(config: state.config) { viewModel.chooseKind($0) }
        case .method:
            if let kind = state.kind {
                AccountWizardMethodStepView(kind: kind, selected: state.method) { viewModel.chooseMethod($0) }
            }
        case .credentials:
            buildCredentials()
        case .code:
            if let apple = viewModel.appleSignIn {
                AppleIdSignInSections(viewModel: apple, showsActionButtons: false)
            }
        case .items:
            buildItems()
        case .review:
            buildReview()
        }
    }

    // MARK: Credentials (one component per auth style)

    /// The key file engine of an API key or service account Credentials
    /// step, `nil` on any other step.
    private var keyFileConnection: ViewModel.Connection? {
        guard state.step == .credentials else { return nil }
        switch state.method {
        case .teamApiKey?, .individualApiKey?, .serviceAccount?:
            return viewModel.connection
        default:
            return nil
        }
    }

    /// API key / service account: [email and password switch], fields,
    /// error, Continue, tutorial, How It Works.
    @ViewBuilder
    private func buildKeyFileCredentials(_ connection: ViewModel.Connection) -> some View {
        if viewModel.canSwitchToEmailAndPassword {
            buildSwitchToEmailAndPasswordSection()
        }
        AccountWizardKeyFileCredentialsView(viewModel: connection, part: .fields, importerPresentation: $isKeyFileImporterPresented)
        buildErrorSection()
        buildPrimaryButtonSection()
        AccountWizardKeyFileCredentialsView(viewModel: connection, part: .tutorial, importerPresentation: $isKeyFileImporterPresented)
        if showsHowItWorks {
            AccountWizardHowItWorksSection { viewModel.showConnectionGuide() }
        }
    }

    /// The email and password engine on the wizard's Credentials step, `nil`
    /// on any other step. (`AppleIdSignInSections` follows the engine's own
    /// step: the help part shows only on its Apple ID form.)
    private var emailAndPasswordCredentials: ViewModel.AppleSignIn? {
        guard state.step == .credentials, state.method == .appleIdSignIn else { return nil }
        return viewModel.appleSignIn
    }

    /// Email and password: fields, "Save password on this device", the
    /// security-key note, error, Continue, then the trust panel ("How Your
    /// Password Is Used") and How It Works.
    @ViewBuilder
    private func buildEmailAndPasswordCredentials(_ apple: ViewModel.AppleSignIn) -> some View {
        AppleIdSignInSections(viewModel: apple, showsActionButtons: false, part: .form)
        buildErrorSection()
        buildPrimaryButtonSection()
        AppleIdSignInSections(viewModel: apple, showsActionButtons: false, part: .help)
        if showsHowItWorks {
            AccountWizardHowItWorksSection { viewModel.showConnectionGuide() }
        }
    }

    /// The code host engine on the wizard's Credentials step, `nil` on any
    /// other step.
    private var codeHostCredentials: ViewModel.CodeHost? {
        guard state.step == .credentials, state.method == .accessToken else { return nil }
        return viewModel.codeHost
    }

    /// Code host token: [host field], token, error, Continue, then the
    /// permissions it needs and the host's token page (not when replacing
    /// the token of an account: the help is the same, kept short).
    @ViewBuilder
    private func buildCodeHostCredentials(_ codeHost: ViewModel.CodeHost) -> some View {
        if let account = state.reconnectAccount {
            Section {
                StackAccountRow(account: account, showsChevron: false)
            } header: {
                Text("Account", comment: "Account wizard: the account being reconnected.")
            }
        }
        AccountWizardCodeHostCredentialsView(viewModel: codeHost)
        buildErrorSection()
        buildPrimaryButtonSection()
        AccountWizardCodeHostTokenHelpSection(viewModel: codeHost)
    }

    /// "No computer nearby? Use email and password" (flag `appleIdSignIn`
    /// ON, App Store Connect API key only).
    private func buildSwitchToEmailAndPasswordSection() -> some View {
        Section {
            Button {
                viewModel.switchToEmailAndPassword()
            } label: {
                StackListRow(
                    icon: AccountConnectionMethod.appleIdSignIn.systemImage,
                    iconColor: tint,
                    title: AccountWizardCopy.switchToEmailAndPasswordTitle
                )
            }
            .foregroundStyle(.primary)
            .accessibilityIdentifier("accountWizard.switchToEmailAndPassword")
        }
    }

    @ViewBuilder
    private func buildCredentials() -> some View {
        if showsHowItWorks {
            AccountWizardHowItWorksSection { viewModel.showConnectionGuide() }
        }

        switch state.method {
        case .teamApiKey?, .individualApiKey?, .serviceAccount?:
            // Laid out by `buildKeyFileCredentials(_:)` whenever its engine
            // exists; nothing to show without one.
            EmptyView()
        case .googleSignIn?:
            if let account = state.reconnectAccount {
                AccountWizardGoogleReconnectView(account: account)
            } else if let connection = viewModel.connection {
                AccountWizardGoogleSignInView(viewModel: connection)
            }
        case .appleIdSignIn?:
            if let apple = viewModel.appleSignIn {
                AppleIdSignInSections(viewModel: apple, showsActionButtons: false)
            }
        case .accessToken?:
            // Laid out by `buildCodeHostCredentials(_:)`.
            EmptyView()
        case .scexportFile?:
            AccountWizardImportCredentialsView(
                importFile: $viewModel.uiState.importFile,
                onPickFile: { coordinator.presentFileImporter() },
                onShowTutorial: { coordinator.presentImportTutorial() }
            )
            // The `.scexport` picker lives on the import's own Credentials
            // component, never on an ancestor of the step: SwiftUI only
            // presents the outermost `.fileImporter`, so one wrapping the
            // whole step silenced `StackKeyFileInput`'s "Import .p8 file" /
            // "Import .json file" (no picker at all).
            .fileImporter(
                isPresented: $coordinator.isShowingFileImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false,
                onCompletion: { result in
                    switch result {
                    case .success(let urls):
                        if let url = urls.first {
                            viewModel.selectImportFile(url)
                        } else {
                            viewModel.importFilePickerCancelled()
                        }
                    case .failure(let error):
                        Log.print.error("[AccountWizard] File picker error: \(error.localizedDescription)")
                        viewModel.importFilePickerFailed()
                    }
                },
                onCancellation: {
                    viewModel.importFilePickerCancelled()
                }
            )
        case nil:
            EmptyView()
        }
    }

    /// The credentials explainer of PR #109 (flag `accountConnectionGuide`):
    /// for the store kinds, not when reconnecting.
    private var showsHowItWorks: Bool {
        guard let provider = state.kind?.kind.provider else { return false }
        // Code hosts explain their token on the step itself.
        return state.isConnectionGuideEnabled && !state.entry.isReconnect && provider.category != .code
    }

    // MARK: Items

    @ViewBuilder
    private func buildItems() -> some View {
        switch state.method {
        case .appleIdSignIn?:
            if let apple = viewModel.appleSignIn {
                AppleIdSignInSections(viewModel: apple, showsActionButtons: false)
            }
        case .googleSignIn?:
            if let connection = viewModel.connection {
                AccountWizardGooglePickerView(viewModel: connection)
            }
        case .accessToken?:
            if let codeHost = viewModel.codeHost {
                AccountWizardCodeHostPickerView(viewModel: codeHost)
            }
        default:
            EmptyView()
        }
    }

    // MARK: Review

    @ViewBuilder
    private func buildReview() -> some View {
        if let kind = state.kind, let method = state.method {
            switch method {
            case .teamApiKey, .individualApiKey, .serviceAccount, .googleSignIn:
                if let connection = viewModel.connection {
                    AccountWizardConnectionReview(viewModel: connection, kind: kind, method: method)
                }
            case .appleIdSignIn:
                if let apple = viewModel.appleSignIn {
                    AccountWizardAppleReview(viewModel: apple, kind: kind)
                }
            case .scexportFile:
                AccountWizardImportReview(importFile: $viewModel.uiState.importFile)
            case .accessToken:
                if let codeHost = viewModel.codeHost {
                    AccountWizardCodeHostReview(viewModel: codeHost, kind: kind)
                }
            }
        }
    }

    // MARK: Error and primary button

    @ViewBuilder
    private func buildErrorSection() -> some View {
        if let error = state.errorMessage {
            AccountWizardErrorSection(message: error)
        }
    }

    /// The selection step (repositories, apps, projects, teams) pins its
    /// primary button to the bottom of the screen: the list may be long, and
    /// Continue must stay in reach while it scrolls. Every other step keeps
    /// the button right after its fields, in the form.
    private var pinsPrimaryButton: Bool {
        state.step == .items
    }

    /// The step's primary button (Continue, Verify, Connect Account, …) as
    /// the form's own section: full width, on a clear row.
    @ViewBuilder
    private func buildPrimaryButtonSection() -> some View {
        if viewModel.primaryTitle != nil {
            Section {
                buildPrimaryButton()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        }
    }

    /// The primary button itself, in a form section or the pinned bottom bar.
    @ViewBuilder
    private func buildPrimaryButton() -> some View {
        if let title = viewModel.primaryTitle {
            Button {
                Task { await viewModel.primaryAction() }
            } label: {
                HStack(spacing: 8) {
                    if isBusy {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(title)
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)
            .disabled(!viewModel.canContinue)
            // UI tests: the step's primary button, whatever its title.
            .accessibilityIdentifier("accountWizard.primaryButton")
        }
    }

    /// The wizard or the engine of the step is waiting on the network.
    private var isBusy: Bool {
        state.isWorking
            || viewModel.connection?.uiState.isBusy == true
            || viewModel.appleSignIn?.uiState.isWorking == true
            || viewModel.codeHost?.uiState.isBusy == true
    }

    private var tint: Color {
        state.tintProvider?.color ?? .accentColor
    }

    // MARK: Toolbar

    /// Leading: Back (when there is a step to go back to), then Cancel.
    /// Trailing: OK, the bottom primary button's twin.
    ///
    /// Cancel sits on the leading side: on iOS 26 a trailing Cancel was easy
    /// to mistake for the confirmation. When Back is also there, a fixed
    /// spacer keeps the two in separate glass capsules.
    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if viewModel.canGoBack {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    viewModel.goBack()
                } label: {
                    Label(String(localized: "Back"), systemImage: "chevron.backward")
                        .labelStyle(.titleAndIcon)
                }
            }
            if #available(iOS 26, *) {
                ToolbarSpacer(.fixed, placement: .topBarLeading)
            }
        }
        if !state.isFinished {
            // Not `.cancellationAction`: on iOS 26 that placement shares
            // Back's glass capsule.
            ToolbarItem(placement: .topBarLeading) {
                // Tracked by the ViewModel: the tap carries `has_input`
                // and `attempts`. On the API key Credentials step (flag
                // `appleIdSignIn` ON) the first Cancel offers email and
                // password instead of closing.
                Button(String(localized: "Cancel")) {
                    if viewModel.requestCancel() { coordinator.close() }
                }
            }
        }
        if viewModel.primaryTitle != nil, !state.isFinished {
            ToolbarItem(placement: .topBarTrailing) {
                buildToolbarOKButton()
            }
        }
    }

    /// OK: the same action, enabled state and busy state as the bottom
    /// primary button (`primaryAction()` tracks the tap, as it does there).
    private func buildToolbarOKButton() -> some View {
        Button {
            Task { await viewModel.primaryAction() }
        } label: {
            if isBusy {
                ProgressView()
            } else {
                Text(String(localized: "OK"))
                    .fontWeight(.semibold)
            }
        }
        .disabled(!viewModel.canContinue || isBusy)
        // UI tests: the toolbar twin of `accountWizard.primaryButton`.
        .accessibilityIdentifier("accountWizard.toolbarOK")
    }

    // MARK: Connection guide

    @ViewBuilder
    private func buildGuide(_ guide: AccountWizardGuide) -> some View {
        if let provider = state.provider {
            let methods = state.guideMethods
            let chosenMethod = state.guideChosenMethod
            switch guide {
            case .firstConnection:
                // Before the first connection: Skip / Continue go on to the
                // credentials; Cancel leaves the wizard, as it left Add Account.
                NavigationStack {
                    ConnectionGuideViewFactory.buildFirstConnection(
                        provider: provider,
                        methods: methods,
                        chosenMethod: chosenMethod,
                        showsNetworkAudit: state.isNetworkAuditEnabled,
                        onContinue: { viewModel.dismissConnectionGuide() },
                        onCancel: {
                            viewModel.dismissConnectionGuide()
                            coordinator.close()
                        }
                    )
                }
                .interactiveDismissDisabled()
            case .reopened:
                ConnectionGuideViewFactory.buildReopened(
                    provider: provider,
                    methods: methods,
                    chosenMethod: chosenMethod,
                    showsNetworkAudit: state.isNetworkAuditEnabled
                ) {
                    viewModel.dismissConnectionGuide()
                }
            }
        }
    }
}

// MARK: - Step identity

/// What makes a wizard screen new: its step, and its method (an API key's
/// Credentials switched to email and password's is another screen).
private struct AccountWizardStepIdentity: Hashable {
    let step: AccountWizardStep
    let method: AccountWizardMethod?
}

// MARK: - Progress header

/// The progress bar and "Step 2 of 4 · Credentials".
struct AccountWizardProgressHeader: View {
    let progress: Double
    let label: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: progress)
                .tint(tint)
                .accessibilityHidden(true)
            Text(label)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemGroupedBackground))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Error row

/// A failure inside a `Form`, as its own section.
struct AccountWizardErrorSection: View {
    let message: String

    var body: some View {
        Section {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Apple sign-in lifecycle

private extension View {
    @ViewBuilder
    func appleSignInLifecycle<AppleSignIn: AppleIdSignInViewModelProtocol>(_ viewModel: AppleSignIn?) -> some View {
        if let viewModel {
            modifier(AccountWizardAppleSignInLifecycle(viewModel: viewModel))
        } else {
            self
        }
    }
}
