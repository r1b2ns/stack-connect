import Combine
import Foundation
import StackProtocols

// MARK: - Protocol

@MainActor
protocol AccountCredentialsViewModelProtocol: ObservableObject {
    var uiState: AccountCredentialsUiState { get set }
    /// Reads the account's Keychain item.
    func load()
    /// Shows a secret, or hides it when shown. The first reveal of the visit
    /// asks for Face ID / Touch ID / the passcode.
    func toggleReveal(_ field: AccountCredentialField) async
    /// Copies a value (local only, clears after 2 minutes). A secret asks
    /// for the device owner first, unless the section is already unlocked.
    func copy(_ field: AccountCredentialField) async
    /// Masks every secret again and forgets the authentication (the user
    /// left the screen, or the app went to the background).
    func lock()
}

// MARK: - UiState

struct AccountCredentialsUiState {
    enum Content: Equatable {
        case loading
        case loaded(AccountCredentialsContent)
        case failed(AccountCredentialsReadError)
    }

    let account: AccountModel
    var content: Content = .loading
    /// One successful owner authentication unlocks every secret of the
    /// screen until `lock()`.
    var isUnlocked = false
    /// The secrets shown in clear (only while unlocked).
    var revealedFields: Set<AccountCredentialField> = []
    var isAuthenticating = false
    /// The device has no passcode: nothing secret can be revealed.
    var showsPasscodeRequired = false
    var toastMessage: ToastMessage?

    var items: [AccountCredentialItem] {
        if case .loaded(let content) = content { return content.items }
        return []
    }

    var notice: AccountCredentialsNotice? {
        if case .loaded(let content) = content { return content.notice }
        return nil
    }

    var hasSecrets: Bool { items.contains(where: \.isSecret) }

    func isRevealed(_ item: AccountCredentialItem) -> Bool {
        !item.isSecret || (isUnlocked && revealedFields.contains(item.field))
    }
}

// MARK: - Implementation

/// Settings › Accounts › an account › Credentials: what the account's
/// Keychain item holds. Secrets (private key, service account key, token)
/// are masked; revealing or copying one asks for the device owner once per
/// visit. Values are never logged; analytics only carry the field kind.
@MainActor
final class AccountCredentialsViewModel: AccountCredentialsViewModelProtocol {

    @Published var uiState: AccountCredentialsUiState

    private let keychain: KeyStorable
    private let authenticator: SecretRevealAuthenticating
    private let pasteboard: SecretPasteboardWriting
    private let analytics: AnalyticsTracking
    private let now: () -> Date
    /// Bumped by `lock()`: an authentication that finishes after the app
    /// went to the background (or the user left) must not unlock.
    private var lockGeneration = 0
    private var cancellables = Set<AnyCancellable>()

    init(
        account: AccountModel,
        keychain: KeyStorable = KeychainStorable.shared,
        authenticator: SecretRevealAuthenticating = LocalSecretRevealAuthenticator(),
        pasteboard: SecretPasteboardWriting = SystemSecretPasteboard(),
        analytics: AnalyticsTracking = AnalyticsService.shared,
        didEnterBackground: AnyPublisher<Void, Never> = AppLifecycleEvents.didEnterBackground,
        now: @escaping () -> Date = Date.init
    ) {
        self.uiState = AccountCredentialsUiState(account: account)
        self.keychain = keychain
        self.authenticator = authenticator
        self.pasteboard = pasteboard
        self.analytics = analytics
        self.now = now

        didEnterBackground
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.lock() }
            }
            .store(in: &cancellables)
    }

    func load() {
        switch AccountCredentialsReader.read(account: uiState.account, keychain: keychain) {
        case .success(let content):
            uiState.content = .loaded(content)
        case .failure(let error):
            uiState.content = .failed(error)
            Log.print.warning("[Credentials] Credentials not shown: \(String(describing: error), privacy: .public)")
        }
    }

    func toggleReveal(_ field: AccountCredentialField) async {
        guard let item = item(for: field), item.isSecret else { return }
        if uiState.isUnlocked, uiState.revealedFields.contains(field) {
            uiState.revealedFields.remove(field)
            return
        }
        track(.revealSecret, field: field)
        guard await unlockIfNeeded() else { return }
        uiState.revealedFields.insert(field)
    }

    func copy(_ field: AccountCredentialField) async {
        guard let item = item(for: field), item.isCopyable else { return }
        track(item.isSecret ? .copySecret : .copy, field: field)
        if item.isSecret {
            guard await unlockIfNeeded() else { return }
        }
        pasteboard.copy(item.value, options: .credential(now: now()))
        uiState.toastMessage = ToastMessage(
            String(localized: "Copied — clears in 2 minutes", comment: "Account credentials: toast after a value was copied; the clipboard clears itself after 2 minutes."),
            icon: "doc.on.doc.fill"
        )
        Log.print.info("[Credentials] Copied a credential field: \(field.rawValue, privacy: .public)")
    }

    func lock() {
        lockGeneration += 1
        uiState.isUnlocked = false
        uiState.revealedFields = []
    }

    // MARK: - Private

    private func item(for field: AccountCredentialField) -> AccountCredentialItem? {
        uiState.items.first { $0.field == field }
    }

    /// `true` when unlocked already, or once the device owner confirms.
    private func unlockIfNeeded() async -> Bool {
        if uiState.isUnlocked { return true }
        guard !uiState.isAuthenticating else { return false }
        let generation = lockGeneration
        uiState.isAuthenticating = true
        let reason = String(localized: "Show the saved credentials of this account.",
                            comment: "Face ID / passcode reason: revealing or copying an account's API key or token.")
        let result = await authenticator.authenticate(reason: reason)
        uiState.isAuthenticating = false

        switch result {
        case .authenticated:
            // Locked again while the prompt was up (background): stay masked.
            guard generation == lockGeneration else { return false }
            uiState.isUnlocked = true
            return true
        case .denied:
            return false
        case .passcodeNotSet:
            uiState.showsPasscodeRequired = true
            return false
        }
    }

    private func track(_ button: AnalyticsButton, field: AccountCredentialField) {
        analytics.track(.buttonTap(
            button,
            on: .accountCredentials,
            parameters: [AnalyticsParameterKey.kind: .string(field.rawValue)]
        ))
    }
}
