import SwiftUI

// MARK: - Matching

/// Local search over data a list already loaded: no API call, only the
/// fields the row shows. Shared by every searchable list so they all match the
/// same way — surrounding whitespace ignored, case- and diacritic-insensitive
/// ("jose" finds "José"), any field containing the query.
enum StackSearch {

    /// The query without surrounding whitespace; empty means "not searching".
    static func normalized(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `query` holds more than whitespace.
    static func isActive(_ query: String) -> Bool {
        !normalized(query).isEmpty
    }

    /// Whether any of `fields` contains `query`. An empty query matches
    /// everything; `nil` fields never match.
    static func matches(_ query: String, in fields: [String?]) -> Bool {
        let needle = normalized(query)
        guard !needle.isEmpty else { return true }
        return fields.contains { field in
            guard let field else { return false }
            return field.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// `items` whose `fields` match `query`, in their original order.
    static func filter<Item>(_ items: [Item], query: String, fields: (Item) -> [String?]) -> [Item] {
        guard isActive(query) else { return items }
        return items.filter { matches(query, in: fields($0)) }
    }
}

// MARK: - Modifier

extension View {
    /// The search field of a list: `.searchable` always visible under the
    /// navigation bar, the `search` analytics action (`trackSearch`) and the
    /// ⌘F focus (`stackSearchShortcutFocus`). Apply inside the list's
    /// `NavigationStack` (sheets included) and show
    /// `ContentUnavailableView.search(text:)` when nothing matches.
    ///
    /// `isEnabled` is for screens that only list items in one mode (e.g. a
    /// sheet that picks an app when adding but not when editing); keep it
    /// constant for the screen's lifetime.
    @ViewBuilder
    func stackSearchable(
        text: Binding<String>,
        prompt: String,
        resultCount: Int,
        on screen: AnalyticsScreen,
        isEnabled: Bool = true
    ) -> some View {
        if isEnabled {
            searchable(
                text: text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(prompt)
            )
            .stackSearchFieldBehavior()
            .trackSearch(query: text.wrappedValue, resultCount: resultCount, on: screen)
            .stackSearchShortcutFocus()
        } else {
            self
        }
    }

    /// How every search field of the app behaves: no auto-capitalisation or
    /// autocorrection (queries are names, e-mails, locale codes), and the
    /// navigation bar stays on screen while searching, so a sheet's
    /// Cancel/Save/Invite buttons remain tappable with the field active.
    /// Apply right after each `.searchable`.
    func stackSearchFieldBehavior() -> some View {
        textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .stackKeepsToolbarWhileSearching()
    }

    @ViewBuilder
    private func stackKeepsToolbarWhileSearching() -> some View {
        if #available(iOS 17.1, *) {
            searchPresentationToolbarBehavior(.avoidHidingContent)
        } else {
            self
        }
    }
}
