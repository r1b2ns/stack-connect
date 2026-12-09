import Foundation

/// Copy and SF Symbols of the app's own "hide from this list" action: an item
/// the user hides leaves its list for a separate "Hidden …" list (reached by
/// `StackArchivedAppsSection` / `StackArchivedAppsButton`), and Show brings it
/// back. Shared by the App Store, Google Play and store app lists and details,
/// the Growth project list and the code host repository list.
///
/// Presentation only: the stored flag (`isArchived`), the analytics names
/// (`archive`, `unarchive`, `toggle_archive`, …) and the accessibility
/// identifiers keep their "archive" names.
///
/// "Hide" and "Hidden" use dotted keys: the catalog's plain "Hide" / "Hidden"
/// belong to the reports screen and translate differently.
enum StackHideAction {

    // MARK: - Action

    /// The action that hides a visible item.
    static var hideTitle: String {
        String(localized: "hideItem.action.hide", defaultValue: "Hide",
               comment: "Button (swipe action, menu item, row button) that hides an app, project or repository from its list; it moves to the hidden list.")
    }

    /// The action that brings a hidden item back to its list.
    static var showTitle: String {
        String(localized: "hideItem.action.show", defaultValue: "Show",
               comment: "Button (swipe action, menu item, row button) that brings a hidden app, project or repository back to its list.")
    }

    /// The action available for an item: Show when it is hidden, else Hide.
    static func title(isHidden: Bool) -> String {
        isHidden ? showTitle : hideTitle
    }

    static let hideSystemImage = "eye.slash"
    static let showSystemImage = "eye"

    /// The icon of the action available for an item (see `title(isHidden:)`).
    static func systemImage(isHidden: Bool) -> String {
        isHidden ? showSystemImage : hideSystemImage
    }

    // MARK: - State

    /// A hidden item: its row badge, the hidden lists' row and empty state.
    static let hiddenSystemImage = "eye.slash"

    /// Accessibility label of the badge on a hidden item's row; also the app
    /// detail's toast after hiding.
    static var hiddenTitle: String {
        String(localized: "hideItem.state.hidden", defaultValue: "Hidden",
               comment: "Badge accessibility label of a hidden app, project or repository; toast after hiding an app from its detail screen.")
    }

    /// The app detail's toast after showing the app again.
    static var visibleTitle: String {
        String(localized: "hideItem.state.visible", defaultValue: "Visible",
               comment: "Toast after bringing a hidden app back to its list from its detail screen.")
    }

    // MARK: - Hidden apps list

    /// The hidden apps screen's title, and the row and button leading to it.
    static var hiddenAppsTitle: String {
        String(localized: "Hidden Apps",
               comment: "The screen (and the row or button leading to it) listing the apps the user hid from the account's list.")
    }

    // MARK: - Toasts

    /// The icon of a toast after toggling; `isHidden` is the item's new state.
    static func toastSystemImage(isHidden: Bool) -> String {
        isHidden ? hiddenSystemImage : showSystemImage
    }

    /// The app detail's toast after toggling; `isHidden` is the new state.
    static func stateToast(isHidden: Bool) -> String {
        isHidden ? hiddenTitle : visibleTitle
    }

    /// An app list's toast after toggling; `isHidden` is the app's new state.
    static func appToast(isHidden: Bool) -> String {
        isHidden
            ? String(localized: "App hidden", comment: "Toast after hiding an app from its list.")
            : String(localized: "App visible again", comment: "Toast after bringing a hidden app back to its list.")
    }

    /// The repository list's toast after toggling; `isHidden` is the
    /// repository's new state.
    static func repositoryToast(isHidden: Bool) -> String {
        isHidden
            ? String(localized: "Repository hidden", comment: "Code host account: toast after hiding a repository from its list.")
            : String(localized: "Repository visible again", comment: "Code host account: toast after bringing a hidden repository back to its list.")
    }
}
