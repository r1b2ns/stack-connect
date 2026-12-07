import SwiftUI

/// The no-accounts call to action shared by the Home (compact and iPad
/// dashboard) and Settings › Accounts: an icon, a title, a line of
/// explanation, one prominent button and, when the prompt has them, smaller
/// links under it. Built on `ContentUnavailableView` like `StackEmptyStateView`,
/// so it gets the native look, Dynamic Type and light/dark for free.
///
/// What it offers comes from `FirstAccountPrompt` (email and password only
/// while the `appleIdSignIn` flag is ON). Analytics and presenting the wizard
/// are the caller's job: `onAction` hands over the tapped action.
///
/// Every button carries the identifier `firstAccount.<action>` for UI tests.
struct StackFirstAccountCTA: View {

    let prompt: FirstAccountPrompt
    let onAction: (FirstAccountAction) -> Void

    var body: some View {
        ContentUnavailableView {
            Label(prompt.title, systemImage: prompt.systemImage)
        } description: {
            Text(prompt.message)
        } actions: {
            // One stack, so the spacing is ours: `ContentUnavailableView`
            // spreads separate action views far apart. The links sit close
            // under the button, evenly spaced: they're secondary.
            VStack(spacing: 12) {
                buildPrimaryButton()
                if !prompt.secondaryActions.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(prompt.secondaryActions) { action in
                            buildSecondaryButton(action)
                        }
                    }
                }
            }
        }
    }

    private func buildPrimaryButton() -> some View {
        let action = prompt.primaryAction
        let title = FirstAccountPrompt.title(for: action)
        return Button {
            onAction(action)
        } label: {
            Text(title)
                .frame(minWidth: 160)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .accessibilityLabel(title)
        .accessibilityIdentifier("firstAccount.\(action.rawValue)")
    }

    private func buildSecondaryButton(_ action: FirstAccountAction) -> some View {
        let title = FirstAccountPrompt.title(for: action)
        return Button {
            onAction(action)
        } label: {
            Text(title)
                .font(.subheadline)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(title)
        .accessibilityIdentifier("firstAccount.\(action.rawValue)")
    }
}

#Preview("Email and password") {
    StackFirstAccountCTA(prompt: FirstAccountPrompt(offersEmailAndPassword: true)) { _ in }
}

#Preview("Add Account") {
    StackFirstAccountCTA(prompt: FirstAccountPrompt(offersEmailAndPassword: false)) { _ in }
}
