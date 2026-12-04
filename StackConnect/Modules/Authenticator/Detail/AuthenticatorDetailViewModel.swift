import Combine
import Foundation

// MARK: - Protocol

@MainActor
protocol AuthenticatorDetailViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorDetailUiState { get set }
    func load() async
    func copyCode()
    /// Deletes the code (after the view's confirmation); `true` on success.
    func delete() async -> Bool
    func unlock() async
}

// MARK: - UiState

struct AuthenticatorDetailUiState {
    var account: AuthenticatorAccount?
    var linkedAccount: AccountModel?
    var isLocked = false
    var hasLoaded = false
    var isConfirmingDelete = false
    var isEditing = false
    var toastMessage: ToastMessage?
    var errorMessage: String?
}

// MARK: - Implementation

@MainActor
final class AuthenticatorDetailViewModel: AuthenticatorDetailViewModelProtocol {

    @Published var uiState = AuthenticatorDetailUiState()

    private let accountId: UUID
    private let store: AuthenticatorStoring
    private let lock: AuthenticatorLocking
    private let pasteboard: AuthenticatorPasteboardWriting
    private let linkableAccounts: AuthenticatorLinkableAccountsProviding
    private let now: () -> Date
    private var cancellables = Set<AnyCancellable>()

    init(
        accountId: UUID,
        store: AuthenticatorStoring = AuthenticatorStore.shared,
        lock: AuthenticatorLocking? = nil,
        pasteboard: AuthenticatorPasteboardWriting = SystemAuthenticatorPasteboard(),
        linkableAccounts: AuthenticatorLinkableAccountsProviding? = nil,
        notificationCenter: NotificationCenter = .default,
        now: @escaping () -> Date = Date.init
    ) {
        self.accountId = accountId
        self.store = store
        self.lock = lock ?? AuthenticatorLockController.shared
        self.pasteboard = pasteboard
        self.linkableAccounts = linkableAccounts ?? StorageAuthenticatorLinkableAccounts()
        self.now = now

        self.lock.lockStatePublisher
            .sink { [weak self] in self?.uiState.isLocked = $0 }
            .store(in: &cancellables)

        notificationCenter.publisher(for: .authenticatorAccountsDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { await self?.load() }
            }
            .store(in: &cancellables)
    }

    func load() async {
        do {
            uiState.account = try store.loadAll().first { $0.id == accountId }
        } catch {
            Log.print.error("[Authenticator] Failed to load a code: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "Your codes couldn't be read from the Keychain.", comment: "Authenticator list: loading the codes failed.")
        }
        if let linkedId = uiState.account?.linkedAccountId {
            uiState.linkedAccount = await linkableAccounts.linkableAccounts().first { $0.id == linkedId }
        } else {
            uiState.linkedAccount = nil
        }
        uiState.hasLoaded = true
    }

    func copyCode() {
        guard !uiState.isLocked, let account = uiState.account else { return }
        pasteboard.copy(code: account.code(at: now()))
        uiState.toastMessage = ToastMessage(
            String(localized: "Code copied", comment: "Authenticator: toast after a code was copied."),
            icon: "doc.on.doc.fill"
        )
        Log.print.info("[Authenticator] Code copied from the detail")
    }

    func delete() async -> Bool {
        do {
            try store.delete(id: accountId)
            uiState.account = nil
            return true
        } catch {
            Log.print.error("[Authenticator] Delete failed: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "The code couldn't be deleted.", comment: "Authenticator: deleting a code failed.")
            return false
        }
    }

    func unlock() async {
        await lock.unlock()
    }
}
