import SwiftUI

// Building blocks shared by the compact Home (`HomeView`, a List) and the
// regular-width Dashboard (`RootDashboardView`, a grid), so both roots show the
// same banners, alerts and share sheet from the same `HomeViewModel`.

// MARK: - Banners

/// Every banner of the first tab's root, in order: the "reconnecting" tip,
/// the sync card, "sign in again", the pending agreements and the tip card.
/// One view per banner (each is its own row in a List, its own item in a
/// VStack). Shared by the Apps Home, Today and the iPad Dashboard.
struct HomeBanners<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    /// The tip card's tap: the View opens the tip jar.
    let onOpenTipJar: () -> Void

    var body: some View {
        HomeReconnectingTip(appleIds: viewModel.uiState.reconnectingAppleIds)
        HomeSyncBanner(syncState: viewModel.uiState.syncState)
        HomeSignInAgainBanner(viewModel: viewModel)
        HomeAgreementsBanners(viewModel: viewModel)
        HomeTipCard(viewModel: viewModel, onOpen: onOpenTipJar)
    }
}

// MARK: - Sync Banner

/// The card at the top of the Home (and Today / the iPad Dashboard) while a
/// sync runs: the conveyor belt animation, "Syncing N account(s)…" and a bar
/// of the accounts done so far (`SyncState.runProgress`). Gone once the sync
/// ends. Read by VoiceOver as the title with "x of y" as its value.
struct HomeSyncBanner: View {

    let syncState: SyncState
    /// The belt's tiles: the user's cached app icons, else project symbols.
    var beltItemsProvider: any HomeSyncBeltItemsProviding = HomeSyncBeltItemsProvider()

    /// Kept between syncs, so the next card starts with the last tiles.
    @State private var beltItems = HomeSyncBeltItemSelector.placeholderItems

    var body: some View {
        if syncState.isSyncing {
            VStack(alignment: .leading, spacing: 10) {
                StackSyncBeltAnimation(items: beltItems)
                    .task { beltItems = await beltItemsProvider.beltItems() }

                Text(HomeSyncCopy.title(for: syncState))
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)

                StackProgressBar(value: syncState.runProgress)
            }
            .padding(14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.gray.opacity(0.2), lineWidth: 1)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HomeSyncCopy.title(for: syncState))
            .accessibilityValue(HomeSyncCopy.progressValue(for: syncState) ?? "")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("home.syncCard")
            // In the Home List: the card is the row (no row background).
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
        }
    }
}

/// The copy of the Home sync card.
enum HomeSyncCopy {

    /// "Syncing N account(s)…" with every account of the run, or "Syncing…"
    /// before the run has loaded them.
    static func title(for state: SyncState) -> String {
        let count = state.runAccountCount
        guard count > 0 else { return String(localized: "Syncing…") }
        return String(localized: "Syncing \(count) account(s)…")
    }

    /// "x of y" (accounts done of the run's), `nil` before the run has
    /// loaded its accounts.
    static func progressValue(for state: SyncState) -> String? {
        guard state.runAccountCount > 0 else { return nil }
        let done = min(state.runCompletedAccountCount, state.runAccountCount)
        return String(localized: "\(done) of \(state.runAccountCount)")
    }
}

// MARK: - Reconnecting Tip

/// "Reconnecting Apple ID …": shown for as long as an automatic Apple ID
/// sign-in runs (`uiState.reconnectingAppleIds`), apart from the sync line
/// so both can show at once and still read differently.
struct HomeReconnectingTip: View {

    let appleIds: [String]

    var body: some View {
        if let text = HomeReconnectingCopy.text(for: appleIds) {
            StackActivityTip(systemImage: "person.badge.key.fill", tint: .blue, text: text)
        }
    }
}

/// The copy of the Home "reconnecting" tip.
enum HomeReconnectingCopy {

    /// `nil` when no Apple ID reconnects.
    static func text(for appleIds: [String]) -> String? {
        switch appleIds.count {
        case 0:
            return nil
        case 1:
            let appleId = appleIds[0]
            return String(localized: "Reconnecting Apple ID \(appleId)…",
                          comment: "Home tip while the app signs in again on its own, with the saved password, to an expired Apple ID. The placeholder is the Apple ID (an e-mail).")
        default:
            return String(localized: "Reconnecting \(appleIds.count) Apple IDs…",
                          comment: "Home tip while the app signs in again on its own, with the saved passwords, to several expired Apple IDs at once (always 2 or more).")
        }
    }
}

// MARK: - Pending Agreements Banners

struct HomeAgreementsBanners<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        ForEach(viewModel.uiState.pendingAgreementsAccounts, id: \.id) { account in
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(localized: "Action Required: App Store Connect Agreements"))
                            .font(.subheadline)
                            .fontWeight(.semibold)

                        Text("Apple reported pending or updated agreements for \"\(account.name)\". Some data may be unavailable until you review and accept them.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    Button {
                        viewModel.dismissPendingAgreements(accountId: account.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: "Dismiss"))
                }

                HStack(spacing: 16) {
                    Link(destination: AppStoreConnectLinks.agreements) {
                        Text(String(localized: "Review Agreements"))
                            .font(.footnote)
                            .fontWeight(.semibold)
                    }
                    .trackOpenURL(.reviewAgreements, on: .home)

                    buildShareButton(for: account)
                }
            }
            .padding(.vertical, 8)
            .listRowSeparator(.hidden)
        }
    }

    /// Asks the ViewModel to look up the Account Holder and prepare the share
    /// payload; the share sheet itself is presented by `homePresentations` once
    /// `uiState.agreementShare` is set. Shows a spinner and stays disabled while
    /// that account's lookup is in flight.
    private func buildShareButton(for account: AccountModel) -> some View {
        let isPreparing = viewModel.uiState.preparingAgreementShareAccountIds.contains(account.id)
        return Button {
            Task { await viewModel.prepareAgreementShare(accountId: account.id) }
        } label: {
            ZStack {
                // Keeps the label's size stable while swapping icon and spinner.
                Image(systemName: "square.and.arrow.up")
                    .font(.footnote.weight(.semibold))
                    .opacity(isPreparing ? 0 : 1)

                if isPreparing {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(isPreparing)
        .accessibilityLabel(String(
            localized: "Share with Account Holder",
            comment: "Accessibility label of the Home agreements banner button that shares a request with the team's Account Holder."
        ))
        .accessibilityHint(String(
            localized: "Opens the share sheet with a message asking the team's Account Holder to accept the pending agreements.",
            comment: "Accessibility hint of the Home agreements banner button that shares a request with the team's Account Holder."
        ))
    }
}

// MARK: - Sign In Again Banner

/// "N accounts need you to sign in again": the accounts whose Apple ID session
/// or Google login expired (`uiState.expiredSignIns`). With one expired
/// sign-in its button starts that sign-in right away; with several it opens
/// the list (`HomeSignInAgainListView`). The close button hides it until the
/// next launch (rules in `HomeViewModel.dismissedSignInAccountIds`).
///
/// One Apple ID whose automatic sign-in waits for the code Apple sent
/// (`uiState.awaitingCodeSignIns`) asks for that code instead: "Confirm your
/// Apple account", and "Enter Code" opens the sign-in at the code step.
struct HomeSignInAgainBanner<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: HomeUiState { viewModel.uiState }

    var body: some View {
        if state.showSignInAgainBanner, !state.expiredSignIns.isEmpty {
            StackBannerCard(
                systemImage: "person.crop.circle.badge.exclamationmark",
                tint: .orange,
                title: title,
                message: message,
                onDismiss: { viewModel.dismissSignInAgainBanner() }
            ) {
                buildActionButton()
            }
        }
    }

    private var single: ExpiredSignIn? {
        state.expiredSignIns.count == 1 ? state.expiredSignIns.first : nil
    }

    /// Where the code of the single expired sign-in went, when its automatic
    /// sign-in waits for it.
    private var awaitingCode: AppleSessionCodeDestination? {
        single.flatMap { state.awaitingCodeSignIns[$0.id] }
    }

    private var title: String {
        if awaitingCode != nil {
            return HomeSignInAgainCopy.awaitingCodeTitle
        }
        let count = state.expiredAccountCount
        if count == 1, let name = state.expiredSignIns.first?.accounts.first?.name {
            return String(localized: "\"\(name)\" needs you to sign in again",
                          comment: "Home banner title when one account's sign-in (Apple ID or Google) expired. The placeholder is the account name.")
        }
        return String(localized: "\(count) accounts need you to sign in again",
                      comment: "Home banner title when several accounts' sign-ins (Apple ID or Google) expired.")
    }

    private var message: String {
        guard let single else {
            return String(localized: "\(state.expiredSignIns.count) sign-ins expired or were revoked. Choose one to sign in again.",
                          comment: "Home sign-in-again banner body when several personal sign-ins (Apple IDs, Google accounts) expired.")
        }
        if let feedback = state.signInAgainFeedback[single.id] {
            return feedback
        }
        if let awaitingCode {
            return HomeSignInAgainCopy.awaitingCodeMessage(awaitingCode)
        }
        if let login = single.login {
            return String(localized: "The sign-in for \(login) expired or was revoked. Sign in again to keep syncing.",
                          comment: "Home sign-in-again banner body. The placeholder is the Apple ID or the Google account's e-mail.")
        }
        return String(localized: "The sign-in expired or was revoked. Sign in again to keep syncing.",
                      comment: "Home sign-in-again banner body when the Google account's e-mail is unknown.")
    }

    private func buildActionButton() -> some View {
        let isWorking = single.map { state.workingSignInIds.contains($0.id) } ?? false
        return Button {
            Task { await viewModel.startSignInAgain() }
        } label: {
            HStack(spacing: 6) {
                Text(awaitingCode == nil ? String(localized: "Sign In Again") : HomeSignInAgainCopy.enterCode)
                    .font(.footnote)
                    .fontWeight(.semibold)
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                }
            }
        }
        .buttonStyle(.borderless)
        .tint(.orange)
        .disabled(isWorking)
        .accessibilityHint(single == nil
            ? String(localized: "Shows the accounts to sign in again.", comment: "Accessibility hint of the Home sign-in-again banner button with several expired sign-ins.")
            : String(localized: "Opens the sign-in for this account.", comment: "Accessibility hint of the Home sign-in-again banner button with one expired sign-in."))
    }
}

// MARK: - Sign In Again Sheet

/// What the "sign in again" banner opens: the Apple ID sign-in for one Apple
/// ID, or the list of expired sign-ins (each row signs in again; an Apple ID
/// pushes its sign-in inside the sheet).
struct HomeSignInAgainSheetView<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let sheet: HomeSignInAgainSheet

    var body: some View {
        NavigationStack {
            switch sheet {
            case .apple(let appleId):
                buildAppleSignIn(appleId: appleId)
                    .toolbar { buildCloseButton() }
            case .choose:
                buildList()
                    .stackNavigationDestination(isPresented: Binding(
                        get: { viewModel.uiState.appleSignInAgainId != nil },
                        set: { if !$0 { viewModel.uiState.appleSignInAgainId = nil } }
                    )) {
                        if let appleId = viewModel.uiState.appleSignInAgainId {
                            buildAppleSignIn(appleId: appleId)
                        }
                    }
            }
        }
    }

    private func buildAppleSignIn(appleId: String) -> some View {
        AppleIdSignInViewFactory.build(mode: .signInAgain(appleId: appleId)) {
            viewModel.appleSignInAgainFinished()
        }
    }

    @ToolbarContentBuilder
    private func buildCloseButton() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            StackTrackedButton(.close, on: .home) {
                viewModel.closeSignInAgainSheet()
            } label: {
                Text(String(localized: "Close"))
            }
        }
    }

    private func buildList() -> some View {
        List {
            ForEach(viewModel.uiState.expiredSignIns) { signIn in
                buildRow(signIn)
            }
        }
        .navigationTitle(String(localized: "Sign In Again"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildCloseButton() }
    }

    private func buildRow(_ signIn: ExpiredSignIn) -> some View {
        let isWorking = viewModel.uiState.workingSignInIds.contains(signIn.id)
        return Section {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: signIn.systemImage)
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 4) {
                    Text(signIn.login ?? signIn.providerTitle)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                    Text(signIn.accounts.map(\.name).formatted(.list(type: .and).locale(.app)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if let feedback = viewModel.uiState.signInAgainFeedback[signIn.id] {
                        Text(feedback)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    } else if let awaitingCode = viewModel.uiState.awaitingCodeSignIns[signIn.id] {
                        Text(HomeSignInAgainCopy.awaitingCodeMessage(awaitingCode))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)

            Button {
                Task { await viewModel.signInAgain(signIn.id) }
            } label: {
                HStack {
                    Text(viewModel.uiState.awaitingCodeSignIns[signIn.id] == nil
                         ? String(localized: "Sign In Again")
                         : HomeSignInAgainCopy.enterCode)
                    Spacer()
                    if isWorking {
                        ProgressView()
                    }
                }
            }
            .disabled(isWorking)
        } header: {
            Text(signIn.providerTitle)
        }
    }
}

/// The copy of an Apple ID whose automatic sign-in waits for the code Apple
/// sent (banner and list).
enum HomeSignInAgainCopy {

    static var awaitingCodeTitle: String {
        String(localized: "Confirm your Apple account",
               comment: "Home banner title when the automatic Apple ID sign-in needs the two-factor code Apple just sent.")
    }

    static var enterCode: String {
        String(localized: "Enter Code",
               comment: "Home banner button that opens the Apple ID sign-in at the two-factor code step.")
    }

    static func awaitingCodeMessage(_ destination: AppleSessionCodeDestination) -> String {
        switch destination {
        case .trustedDevices:
            return String(localized: "Apple sent a code to your devices.",
                          comment: "Home banner body: the automatic Apple ID sign-in needs the code shown on the user's Apple devices.")
        case .phone:
            return String(localized: "Apple sent a code to your phone.",
                          comment: "Home banner body: the automatic Apple ID sign-in needs the code texted to the user's trusted phone.")
        case .notSent:
            return String(localized: "Apple needs a code to confirm it's you.",
                          comment: "Home banner body: the automatic Apple ID sign-in needs a two-factor code, not sent yet (the user picks a phone).")
        }
    }
}

private extension ExpiredSignIn {
    var providerTitle: String {
        switch provider {
        case .appleId: return String(localized: "Apple ID")
        case .google: return String(localized: "Google account")
        }
    }

    var systemImage: String {
        switch provider {
        case .appleId: return "apple.logo"
        case .google: return "person.crop.circle"
        }
    }
}

// MARK: - Tip Card

/// One-time "support the project" card (rules in `TipJarPromptService`).
/// Tapping it or its button calls `onOpen` (the View opens the tip jar); either
/// that or the close button retires it for good.
struct HomeTipCard<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onOpen: () -> Void

    var body: some View {
        if viewModel.uiState.showTipCard {
            StackBannerCard(
                systemImage: "heart.fill",
                tint: .pink,
                title: String(localized: "Enjoying StackConnect?"),
                message: String(localized: "It's free and open source. If it saves you time, consider leaving a tip.", comment: "Body of the Home card inviting the user to leave an optional tip."),
                onTap: { open() },
                onDismiss: { viewModel.dismissTipCard() }
            ) {
                Button {
                    open()
                } label: {
                    Text(String(localized: "tipCard.support", defaultValue: "Support", comment: "Button of the Home tip card that opens the tip jar (support the project, not customer support)."))
                        .font(.footnote)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderless)
                .tint(.pink)
                .accessibilityHint(String(localized: "Opens the tip jar.", comment: "Accessibility hint of the Home tip card button."))
            }
        }
    }

    private func open() {
        viewModel.openTipCard()
        onOpen()
    }
}

// MARK: - Widgets Empty State

/// Shown when a dashboard (the Home's or a project's) has no widgets;
/// tapping it opens Customize Widgets.
struct HomeWidgetsEmptyState: View {

    var message = String(localized: "Add widgets to keep an eye on your apps right from here.")
    var actionTitle = String(localized: "Add Widgets")
    var screen: AnalyticsScreen = .home
    let onCustomize: () -> Void

    var body: some View {
        StackTrackedButton(.customizeWidgets, on: screen) {
            onCustomize()
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text(String(localized: "No widgets yet"))
                    .font(.headline)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text(actionTitle)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.blue)
            }
            .frame(maxWidth: .infinity)
            .padding(24)
            .background(Color.gray.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.gray.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Presentations

extension View {
    /// The agreements share sheet, the sign-in-again sheet and the account
    /// expiration alerts of the Home.
    func homePresentations<ViewModel: HomeViewModelProtocol>(viewModel: ViewModel) -> some View {
        modifier(HomePresentationsModifier(viewModel: viewModel))
    }
}

extension View {
    /// The account wizard opened by the Home's no-accounts call to action
    /// (`HomeCoordinator.presentAddAccount(_:)`), full screen like on the
    /// accounts list.
    func homeAddAccountPresentation(coordinator: HomeCoordinator) -> some View {
        modifier(HomeAddAccountPresentationModifier(coordinator: coordinator))
    }
}

private struct HomeAddAccountPresentationModifier: ViewModifier {

    @ObservedObject var coordinator: HomeCoordinator

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $coordinator.addAccountEntry) { entry in
                AccountWizardViewFactory.build(entry: entry, source: .home) {
                    coordinator.dismissAddAccount()
                }
            }
    }
}

private struct HomePresentationsModifier<ViewModel: HomeViewModelProtocol>: ViewModifier {

    @ObservedObject var viewModel: ViewModel

    func body(content: Content) -> some View {
        content
            .stackShareSheet(item: $viewModel.uiState.agreementShare) { payload in
                payload.shareActivityItems
            }
            .toast(message: $viewModel.uiState.toastMessage)
            .sheet(item: Binding(
                get: { viewModel.uiState.signInAgainSheet },
                set: { if $0 == nil { viewModel.closeSignInAgainSheet() } }
            )) { sheet in
                HomeSignInAgainSheetView(viewModel: viewModel, sheet: sheet)
            }
            .alert(
                String(localized: "Account Expired"),
                isPresented: $viewModel.uiState.showExpiredAlert,
                presenting: viewModel.uiState.expiredAccount
            ) { account in
                StackTrackedButton(String(localized: "Re-import File"), button: .reimport, on: .home) {
                    DeepLinkRouter.shared.open(DeepLink.reimport(accountId: account.id).url)
                }
                StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .home, role: .cancel) {}
            } message: { account in
                Text("The account \"\(account.name)\" has expired. Re-import its file to keep using it, or it will stay locked.")
            }
            .alert(
                String(localized: "Account Expiring Soon"),
                isPresented: $viewModel.uiState.showExpiringSoonAlert,
                presenting: viewModel.uiState.expiringSoonAccount
            ) { account in
                StackTrackedButton(String(localized: "Re-import File"), button: .reimport, on: .home) {
                    DeepLinkRouter.shared.open(DeepLink.reimport(accountId: account.id).url)
                }
                StackTrackedButton(String(localized: "OK"), button: .ok, on: .home, role: .cancel) {}
            } message: { account in
                if let expirationDate = account.expirationDate {
                    Text("The account \"\(account.name)\" will expire on \(expirationDate.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .app))). Request a new file from the administrator before then.")
                } else {
                    Text("The account \"\(account.name)\" will expire soon. Request a new file from the administrator.")
                }
            }
    }
}
