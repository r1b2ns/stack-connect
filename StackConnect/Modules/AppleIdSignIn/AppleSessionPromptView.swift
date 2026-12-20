import SwiftUI

// MARK: - View

/// The expired-session sheet: `StackSignInAgainPromptView`, then the Apple ID
/// sign-in in `.signInAgain` mode (the same screens as Add Account, with the
/// Apple ID fixed). A finished sign-in replaces the session for every team
/// account of that Apple ID.
struct AppleSessionPromptView<ViewModel: AppleSessionPromptViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let prompt: AppleSessionPrompt

    var body: some View {
        NavigationStack {
            buildPrompt()
                .stackNavigationDestination(isPresented: $viewModel.uiState.isSigningIn) {
                    AppleIdSignInViewFactory.build(mode: .signInAgain(appleId: prompt.appleId)) {
                        viewModel.signInFinished()
                    }
                }
        }
        .trackScreen(.appleSessionExpired)
        .interactiveDismissDisabled(viewModel.uiState.isSigningIn)
    }

    private func buildPrompt() -> some View {
        StackSignInAgainPromptView(
            title: String(localized: "Sign In to Apple Again"),
            message: String(localized: "Your Apple ID session for App Store Connect expired. Sign in again with the same Apple ID to keep using its accounts. Until then they don't refresh in the background."),
            caption: prompt.appleId,
            onPrimary: { viewModel.signInAgain() },
            secondaryTitle: String(localized: "Not Now"),
            secondaryButton: .notNow,
            onSecondary: { viewModel.notNow() }
        )
    }
}
