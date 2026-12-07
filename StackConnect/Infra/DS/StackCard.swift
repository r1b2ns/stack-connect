import SwiftUI

/// A titled card for the wide (regular-width) layouts that lay detail screens
/// out as a grid instead of one long list. Same surface as the Home widgets.
struct StackCard<Content: View, Accessory: View>: View {

    let title: String
    var systemImage: String?
    /// A secondary line under the title (e.g. the period a chart covers).
    var subtitle: String?
    @ViewBuilder let content: () -> Content
    @ViewBuilder let accessory: () -> Accessory

    init(
        title: String,
        systemImage: String? = nil,
        subtitle: String? = nil,
        @ViewBuilder content: @escaping () -> Content,
        @ViewBuilder accessory: @escaping () -> Accessory = { EmptyView() }
    ) {
        self.title = title
        self.systemImage = systemImage
        self.subtitle = subtitle
        self.content = content
        self.accessory = accessory
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                        .font(.headline)
                } else {
                    Text(title)
                        .font(.headline)
                }
                Spacer(minLength: 8)
                accessory()
            }
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, -8)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.gray.opacity(0.2), lineWidth: 1)
        )
    }
}

/// A tappable row inside a `StackCard`: plain button with a hover highlight,
/// so it works with touch, pointer and keyboard.
struct StackCardButton<Label: View>: View {

    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            label()
                .stackCardButtonLabel()
        }
        .stackCardButtonChrome()
    }
}

/// `StackCardButton` that sends a `button_tap` event before running its
/// action (through `StackTrackedButton`), for card rows that mirror a tracked
/// row of a compact List.
struct StackTrackedCardButton<Label: View>: View {

    private let button: AnalyticsButton
    private let screen: AnalyticsScreen
    private let action: () -> Void
    private let label: () -> Label

    init(
        _ button: AnalyticsButton,
        on screen: AnalyticsScreen,
        action: @escaping () -> Void,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.button = button
        self.screen = screen
        self.action = action
        self.label = label
    }

    var body: some View {
        StackTrackedButton(button, on: screen, action: action) {
            label()
                .stackCardButtonLabel()
        }
        .stackCardButtonChrome()
    }
}

private extension View {
    /// The whole row is tappable, with a little vertical breathing room.
    func stackCardButtonLabel() -> some View {
        contentShape(Rectangle())
            .padding(.vertical, 4)
    }

    /// Plain style with a hover highlight (pointer and keyboard focus).
    func stackCardButtonChrome() -> some View {
        buttonStyle(.plain)
            .hoverEffect(.highlight)
    }
}
