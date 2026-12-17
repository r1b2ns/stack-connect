import SwiftUI

/// The no-accounts call to action shared by the Home (compact and iPad
/// dashboard) and Settings › Accounts: an icon, a title, a line of
/// explanation and one prominent button. Built on `ContentUnavailableView`
/// like `StackEmptyStateView`, so it gets the native look, Dynamic Type and
/// light/dark for free.
///
/// The copy comes from `FirstAccountPrompt`. Analytics and presenting the
/// wizard (at `FirstAccountPrompt.entry`) are the caller's job: `onConnect`
/// runs on the tap.
///
/// The button carries the identifier `FirstAccountPrompt.buttonIdentifier`
/// for UI tests.
struct StackFirstAccountCTA: View {

    let onConnect: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(FirstAccountPrompt.title, systemImage: FirstAccountPrompt.systemImage)
        } description: {
            Text(FirstAccountPrompt.message)
        } actions: {
            buildButton()
        }
    }

    private func buildButton() -> some View {
        let title = FirstAccountPrompt.buttonTitle
        return Button {
            onConnect()
        } label: {
            Text(title)
                .frame(minWidth: 160)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .accessibilityLabel(title)
        .accessibilityIdentifier(FirstAccountPrompt.buttonIdentifier)
    }
}

#Preview {
    StackFirstAccountCTA {}
}
