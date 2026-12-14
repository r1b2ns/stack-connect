import Foundation

/// The no-accounts call to action shared by the Home, the iPad dashboard and
/// Settings › Accounts: one generic invitation to connect accounts (app
/// stores, analytics, code repositories), whatever the feature flags. Its
/// only button opens the account wizard at the Type step, where every kind of
/// account (and, inside App Store Connect, every sign-in method) is offered.
///
/// Where the card shows is each screen's call (Settings › Accounts still
/// gates it on flag `appleIdSignIn`); the copy and the button never change.
enum FirstAccountPrompt {

    static let systemImage = "person.crop.circle.badge.plus"

    /// Where the button opens the account wizard: the Type step.
    static let entry: AccountWizardEntry = .chooseKind

    /// Accessibility identifier of the button, for UI tests.
    static let buttonIdentifier = "firstAccount.addAccount"

    static var title: String {
        String(localized: "Connect Your Accounts",
               comment: "No-accounts call to action (Home, iPad dashboard, Settings › Accounts): title.")
    }

    static var message: String {
        String(localized: "Connect app stores, analytics and code repositories to follow releases, reviews and builds in one place.",
               comment: "No-accounts call to action: explanation under the title.")
    }

    static var buttonTitle: String {
        String(localized: "Connect an Account",
               comment: "No-accounts call to action: button that opens the account wizard's list of account types.")
    }
}
