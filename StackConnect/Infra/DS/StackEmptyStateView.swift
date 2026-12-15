import SwiftUI

/// Empty state with one primary call to action: an icon, a title, a line of
/// explanation and a prominent button. Built on `ContentUnavailableView`, so it
/// gets the native look, Dynamic Type and light/dark for free.
///
/// The icon is an SF Symbol, or a store's tile (`provider`: the same glyph
/// and colour as its accounts in the lists, `StackAccountRow`) for a screen
/// about one store with none of its accounts yet.
///
/// Analytics is the caller's job (track from the ViewModel in `action`), so the
/// component stays usable on any screen.
///
/// ```swift
/// StackEmptyStateView(
///     systemImage: "square.grid.2x2",
///     title: String(localized: "No widgets yet"),
///     message: String(localized: "…"),
///     actionTitle: String(localized: "Add Widgets")
/// ) {
///     viewModel.addWidgets()
/// }
/// ```
///
/// The no-accounts call to action is `StackFirstAccountCTA`.
struct StackEmptyStateView: View {

    /// What sits above the title.
    enum Icon: Equatable {
        case system(String)
        /// The store's tile, as in the account lists.
        case provider(ProviderType)
    }

    let icon: Icon
    let title: String
    let message: String
    /// `nil`: no button (the message alone).
    let actionTitle: String?
    /// Accessibility identifier of the whole empty state (UI tests).
    let identifier: String?
    /// Accessibility identifier of the button (UI tests).
    let buttonIdentifier: String?
    let action: () -> Void

    init(systemImage: String, title: String, message: String, actionTitle: String,
         identifier: String? = nil, buttonIdentifier: String? = nil,
         action: @escaping () -> Void) {
        self.init(icon: .system(systemImage), title: title, message: message, actionTitle: actionTitle,
                  identifier: identifier, buttonIdentifier: buttonIdentifier, action: action)
    }

    init(icon: Icon, title: String, message: String, actionTitle: String?,
         identifier: String? = nil, buttonIdentifier: String? = nil,
         action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.identifier = identifier
        self.buttonIdentifier = buttonIdentifier
        self.action = action
    }

    var body: some View {
        ContentUnavailableView {
            buildLabel()
        } description: {
            Text(message)
        } actions: {
            if let actionTitle {
                buildActionButton(actionTitle)
            }
        }
        .modifier(OptionalIdentifier(identifier: identifier, containsChildren: true))
    }

    @ViewBuilder
    private func buildLabel() -> some View {
        switch icon {
        case .system(let systemImage):
            Label(title, systemImage: systemImage)
        case .provider(let provider):
            // Not a `Label`: `ContentUnavailableView` resizes a label's icon
            // to its own symbol size, which overflowed the tile with wide
            // glyphs (the code hosts' `</>`). The tile keeps the size of the
            // account rows' tiles, scaled up.
            VStack(spacing: 16) {
                StackIconTile(systemName: provider.iconName, color: provider.color, size: 64, font: .title)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func buildActionButton(_ title: String) -> some View {
        Button(action: action) {
            Text(title)
                .frame(minWidth: 160)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
        .accessibilityLabel(title)
        .modifier(OptionalIdentifier(identifier: buttonIdentifier, containsChildren: false))
    }
}

/// Sets the identifier only when there is one, so callers that set their own
/// (or none) keep their accessibility tree unchanged.
private struct OptionalIdentifier: ViewModifier {
    let identifier: String?
    let containsChildren: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if let identifier {
            if containsChildren {
                content
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier(identifier)
            } else {
                content.accessibilityIdentifier(identifier)
            }
        } else {
            content
        }
    }
}

#Preview {
    StackEmptyStateView(
        systemImage: "square.grid.2x2",
        title: "No widgets yet",
        message: "Add widgets to follow what matters to you.",
        actionTitle: "Add Widgets"
    ) {}
}

#Preview("Provider") {
    StackEmptyStateView(
        icon: .provider(.googlePlay),
        title: "No Google Play Account",
        message: "Connect a Google Play account to get its revenue alerts here.",
        actionTitle: "Connect Google Play Account"
    ) {}
}
