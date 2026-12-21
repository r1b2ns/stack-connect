import Combine
import Foundation

// MARK: - Protocol

@MainActor
protocol AuthenticatorListViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorListUiState { get set }
    func load() async
    /// The row's copy button (and context menu): copies the current code (and
    /// reveals it when codes are hidden).
    func copyCode(of account: AuthenticatorAccount)
    /// Row tap: the code's detail, or `nil` in Edit mode or while locked.
    func detailRoute(forTapOn account: AuthenticatorAccount, isEditing: Bool) -> AuthenticatorRoute?
    /// Swipe / context menu Rename: opens the rename alert, prefilled.
    func requestRename(_ account: AuthenticatorAccount)
    func cancelRename()
    /// The rename alert's Save with its fields (read before the alert
    /// closes): `false` when Service is empty or saving failed.
    @discardableResult
    func confirmRename(_ draft: AuthenticatorRenameDraft) async -> Bool
    /// Swipe to delete: asks for confirmation first.
    func requestDelete(_ account: AuthenticatorAccount)
    /// The confirmation's Delete button.
    func delete(_ account: AuthenticatorAccount) async
    func cancelDelete()
    /// Drag to reorder inside a section (Edit mode).
    func move(in section: AuthenticatorListSection.Kind, from source: IndexSet, to destination: Int) async
    /// Codes were imported: the "N codes imported" toast.
    func didImport(count: Int)
    /// Whether the code of `account` is shown as dots at `date`.
    func isMasked(_ account: AuthenticatorAccount, at date: Date) -> Bool

    // MARK: Intro

    /// The first visit of the tab (once per install): presents the intro
    /// sheet. Run by the view's `.task` after `load()`, so the last page
    /// knows whether codes exist.
    func presentIntroIfNeeded()
    /// A page dot: moves to `page`.
    func showIntroPage(_ page: Int)
    /// The prominent button: "Continue" moves to the next page; on the last
    /// page "Add First Code" (no code yet) closes the sheet and opens Add,
    /// "Get Started" just closes it.
    func introPrimaryAction()
    /// "Skip": closes the sheet.
    func skipIntro()
    /// The sheet's binding was reset (swipe down).
    func closeIntro()
    /// The sheet is gone, however it was closed: marks the intro seen and
    /// says whether to open Add now.
    func introDidDismiss() -> AuthenticatorIntroOutcome
}

// MARK: - Intro state

/// The Authenticator intro sheet: four pages, each an animation, a title
/// and a message.
struct AuthenticatorIntroState: Equatable {
    static let pageCount = 4
    static let lastPage = pageCount - 1

    var isPresented = false
    /// The page on screen, `0..<pageCount`.
    var page = 0
    /// "Add First Code" closed the sheet: Add opens once it is gone.
    var startsAddCode = false

    var isLastPage: Bool { page >= Self.lastPage }
}

/// The prominent button of the intro sheet.
enum AuthenticatorIntroPrimaryButton: Equatable {
    /// Every page but the last: the next page.
    case `continue`
    /// The last page, no code yet: the Add flow.
    case addFirstCode
    /// The last page, codes exist: closes the sheet.
    case getStarted
}

/// What follows the intro sheet's dismissal.
enum AuthenticatorIntroOutcome: Equatable {
    case none
    /// "Add First Code": present the Add sheet (the toolbar's "Add Code").
    case addCode
}

// MARK: - UiState

struct AuthenticatorListSection: Identifiable, Equatable {
    enum Kind: String, Hashable {
        /// Codes linked to a connected StackConnect account.
        case linked
        /// Every other code.
        case other
        /// Everything in one section ("Group by linked account" off).
        case all

        var title: String? {
            switch self {
            case .linked: return String(localized: "Linked to your accounts", comment: "Authenticator list: section of codes linked to a connected account.")
            case .other:  return String(localized: "Other services", comment: "Authenticator list: section of codes not linked to an account.")
            case .all:    return nil
            }
        }
    }

    let kind: Kind
    let accounts: [AuthenticatorAccount]

    var id: Kind { kind }
}

/// The rename alert's fields (Service and Account) for one code.
struct AuthenticatorRenameDraft: Equatable {
    let account: AuthenticatorAccount
    var issuer: String
    var accountName: String

    init(account: AuthenticatorAccount) {
        self.account = account
        issuer = account.issuer
        accountName = account.accountName
    }

    /// Save needs a service name.
    var canSave: Bool { !AuthenticatorAccountRenaming.cleaned(issuer).isEmpty }
}

struct AuthenticatorListUiState {
    /// Every code, in list order.
    var accounts: [AuthenticatorAccount] = []
    /// `AccountModel.id` → name of the connected accounts (linked capsules).
    var linkedAccountNames: [String: String] = [:]
    var searchText = ""
    var groupsByLinkedAccount = true
    var hidesCodes = false
    /// The app lock is locked: its cover window hides every screen, and the
    /// codes stay masked underneath (nothing copied or revealed meanwhile).
    var isLocked = false
    var hasLoaded = false
    var toastMessage: ToastMessage?
    var pendingDeletion: AuthenticatorAccount?
    var pendingRename: AuthenticatorRenameDraft?
    var errorMessage: String?
    /// Codes revealed by a tap while "Hide codes until tapped" is on, until
    /// the code changes.
    var revealedUntil: [UUID: Date] = [:]
    /// The intro sheet shown on the first visit.
    var intro = AuthenticatorIntroState()

    /// The intro's prominent button: "Continue" before the last page, then
    /// "Add First Code" without any code, "Get Started" otherwise.
    var introPrimaryButton: AuthenticatorIntroPrimaryButton {
        guard intro.isLastPage else { return .continue }
        return accounts.isEmpty ? .addFirstCode : .getStarted
    }

    var isSearching: Bool { StackSearch.isActive(searchText) }

    /// The delete confirmation is asked for `account`: presented on its row
    /// only (on iOS 26 the dialog is a popover pointing at that row).
    func isConfirmingDelete(of account: AuthenticatorAccount) -> Bool {
        pendingDeletion?.id == account.id
    }

    /// The linked account name of `account`, when it is linked to an account
    /// that still exists.
    func linkedAccountName(of account: AuthenticatorAccount) -> String? {
        account.linkedAccountId.flatMap { linkedAccountNames[$0] }
    }

    var filteredAccounts: [AuthenticatorAccount] {
        StackSearch.filter(accounts, query: searchText) { account in
            [account.issuer, account.accountName, linkedAccountName(of: account)]
        }
    }

    /// The period of the list's single shared countdown: the one most visible
    /// codes use (a tie goes to the shorter period, so 30 s over 60 s), or
    /// `nil` when no code is visible. Every code with the same period changes
    /// at the same instant (the countdown comes from the clock), so one timer
    /// for all of them says the same as a ring on each row.
    var sharedCountdownPeriod: TimeInterval? {
        Self.sharedCountdownPeriod(for: filteredAccounts)
    }

    /// Whether `account`'s row draws its own countdown ring: only when its
    /// period differs from the shared countdown's.
    func showsOwnCountdown(_ account: AuthenticatorAccount) -> Bool {
        account.period != sharedCountdownPeriod
    }

    /// The most common period of `accounts`; ties go to the shorter period.
    static func sharedCountdownPeriod(for accounts: [AuthenticatorAccount]) -> TimeInterval? {
        let counts = Dictionary(accounts.map { ($0.period, 1) }, uniquingKeysWith: +)
        return counts.max { lhs, rhs in
            lhs.value != rhs.value ? lhs.value < rhs.value : lhs.key > rhs.key
        }?.key
    }

    /// The sections shown, empty ones left out.
    var sections: [AuthenticatorListSection] {
        let visible = filteredAccounts
        guard groupsByLinkedAccount else {
            return visible.isEmpty ? [] : [AuthenticatorListSection(kind: .all, accounts: visible)]
        }
        let linked = visible.filter { linkedAccountName(of: $0) != nil }
        let other = visible.filter { linkedAccountName(of: $0) == nil }
        return [
            AuthenticatorListSection(kind: .linked, accounts: linked),
            AuthenticatorListSection(kind: .other, accounts: other)
        ].filter { !$0.accounts.isEmpty }
    }
}

// MARK: - Implementation

@MainActor
final class AuthenticatorListViewModel: AuthenticatorListViewModelProtocol {

    @Published var uiState = AuthenticatorListUiState()

    private let store: AuthenticatorStoring
    private let preferences: AuthenticatorPreferences
    private let lock: AppLocking
    private let pasteboard: AuthenticatorPasteboardWriting
    private let linkableAccounts: AuthenticatorLinkableAccountsProviding
    private let now: () -> Date
    private let introStore: AuthenticatorIntroStoring
    /// The intro was considered for this list: later `.task` runs (coming
    /// back from a code's detail) don't present it again.
    private var didEvaluateIntro = false
    private var cancellables = Set<AnyCancellable>()

    init(
        store: AuthenticatorStoring = AuthenticatorStore.shared,
        preferences: AuthenticatorPreferences = AuthenticatorPreferences(),
        lock: AppLocking? = nil,
        pasteboard: AuthenticatorPasteboardWriting = SystemAuthenticatorPasteboard(),
        linkableAccounts: AuthenticatorLinkableAccountsProviding? = nil,
        notificationCenter: NotificationCenter = .default,
        introStore: AuthenticatorIntroStoring? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.preferences = preferences
        self.lock = lock ?? AppLockController.shared
        self.pasteboard = pasteboard
        self.linkableAccounts = linkableAccounts ?? StorageAuthenticatorLinkableAccounts()
        self.now = now
        self.introStore = introStore ?? AuthenticatorIntroStoreFactory.make()
        applyPreferences()

        self.lock.lockStatePublisher
            .sink { [weak self] locked in
                self?.uiState.isLocked = locked
                if locked { self?.uiState.revealedUntil = [:] }
            }
            .store(in: &cancellables)

        notificationCenter.publisher(for: .authenticatorAccountsDidChange)
            .merge(with: notificationCenter.publisher(for: .authenticatorPreferencesDidChange),
                   notificationCenter.publisher(for: .accountsDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.load() }
            }
            .store(in: &cancellables)
    }

    func load() async {
        applyPreferences()
        let store = store
        do {
            uiState.accounts = try await Task.detached { try store.loadAll() }.value
            uiState.errorMessage = nil
        } catch {
            Log.print.error("[Authenticator] Failed to load codes: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "Your codes couldn't be read from the Keychain.", comment: "Authenticator list: loading the codes failed.")
        }
        let accounts = await linkableAccounts.linkableAccounts()
        uiState.linkedAccountNames = Dictionary(accounts.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        uiState.hasLoaded = true
    }

    func copyCode(of account: AuthenticatorAccount) {
        guard !uiState.isLocked else { return }
        let date = now()
        let state = account.codeState(at: date)
        if uiState.hidesCodes {
            uiState.revealedUntil[account.id] = date.addingTimeInterval(TimeInterval(state.secondsRemaining))
        }
        pasteboard.copy(code: state.code)
        uiState.toastMessage = ToastMessage(
            String(localized: "Code copied", comment: "Authenticator: toast after a code was copied."),
            icon: "doc.on.doc.fill"
        )
        Log.print.info("[Authenticator] Code copied")
    }

    func detailRoute(forTapOn account: AuthenticatorAccount, isEditing: Bool) -> AuthenticatorRoute? {
        guard !isEditing, !uiState.isLocked else { return nil }
        return .account(id: account.id)
    }

    func requestRename(_ account: AuthenticatorAccount) {
        guard !uiState.isLocked else { return }
        uiState.pendingRename = AuthenticatorRenameDraft(account: account)
    }

    func cancelRename() {
        uiState.pendingRename = nil
    }

    func confirmRename(_ draft: AuthenticatorRenameDraft) async -> Bool {
        guard draft.canSave else { return false }
        uiState.pendingRename = nil
        do {
            // Same path as Edit Code: names cleaned, link kept.
            let renamed = try AuthenticatorAccountRenaming.save(
                draft.account,
                issuer: draft.issuer,
                accountName: draft.accountName,
                linkedAccountId: draft.account.linkedAccountId,
                to: store
            )
            if let index = uiState.accounts.firstIndex(where: { $0.id == renamed.id }) {
                uiState.accounts[index] = renamed
            }
            return true
        } catch {
            Log.print.error("[Authenticator] Rename failed: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "The code couldn't be saved to the Keychain.", comment: "Authenticator: saving a code failed.")
            return false
        }
    }

    func requestDelete(_ account: AuthenticatorAccount) {
        uiState.pendingDeletion = account
    }

    func cancelDelete() {
        uiState.pendingDeletion = nil
    }

    func delete(_ account: AuthenticatorAccount) async {
        uiState.pendingDeletion = nil
        do {
            try store.delete(id: account.id)
            uiState.accounts.removeAll { $0.id == account.id }
        } catch {
            Log.print.error("[Authenticator] Delete failed: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "The code couldn't be deleted.", comment: "Authenticator: deleting a code failed.")
        }
    }

    func move(in section: AuthenticatorListSection.Kind, from source: IndexSet, to destination: Int) async {
        // Reordering is off while searching (the view hides it), so the
        // sections hold every code.
        var sections = uiState.sections
        guard let index = sections.firstIndex(where: { $0.kind == section }) else { return }
        var moved = sections[index].accounts
        moved.move(fromOffsets: source, toOffset: destination)
        sections[index] = AuthenticatorListSection(kind: section, accounts: moved)

        let reordered = sections.flatMap(\.accounts).enumerated().map { offset, account -> AuthenticatorAccount in
            var account = account
            account.sortOrder = offset
            return account
        }
        uiState.accounts = reordered
        do {
            try store.save(reordered)
        } catch {
            Log.print.error("[Authenticator] Saving the order failed: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "The new order couldn't be saved.", comment: "Authenticator: saving the list order failed.")
            await load()
        }
    }

    func didImport(count: Int) {
        uiState.toastMessage = ToastMessage(
            String(localized: "\(count) codes imported", comment: "Authenticator: toast after codes were imported. The parameter is how many."),
            icon: "square.and.arrow.down.fill"
        )
    }

    func isMasked(_ account: AuthenticatorAccount, at date: Date) -> Bool {
        guard uiState.hidesCodes else { return false }
        guard let until = uiState.revealedUntil[account.id] else { return true }
        return date >= until
    }

    // MARK: - Intro

    func presentIntroIfNeeded() {
        guard !didEvaluateIntro else { return }
        didEvaluateIntro = true
        guard !introStore.hasSeen else { return }
        Log.print.info("[Authenticator] Presenting the Authenticator intro")
        uiState.intro = AuthenticatorIntroState(isPresented: true)
    }

    func showIntroPage(_ page: Int) {
        let target = min(max(page, 0), AuthenticatorIntroState.lastPage)
        guard target != uiState.intro.page else { return }
        uiState.intro.page = target
    }

    func introPrimaryAction() {
        switch uiState.introPrimaryButton {
        case .continue:
            showIntroPage(uiState.intro.page + 1)
        case .addFirstCode:
            uiState.intro.startsAddCode = true
            finishIntro()
        case .getStarted:
            finishIntro()
        }
    }

    func skipIntro() {
        finishIntro()
    }

    func closeIntro() {
        guard uiState.intro.isPresented else { return }
        uiState.intro.isPresented = false
    }

    func introDidDismiss() -> AuthenticatorIntroOutcome {
        introStore.markSeen()
        let startsAdd = uiState.intro.startsAddCode
        uiState.intro.isPresented = false
        uiState.intro.startsAddCode = false
        return startsAdd ? .addCode : .none
    }

    /// Skip or the last page's button: seen at once (the dismissal marks
    /// it again), then the sheet closes.
    private func finishIntro() {
        introStore.markSeen()
        uiState.intro.isPresented = false
    }

    private func applyPreferences() {
        uiState.groupsByLinkedAccount = preferences.groupByLinkedAccount
        uiState.hidesCodes = preferences.hideCodes
    }
}
