import Foundation

// MARK: - Protocol

@MainActor
protocol AuthenticatorAddViewModelProtocol: ObservableObject {
    var uiState: AuthenticatorAddUiState { get set }
    func load() async
    /// Choose photo: the draft to confirm, or `nil` with `uiState.message`.
    func handlePickedImage(_ data: Data) async -> AuthenticatorDraft?
}

// MARK: - UiState

struct AuthenticatorAddUiState {
    /// Connected Apple ID / Google accounts without a linked code yet.
    var suggestions: [AuthenticatorLinkSuggestion] = []
    var message: String?
    var isReadingPhoto = false
}

// MARK: - Implementation

@MainActor
final class AuthenticatorAddViewModel: AuthenticatorAddViewModelProtocol {

    @Published var uiState = AuthenticatorAddUiState()

    private let store: AuthenticatorStoring
    private let linkableAccounts: AuthenticatorLinkableAccountsProviding
    private let imageDecoder: AuthenticatorQRImageDecoding

    init(
        store: AuthenticatorStoring = AuthenticatorStore.shared,
        linkableAccounts: AuthenticatorLinkableAccountsProviding? = nil,
        imageDecoder: AuthenticatorQRImageDecoding = VisionAuthenticatorQRImageDecoder()
    ) {
        self.store = store
        self.linkableAccounts = linkableAccounts ?? StorageAuthenticatorLinkableAccounts()
        self.imageDecoder = imageDecoder
    }

    func load() async {
        let linkedIds = Set(((try? store.loadAll()) ?? []).compactMap(\.linkedAccountId))
        uiState.suggestions = await linkableAccounts.linkableAccounts()
            .filter { $0.isPersonalSignIn && !linkedIds.contains($0.id) }
            .map {
                AuthenticatorLinkSuggestion(
                    accountId: $0.id,
                    accountName: $0.name,
                    issuer: $0.suggestedAuthenticatorIssuer,
                    provider: $0.providerType
                )
            }
    }

    func handlePickedImage(_ data: Data) async -> AuthenticatorDraft? {
        uiState.isReadingPhoto = true
        defer { uiState.isReadingPhoto = false }
        switch AuthenticatorQRPayloadResolver.resolve(await imageDecoder.payloads(in: data)) {
        case .draft(let draft):
            uiState.message = nil
            return draft
        case .failure(let message):
            uiState.message = message
            return nil
        }
    }
}
