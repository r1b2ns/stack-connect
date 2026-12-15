import SwiftUI

/// A horizontally scrolling strip of capsule chips with one selected: the user
/// list filters (App Store Connect and Google Play), the Google Play invite
/// presets, a project's release versions and the code Runs filters. Meant as
/// a clear, separator-less row of a `List` / `Form`.
///
/// The strip spans the whole row (no row insets) and insets its content
/// instead (`contentInset`): the first chip sits where it always did, and
/// the last one scrolls fully into view instead of being cut by the row's
/// trailing inset when the chips are a little wider than the row.
struct StackFilterChips<Item: Hashable>: View {

    /// The space before the first chip and after the last one, inside the
    /// scroll view (the row's own inset plus the chips' breathing room).
    static var contentInset: CGFloat { 16 }

    let items: [Item]
    let selection: Item
    let title: (Item) -> String
    let onSelect: (Item) -> Void
    /// Each chip's accessibility identifier (UI tests); none when `nil`.
    var identifier: ((Item) -> String)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { item in
                    let isSelected = item == selection
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { onSelect(item) }
                    } label: {
                        Text(title(item))
                            .font(.subheadline)
                            .fontWeight(isSelected ? .semibold : .regular)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(isSelected ? Color.accentColor.opacity(0.15) : Color(.systemGray6))
                            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier(identifier?(item) ?? "")
                }
            }
            .padding(.horizontal, Self.contentInset)
            .padding(.vertical, 4)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }
}
