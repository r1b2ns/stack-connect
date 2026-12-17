import SwiftUI

/// The row of an empty section in a `List`: a line of secondary text and,
/// under it, one bordered action: a button, or a menu when the action offers
/// choices. The action's bezel is 44 pt tall (the HIG touch target); only it
/// reacts to taps, not the whole row.
///
/// Used by the projects list's empty groups ("No projects in this group" /
/// "Add Project"). Tracking and navigation belong to the caller.
///
/// ```swift
/// StackPlaceholderRow(message: "No projects in this group",
///                     actionTitle: "Add Project", systemImage: "plus",
///                     action: { viewModel.addProject() })
/// ```
struct StackPlaceholderRow<MenuContent: View>: View {

    private enum Kind {
        case button(() -> Void)
        case menu(() -> MenuContent)
    }

    let message: String
    let actionTitle: String
    let systemImage: String
    /// Accessibility identifier of the button or menu (UI tests).
    let actionIdentifier: String?
    private let kind: Kind

    /// The bordered control's own vertical padding at `.regular` size: the
    /// label adds the rest of the 44 pt touch target.
    private static var labelMinHeight: CGFloat { 44 - 14 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            buildAction()
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .modifier(PlaceholderActionIdentifier(identifier: actionIdentifier))
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func buildAction() -> some View {
        switch kind {
        case .button(let action):
            Button(action: action) { buildLabel() }
        case .menu(let content):
            Menu(content: content) { buildLabel() }
        }
    }

    private func buildLabel() -> some View {
        Label(actionTitle, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: Self.labelMinHeight)
    }
}

extension StackPlaceholderRow where MenuContent == EmptyView {
    /// One action: tapping the button runs `action`.
    init(message: String, actionTitle: String, systemImage: String, actionIdentifier: String? = nil,
         action: @escaping () -> Void) {
        self.message = message
        self.actionTitle = actionTitle
        self.systemImage = systemImage
        self.actionIdentifier = actionIdentifier
        self.kind = .button(action)
    }
}

extension StackPlaceholderRow {
    /// Several choices: tapping the button opens a menu of `menu`.
    init(message: String, actionTitle: String, systemImage: String, actionIdentifier: String? = nil,
         @ViewBuilder menu: @escaping () -> MenuContent) {
        self.message = message
        self.actionTitle = actionTitle
        self.systemImage = systemImage
        self.actionIdentifier = actionIdentifier
        self.kind = .menu(menu)
    }
}

/// Sets the identifier only when there is one.
private struct PlaceholderActionIdentifier: ViewModifier {
    let identifier: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

#Preview {
    List {
        Section("Clients") {
            StackPlaceholderRow(message: "No projects in this group", actionTitle: "Add Project", systemImage: "plus",
                                menu: {
                Button("New Project", systemImage: "square.stack.3d.up") {}
                Button("Move Existing Project…", systemImage: "folder") {}
            })
        }
        Section("Side") {
            StackPlaceholderRow(message: "No projects in this group", actionTitle: "Add Project", systemImage: "plus",
                                action: {})
        }
    }
}
