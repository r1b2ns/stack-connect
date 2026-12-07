import Foundation

// MARK: - Action

/// A tap on the no-accounts call to action (Home, iPad dashboard, Settings ›
/// Accounts; plan `account-connection-conversion.md` §2.5.1, §2.5.7) and the
/// account wizard entry it opens.
enum FirstAccountAction: String, CaseIterable, Hashable, Identifiable {
    /// Flag `appleIdSignIn` OFF: "Add Account", the Type step (as before).
    case addAccount
    /// App Store Connect with email and password, on its Credentials step.
    case emailAndPassword
    /// "Use an API Key Instead": App Store Connect's Method step.
    case apiKey
    /// "Firebase and Other Accounts": the Type step.
    case otherAccount

    var id: String { rawValue }

    /// Where the wizard starts. The flow logic stays in the wizard: this only
    /// names the entry.
    var entry: AccountWizardEntry {
        switch self {
        case .addAccount, .otherAccount:
            return .chooseKind
        case .emailAndPassword:
            return .method(.provider(.apple), .appleIdSignIn)
        case .apiKey:
            return .kind(.provider(.apple))
        }
    }
}

// MARK: - Prompt

/// What the no-accounts call to action offers. Email and password (and the
/// links around it) appear only while the `appleIdSignIn` flag is ON; with it
/// OFF the prompt is the plain "Add Account" card shipped before it.
struct FirstAccountPrompt: Equatable {

    /// Flag `appleIdSignIn` ON: the card leads with email and password.
    let offersEmailAndPassword: Bool

    init(offersEmailAndPassword: Bool) {
        self.offersEmailAndPassword = offersEmailAndPassword
    }

    init(featureFlags: FeatureFlags) {
        self.init(offersEmailAndPassword: featureFlags.isEnabled(.appleIdSignIn))
    }

    /// The prominent button.
    var primaryAction: FirstAccountAction {
        offersEmailAndPassword ? .emailAndPassword : .addAccount
    }

    /// The smaller links under it, in order.
    var secondaryActions: [FirstAccountAction] {
        offersEmailAndPassword ? [.apiKey, .otherAccount] : []
    }

    /// Every action the card shows.
    var actions: [FirstAccountAction] {
        [primaryAction] + secondaryActions
    }
}

// MARK: - Copy

extension FirstAccountPrompt {

    var systemImage: String { "person.crop.circle.badge.plus" }

    var title: String {
        offersEmailAndPassword
            ? String(localized: "Connect App Store Connect in About a Minute",
                     comment: "No-accounts call to action (Home, Settings › Accounts) while email and password sign-in is offered: title.")
            : String(localized: "Connect your first account",
                     comment: "Home empty state (no accounts yet): title.")
    }

    var message: String {
        offersEmailAndPassword
            ? String(localized: "Use your App Store Connect email and password, right on this device. No computer or API key needed.",
                     comment: "No-accounts call to action while email and password sign-in is offered: explanation under the title.")
            : String(localized: "Add an App Store Connect or Firebase account to see your apps, releases and reviews.",
                     comment: "Home empty state (no accounts yet): explanation under the title.")
    }

    static func title(for action: FirstAccountAction) -> String {
        switch action {
        case .addAccount:
            return String(localized: "Add Account")
        case .emailAndPassword:
            // Same words as the wizard's own switch to email and password.
            return AccountWizardCopy.rescueAccept
        case .apiKey:
            return String(localized: "Use an API Key Instead",
                          comment: "No-accounts call to action: link that opens App Store Connect's method choice (team or individual API key).")
        case .otherAccount:
            return String(localized: "Firebase and Other Accounts",
                          comment: "No-accounts call to action: link that opens the list of account types (Firebase, import, …).")
        }
    }
}
