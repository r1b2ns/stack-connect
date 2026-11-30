import SwiftUI

/// Empty state with one primary call to action: an icon, a title, a line of
/// explanation and a prominent button. Built on `ContentUnavailableView`, so it
/// gets the native look, Dynamic Type and light/dark for free.
///
/// Analytics is the caller's job (track from the ViewModel in `action`), so the
/// component stays usable on any screen.
///
/// ```swift
/// StackEmptyStateView(
///     systemImage: "person.crop.circle.badge.plus",
///     title: String(localized: "Connect your first account"),
///     message: String(localized: "Add an App Store Connect or Firebase account …"),
///     actionTitle: String(localized: "Add Account")
/// ) {
///     viewModel.addFirstAccount()
///     coordinator.presentAddAccount()
/// }
/// ```
struct StackEmptyStateView: View {

    let systemImage: String
    let title: String
    let message: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            buildActionButton()
        }
    }

    private func buildActionButton() -> some View {
        Button(action: action) {
            Text(actionTitle)
                .frame(minWidth: 160)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .accessibilityLabel(actionTitle)
    }
}

#Preview {
    StackEmptyStateView(
        systemImage: "person.crop.circle.badge.plus",
        title: "Connect your first account",
        message: "Add an App Store Connect or Firebase account to see your apps, releases and reviews.",
        actionTitle: "Add Account"
    ) {}
}
