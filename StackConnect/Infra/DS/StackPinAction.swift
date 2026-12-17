import SwiftUI

/// Copy, SF Symbols and tint of the app's own "pin to the top" action: a
/// pinned app, repository, project, flag, report or project item moves to
/// the "Pinned" section at the top of its list. Shared by every list and
/// detail screen that offers it.
///
/// A pin and not a star on purpose: GitHub and GitLab already star
/// repositories (the repository home's Star button, the star counts), so the
/// app's own flag must not look like the host's. Keep host stars as stars.
///
/// Presentation only: the stored flag (`isFavorite`), the analytics names
/// (`favorite`, `toggle_favorite`, …) and the accessibility identifiers
/// (`appDetail.favorite`, …) keep their "favorite" names.
///
/// Dotted keys: plain "Pin" / "Pinned" could collide with other meanings in
/// the catalog.
enum StackPinAction {

    // MARK: - Action

    /// The action that pins an item to the top of its list.
    static var pinTitle: String {
        String(localized: "pinItem.action.pin", defaultValue: "Pin",
               comment: "Button (toolbar toggle, swipe action, menu item, row button) that pins an app, repository, project, flag or report to the top of its list, in the Pinned section.")
    }

    /// The action that takes a pinned item out of the Pinned section.
    static var unpinTitle: String {
        String(localized: "pinItem.action.unpin", defaultValue: "Unpin",
               comment: "Button (toolbar toggle, swipe action, menu item, row button) that takes a pinned app, repository, project, flag or report out of the Pinned section of its list.")
    }

    /// The action available for an item: Unpin when it is pinned, else Pin.
    static func title(isPinned: Bool) -> String {
        isPinned ? unpinTitle : pinTitle
    }

    // MARK: - Symbols

    /// A pinned item: the filled pin (badges, section headers, toolbar on).
    static let pinnedSystemImage = "pin.fill"
    /// The toolbar / row toggle of an item that isn't pinned.
    static let unpinnedSystemImage = "pin"
    /// The Unpin action (swipe, menu item).
    static let unpinSystemImage = "pin.slash.fill"

    /// The icon of a toggle that shows the item's state (toolbar, row
    /// button): filled once pinned.
    static func stateSystemImage(isPinned: Bool) -> String {
        isPinned ? pinnedSystemImage : unpinnedSystemImage
    }

    /// The icon of the action available for an item (swipe, menu item; see
    /// `title(isPinned:)`).
    static func actionSystemImage(isPinned: Bool) -> String {
        isPinned ? unpinSystemImage : pinnedSystemImage
    }

    /// The pin's colour once pinned. Orange, never the yellow of a host's
    /// star.
    static let tint = Color.orange

    // MARK: - State

    /// The section at the top of a list holding the pinned items.
    static var pinnedSectionTitle: String {
        String(localized: "pinItem.section.pinned", defaultValue: "Pinned",
               comment: "Header of the section at the top of a list (apps, repositories, projects, flags, reports, a project's items) holding the items the user pinned. Plural.")
    }

    /// One pinned item: its badge's accessibility label, the toast after
    /// pinning it.
    static var pinnedTitle: String {
        String(localized: "pinItem.state.pinned", defaultValue: "Pinned",
               comment: "One item the user pinned: accessibility label of its pin badge; toast after pinning an app, repository, project, flag or report. Singular.")
    }

    /// The toast after unpinning an item.
    static var unpinnedTitle: String {
        String(localized: "pinItem.state.unpinned", defaultValue: "Unpinned",
               comment: "Toast after taking an app, repository, project, flag or report out of the Pinned section of its list. Singular.")
    }

    /// The toast after toggling; `isPinned` is the item's new state.
    static func toast(isPinned: Bool) -> String {
        isPinned ? pinnedTitle : unpinnedTitle
    }

    /// The icon of the toast after toggling; `isPinned` is the new state.
    static func toastSystemImage(isPinned: Bool) -> String {
        isPinned ? pinnedSystemImage : unpinSystemImage
    }
}
