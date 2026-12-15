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

    // MARK: Alerts page

    static var alertsTitle: String {
        String(localized: "push.onb.alerts.title", defaultValue: "Know the moment it happens",
               comment: "Onboarding push page 2: title.")
    }

    static var alertsMessage: String {
        String(localized: "push.onb.alerts.message", defaultValue: "Alerts in real time for what you choose, from every account you connected.",
               comment: "Onboarding push page 2: body under the title.")
    }

    static var alertsFoot: String {
        String(localized: "push.onb.alerts.foot", defaultValue: "Turn each kind on or off later in Settings › Push.",
               comment: "Onboarding push page 2: footnote under the example alerts. 'Settings › Push' is the app's own screen.")
    }

    // MARK: Privacy page

    static var privacyTitle: String {
        String(localized: "push.onb.privacy.title", defaultValue: "Your keys never leave your iPhone",
               comment: "Onboarding push page 3: title.")
    }

    static var privacyMessage: String {
        String(localized: "push.onb.privacy.message", defaultValue: "Push needs a small service that receives events and wakes your iPhone. Here is what it does, and what it never gets.",
               comment: "Onboarding push page 3: body under the title. Never name the provider or address of the service.")
    }

    static var privacyFoot: String {
        String(localized: "push.onb.privacy.foot", defaultValue: "Network Audit shows every request StackConnect makes, push included.",
               comment: "Onboarding push page 3: footnote. 'Network Audit' is the app's own screen in Settings.")
    }
}
