import Foundation

/// The push pages' user-facing strings (prototype `push/Main.dc.html`).
/// Public copy names "StackConnect Push" and "the push service", never an
/// address or the service behind it.
enum PushOnboardingCopy {

    // MARK: Header and buttons

    static var back: String {
        String(localized: "Back", comment: "Onboarding: top-left button that goes to the previous step.")
    }

    static var continueTitle: String {
        String(localized: "Continue", comment: "A button label that says \"Continue\".")
    }

    static var seePlans: String {
        String(localized: "push.onb.seePlans", defaultValue: "See plans",
               comment: "Onboarding push pages: button of the third page that opens the StackConnect Push subscription offer.")
    }

    static func progressLabel(page: Int, of total: Int) -> String {
        String(localized: "push.onb.progress", defaultValue: "StackConnect Push, step \(page) of \(total)",
               comment: "Onboarding push pages: VoiceOver label of the progress dots. Arguments: current step, number of steps.")
    }

    /// The time of a notification that just arrived.
    static var now: String {
        String(localized: "push.onb.now", defaultValue: "now",
               comment: "Onboarding push examples: time of a notification that just arrived (as iOS shows it, lowercase).")
    }

    /// "STACKCONNECT PUSH · 1 OF 3".
    static func introEyebrow(page: Int) -> String {
        String(localized: "push.onb.eyebrow", defaultValue: "StackConnect Push · \(page) of 3",
               comment: "Onboarding push pages: eyebrow above the title of the three pages that explain push (shown uppercased). Argument: page number. Keep 'StackConnect Push' as is.")
    }
}
