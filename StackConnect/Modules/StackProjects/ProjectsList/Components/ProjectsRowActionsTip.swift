import SwiftUI
import TipKit

// MARK: - Tip

/// Tip at the top of the projects list: a project row's "Move" and "Delete"
/// sit behind a swipe left or a press and hold. Closed with its "×", and
/// gone for good once the user has used either action (`rowActionUsed`
/// donated, the tip invalidated) through `ProjectsRowActionsTipRecorder`.
/// Hidden by `Tips.hideAllTipsForTesting()` in the fake data mode, which
/// every UI test runs in.
struct ProjectsRowActionsTip: Tip {

    /// A project row's Move or Delete was used (swipe, context menu or
    /// VoiceOver): the user knows about them.
    static let rowActionUsed = Tips.Event(id: "projects.rowActionUsed")

    var id: String { "projects.tip.rowActions" }

    var title: Text {
        Text(String(localized: "projects.tip.rowActions.title", defaultValue: "Move or Delete Projects",
                    comment: "Tip on the projects list: title of the tip about a project row's Move and Delete actions."))
    }

    var message: Text? {
        Text(String(localized: "projects.tip.rowActions.message",
                    defaultValue: "Swipe left on a project, or press and hold it, to move it to another group or delete it.",
                    comment: "Tip on the projects list: a project row's swipe actions and press-and-hold menu offer Move (to another group) and Delete."))
    }

    var image: Image? {
        Image(systemName: "hand.draw.fill")
    }

    var rules: [Rule] {
        #Rule(Self.rowActionUsed) { $0.donations.count == 0 }
    }
}

// MARK: - Recording

/// Tells TipKit a project row's action was used, so the row actions tip
/// stops showing. Behind a protocol so the view model's rule is unit tested
/// without TipKit's datastore.
@MainActor
protocol ProjectsRowActionsTipRecording {
    func rowActionUsed()
}

@MainActor
struct ProjectsRowActionsTipRecorder: ProjectsRowActionsTipRecording {
    func rowActionUsed() {
        // The event keeps the tip away on the next launch too (its rule);
        // invalidating hides the one on screen right now.
        Task { await ProjectsRowActionsTip.rowActionUsed.donate() }
        ProjectsRowActionsTip().invalidate(reason: .actionPerformed)
    }
}
