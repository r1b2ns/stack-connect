import Foundation

/// The onboarding's user-facing strings (prototype `Main.dc.html`).
/// Store and code host names follow the feature flags: a service new
/// accounts can't be added to is never named (App Review guideline 2.3.10).
enum OnboardingFlowCopy {

    // MARK: Buttons

    static var next: String {
        String(localized: "Next", comment: "A button that moves to the next step in the creation process")
    }

    static var getStarted: String {
        String(localized: "Get started", comment: "Onboarding: button of the last welcome page.")
    }

    static var skip: String {
        String(localized: "Skip", comment: "Onboarding: top-right button that skips the current step.")
    }

    static var back: String {
        String(localized: "Back", comment: "Onboarding: top-left button that goes to the previous step.")
    }

    static var continueTitle: String {
        String(localized: "Continue", comment: "A button label that says \"Continue\".")
    }

    static var notNow: String {
        String(localized: "Not now", comment: "Onboarding connect loop: primary button before any account was connected; goes to the next step.")
    }

    static var createAProject: String {
        String(localized: "Create a project", comment: "Onboarding Projects step: starts creating a project.")
    }

    static var maybeLater: String {
        String(localized: "Maybe later", comment: "Onboarding Projects step: ends the onboarding without creating a project.")
    }

    static var goToHome: String {
        String(localized: "Go to Home", comment: "Onboarding: ends the onboarding and shows the Home.")
    }

    static var connectAnAccount: String {
        String(localized: "Connect an account", comment: "Onboarding Projects step without accounts: goes back to the first connect step.")
    }

    static var buildOneMyself: String {
        String(localized: "Build one myself", comment: "Onboarding project suggestions: starts an empty project instead of a suggestion.")
    }

    static var pickAtLeastOneItem: String {
        String(localized: "Pick at least one item", comment: "Onboarding Link Items step: disabled primary button while no item is checked.")
    }

    static func nextWithCount(_ count: Int) -> String {
        String(localized: "Next · \(StackProjectCopy.itemCount(count))", comment: "Onboarding Link Items step: primary button with the number of checked items, e.g. “Next · 3 items”.")
    }

    static var createProject: String {
        String(localized: "Create Project", comment: "Projects list: empty state button that creates the first project.")
    }

    static var createAnotherProject: String {
        String(localized: "Create another project", comment: "Onboarding project created step: starts another project.")
    }

    // MARK: Progress

    static func progressLabel(step: Int, of total: Int) -> String {
        String(localized: "Progress: step \(step) of \(total)", comment: "Onboarding: VoiceOver label of the progress bar.")
    }

    static func pageLabel(_ page: Int, of total: Int) -> String {
        String(localized: "Page \(page) of \(total)", comment: "Onboarding welcome: VoiceOver label of the page dots.")
    }

    static func stepEyebrow(step: Int, of total: Int, topic: String) -> String {
        String(localized: "Step \(step) of \(total) · \(topic)", comment: "Onboarding connect loop: label above the title, e.g. “Step 2 of 5 · Code”.")
    }

    static func projectEyebrow(step: Int) -> String {
        String(localized: "New project · \(step) of 4", comment: "Onboarding project creation: label above the title, e.g. “New project · 1 of 4”.")
    }

    // MARK: Welcome

    static func welcomeEyebrow(page: Int) -> String {
        let topic: String
        switch page {
        case 1: topic = String(localized: "What it is", comment: "Onboarding welcome page 1: topic of the page.")
        case 2: topic = String(localized: "Your security", comment: "Onboarding welcome page 2: topic of the page.")
        default: topic = String(localized: "Who it is for", comment: "Onboarding welcome page 3: topic of the page.")
        }
        return String(localized: "\(page) of \(OnboardingStep.welcomePageCount) · \(topic)", comment: "Onboarding welcome: label above the title, e.g. “1 of 3 · What it is”.")
    }

    static var welcomeTitle: String {
        String(localized: "Your whole app stack, in one place", comment: "Onboarding welcome page 1: title.")
    }

    static func welcomeMessage(hasCodeHosts: Bool) -> String {
        hasCodeHosts
            ? String(localized: "StackConnect brings your stores, code hosts and analytics together, so you can follow reviews, releases, pipelines and users from your iPhone.", comment: "Onboarding welcome page 1: what the app does.")
            : String(localized: "StackConnect brings your stores and analytics together, so you can follow reviews, releases and users from your iPhone.", comment: "Onboarding welcome page 1: what the app does, when no code host can be added.")
    }

    static var welcomeHomeBullet: String {
        String(localized: "A Home you build from widgets", comment: "Onboarding welcome page 1: bullet about the Home.")
    }

    static var securityTitle: String {
        String(localized: "Your keys stay on your device", comment: "Onboarding welcome page 2: title.")
    }

    static var securityMessage: String {
        String(localized: "StackConnect talks straight to each service. Credentials live in the iOS Keychain, and no StackConnect server sits between you and your data.", comment: "Onboarding welcome page 2: how credentials are kept.")
    }

    static var securityAuditBullet: String {
        String(localized: "Network Audit shows every request the app makes", comment: "Onboarding welcome page 2: bullet about Settings › Network Audit.")
    }

    static var securityOpenSourceBullet: String {
        String(localized: "Open source: anyone can read the code", comment: "Onboarding welcome page 2: bullet about the code being public.")
    }

    static var securityAnalyticsBullet: String {
        String(localized: "Analytics can be turned off in Settings", comment: "Onboarding welcome page 2: bullet about the analytics opt-out.")
    }

    static var audienceTitle: String {
        String(localized: "Made for the whole app team", comment: "Onboarding welcome page 3: title.")
    }

    static var audienceMessage: String {
        String(localized: "Developers, marketing, managers, support and admins each see what matters to them.", comment: "Onboarding welcome page 3: who the app is for.")
    }

    // MARK: Profile

    static var profileTitle: String {
        String(localized: "What do you do?", comment: "Onboarding profile step: title.")
    }

    static var profileMessage: String {
        String(localized: "We'll suggest a Home for your role. You can change it any time.", comment: "Onboarding profile step: explanation under the title.")
    }

    // MARK: Connect

    static func categoryTopic(_ category: AccountCategory) -> String {
        switch category {
        case .code:
            return String(localized: "onboarding.connect.topic.code", defaultValue: "Code", comment: "Onboarding connect loop: topic of the code hosts step.")
        case .stores:
            return String(localized: "onboarding.connect.topic.stores", defaultValue: "Mobile", comment: "Onboarding connect loop: topic of the app stores step.")
        case .growth:
            return String(localized: "onboarding.connect.topic.growth", defaultValue: "Analytics", comment: "Onboarding connect loop: topic of the Firebase step.")
        }
    }

    static func connectTitle(_ category: AccountCategory) -> String {
        switch category {
        case .code:   return String(localized: "Connect your code", comment: "Onboarding connect loop: title of the code hosts step.")
        case .stores: return String(localized: "Connect your stores", comment: "Onboarding connect loop: title of the app stores step.")
        case .growth: return String(localized: "Connect your analytics", comment: "Onboarding connect loop: title of the Firebase step.")
        }
    }

    /// The stores step never names the stores (App Review: say "mobile").
    static func connectMessage(_ category: AccountCategory) -> String {
        switch category {
        case .code:
            return String(localized: "Follow pipelines, pull requests and releases from your code hosts.", comment: "Onboarding connect loop: explanation of the code hosts step.")
        case .stores:
            return String(localized: "See apps, builds, reviews and releases from your mobile stores.", comment: "Onboarding connect loop: explanation of the app stores step.")
        case .growth:
            return String(localized: "Track users, realtime activity and stability from Firebase.", comment: "Onboarding connect loop: explanation of the Firebase step.")
        }
    }

    static var addAnotherTitle: String {
        String(localized: "Add another account?", comment: "Onboarding connect loop: title once an account of the step was connected.")
    }

    static func addAnotherMessage(count: Int) -> String {
        count == 1
            ? String(localized: "You connected 1 account here. Add more, from the same provider or another, or continue.", comment: "Onboarding connect loop: once one account was connected.")
            : String(localized: "You connected \(count) accounts here. Add more, from the same provider or another, or continue.", comment: "Onboarding connect loop: once several accounts were connected.")
    }

    static var chooseProvider: String {
        String(localized: "Choose a provider", comment: "Onboarding connect loop: header of the providers list.")
    }

    // MARK: Restore from a backup

    /// Welcome page 1's secondary button (flag `fullBackup`).
    static var restoreFromBackup: String {
        String(localized: "onboarding.welcome.restoreBackup", defaultValue: "Already a user: restore from a backup",
               comment: "Onboarding welcome page 1: secondary button that imports a StackConnect backup from another iPhone.")
    }

    /// The header of a connect loop's accounts that came from a backup.
    static func fromBackup(count: Int) -> String {
        String(localized: "onboarding.fromBackup.count", defaultValue: "From backup · \(count)",
               comment: "Onboarding: header of the accounts or projects restored from a backup; the argument is how many.")
    }

    static var connectFromBackupMessage: String {
        String(localized: "onboarding.connect.fromBackupMessage", defaultValue: "These came from your backup and are already syncing. Add others or continue.",
               comment: "Onboarding connect loop: message when accounts of this category came from a backup.")
    }

    static var projectsBackTitle: String {
        String(localized: "onboarding.projects.backTitle", defaultValue: "Your projects are back",
               comment: "Onboarding Projects step: title when projects came from a backup.")
    }

    static var projectsBackMessage: String {
        String(localized: "onboarding.projects.backMessage", defaultValue: "Each one has its dashboard. Items of accounts still syncing show up once they finish.",
               comment: "Onboarding Projects step: message when projects came from a backup.")
    }

    static var addAnother: String {
        String(localized: "onboarding.connect.addAnother", defaultValue: "Add another", comment: "Onboarding connect loop: header of the providers list once an account was connected.")
    }

    static var syncing: String {
        String(localized: "onboarding.account.syncing", defaultValue: "Syncing", comment: "Onboarding connect loop: an account just connected is syncing.")
    }

    static var synced: String {
        String(localized: "onboarding.account.synced", defaultValue: "Synced", comment: "Onboarding connect loop: an account's first sync finished.")
    }

    static var syncFailed: String {
        String(localized: "onboarding.account.syncFailed", defaultValue: "Sync failed", comment: "Onboarding connect loop: an account's first sync failed.")
    }

    static var retrySync: String {
        String(localized: "onboarding.account.retry", defaultValue: "Retry", comment: "Onboarding connect loop: runs a failed first sync again.")
    }

    static var waitingForSync: String {
        String(localized: "Your accounts are still syncing…", comment: "Onboarding: hint above the disabled Continue and Skip while the accounts just connected finish their first sync.")
    }

    static var syncingAccounts: String {
        String(localized: "Syncing your accounts…", comment: "Onboarding Projects step: disabled button while the accounts just connected finish their first sync.")
    }

    // MARK: Projects intro

    static var projectsTitle: String {
        String(localized: "Group everything by product", comment: "Onboarding Projects step: title.")
    }

    static func projectsMessage(hasGooglePlay: Bool) -> String {
        hasGooglePlay
            ? String(localized: "A project puts one product's pieces together: its iOS and Android apps, its Firebase project and its repositories, whatever account they come from. Each project gets its own dashboard.", comment: "Onboarding Projects step: what a project is.")
            : String(localized: "A project puts one product's pieces together: its iOS app, its Firebase project and its repositories, whatever account they come from. Each project gets its own dashboard.", comment: "Onboarding Projects step: what a project is, when Google Play accounts can't be added.")
    }

    static var projectsExampleTitle: String {
        String(localized: "Example: Checkout app", comment: "Onboarding Projects step: title of the example project card.")
    }

    static var exampleIOSApp: String {
        String(localized: "iOS app", comment: "Onboarding Projects step: example item chip.")
    }

    static var exampleAndroidApp: String {
        String(localized: "Android app", comment: "Onboarding Projects step: example item chip.")
    }

    static var exampleFirebaseProject: String {
        String(localized: "Firebase project", comment: "Onboarding Projects step: example item chip.")
    }

    static var exampleRepositories: String {
        String(localized: "2 repositories", comment: "Onboarding Projects step: example item chip.")
    }

    static var projectsNeedAccount: String {
        String(localized: "You can create projects once you connect an account.", comment: "Onboarding Projects step: shown when no account is connected.")
    }

    // MARK: Project creation

    static var suggestionsTitle: String {
        String(localized: "Start from what you have", comment: "Onboarding project suggestions: title.")
    }

    static var suggestionsMessage: String {
        String(localized: "These items look like the same product across your accounts: same bundle ID, the bundle ID registered in a Firebase project, or a similar name. Pick one to start from.", comment: "Onboarding project suggestions: explanation.")
    }

    static var suggestionsSectionTitle: String {
        String(localized: "Suggestions:", comment: "Onboarding project suggestions: section title above the suggested product cards.")
    }

    static var noSuggestions: String {
        String(localized: "No matching items found across your accounts. Build the project yourself: you pick its items in the next steps.", comment: "Onboarding project suggestions: nothing matched.")
    }

    static var nameTitle: String {
        String(localized: "Name your project", comment: "Onboarding project name step: title.")
    }

    static var nameField: String {
        String(localized: "Name", comment: "Account wizard review: the account name field.")
    }

    static var namePlaceholder: String {
        String(localized: "Project Name", comment: "Projects: placeholder of the project name field.")
    }

    static var colorField: String {
        String(localized: "Color", comment: "Projects: title of the project color picker.")
    }

    static var noEnvironments: String {
        String(localized: "A project has no environments. To keep production and staging apart, create two projects.", comment: "Onboarding project name step: footnote.")
    }

    static var itemsTitle: String {
        String(localized: "Link items", comment: "Onboarding Link Items step: title.")
    }

    static var itemsMessage: String {
        String(localized: "Apps, Firebase projects and repositories from any of your accounts. An item can belong to more than one project.", comment: "Onboarding Link Items step: explanation.")
    }

    static var noItems: String {
        String(localized: "No items yet. Your accounts are still syncing, or have no apps, projects or repositories.", comment: "Onboarding Link Items step: no linkable item.")
    }

    static var suggestedItems: String {
        String(localized: "onboarding.project.items.suggested", defaultValue: "Suggested", comment: "Onboarding Link Items step: header of the items of the suggestion the project started from.")
    }

    /// Review: the name field was emptied (Create waits for a name).
    static var nameRequired: String {
        String(localized: "Enter a name for the project.", comment: "Projects: the project editor was saved without a name.")
    }

    // MARK: App lock

    /// Topic of the app lock step's eyebrow ("Step 6 of 6 · Security").
    static var securityTopic: String {
        String(localized: "Security", comment: "Settings: header of a Security section.")
    }

    static func appLockTitle(_ biometry: AppLockBiometry) -> String {
        switch biometry {
        case .faceID:
            return String(localized: "onboarding.appLock.title.faceID", defaultValue: "Protect StackConnect with Face ID", comment: "Onboarding app lock step: title on a device with Face ID.")
        case .touchID:
            return String(localized: "onboarding.appLock.title.touchID", defaultValue: "Protect StackConnect with Touch ID", comment: "Onboarding app lock step: title on a device with Touch ID.")
        case .opticID:
            return String(localized: "onboarding.appLock.title.opticID", defaultValue: "Protect StackConnect with Optic ID", comment: "Onboarding app lock step: title on a device with Optic ID.")
        case .passcode:
            return String(localized: "onboarding.appLock.title.passcode", defaultValue: "Protect StackConnect with your passcode", comment: "Onboarding app lock step: title on a device without biometrics (the device passcode).")
        }
    }

    static func appLockMessage(_ biometry: AppLockBiometry) -> String {
        switch biometry {
        case .faceID:
            return String(localized: "onboarding.appLock.message.faceID", defaultValue: "StackConnect locks when you leave it and Face ID unlocks it, so your keys and data stay private.", comment: "Onboarding app lock step: what the lock does, on a device with Face ID.")
        case .touchID:
            return String(localized: "onboarding.appLock.message.touchID", defaultValue: "StackConnect locks when you leave it and Touch ID unlocks it, so your keys and data stay private.", comment: "Onboarding app lock step: what the lock does, on a device with Touch ID.")
        case .opticID:
            return String(localized: "onboarding.appLock.message.opticID", defaultValue: "StackConnect locks when you leave it and Optic ID unlocks it, so your keys and data stay private.", comment: "Onboarding app lock step: what the lock does, on a device with Optic ID.")
        case .passcode:
            return String(localized: "onboarding.appLock.message.passcode", defaultValue: "StackConnect locks when you leave it and your device passcode unlocks it, so your keys and data stay private.", comment: "Onboarding app lock step: what the lock does, on a device without biometrics.")
        }
    }

    static func turnOnAppLock(_ biometry: AppLockBiometry) -> String {
        switch biometry {
        case .faceID:
            return String(localized: "onboarding.appLock.turnOn.faceID", defaultValue: "Turn On Face ID", comment: "Onboarding app lock step: primary button on a device with Face ID.")
        case .touchID:
            return String(localized: "onboarding.appLock.turnOn.touchID", defaultValue: "Turn On Touch ID", comment: "Onboarding app lock step: primary button on a device with Touch ID.")
        case .opticID:
            return String(localized: "onboarding.appLock.turnOn.opticID", defaultValue: "Turn On Optic ID", comment: "Onboarding app lock step: primary button on a device with Optic ID.")
        case .passcode:
            return String(localized: "onboarding.appLock.turnOn.passcode", defaultValue: "Turn On Passcode Lock", comment: "Onboarding app lock step: primary button on a device without biometrics (lock with the device passcode).")
        }
    }

    static var appLockEnabled: String {
        String(localized: "onboarding.appLock.enabled", defaultValue: "App lock is on", comment: "Onboarding app lock step: short confirmation after the lock was turned on, before the Home.")
    }

    static var appLockCancelled: String {
        String(localized: "onboarding.appLock.cancelled", defaultValue: "The lock wasn’t turned on. Try again, or tap Not now.", comment: "Onboarding app lock step: the confirmation prompt was cancelled.")
    }

    static var appLockFailed: String {
        String(localized: "onboarding.appLock.failed", defaultValue: "Couldn’t confirm it’s you. Try again, or tap Not now.", comment: "Onboarding app lock step: the confirmation prompt failed.")
    }

    static var addedByYou: String {
        String(localized: "onboarding.project.items.addedByYou", defaultValue: "Added by you", comment: "Onboarding Link Items step: header of the items the user checked that are not in Suggested.")
    }

    static var allItems: String {
        String(localized: "onboarding.project.items.all", defaultValue: "All items", comment: "Onboarding Link Items step: header of the store rows (App Store Connect, Google Play, Firebase, Code) that open their items.")
    }

    /// A store row of Link Items: "3 of 42 selected", or "42 items" when none is checked.
    static func providerSummary(selected: Int, of total: Int) -> String {
        guard selected > 0 else { return StackProjectCopy.itemCount(total) }
        return String(localized: "\(selected) of \(total) selected", comment: "Onboarding Link Items step: a store row, how many of its items are checked, e.g. “3 of 42 selected”.")
    }

    static var providerItemsMessage: String {
        String(localized: "Grouped by the account or organization they come from. What you check here is kept when you go back.", comment: "Onboarding Link Items, a store's items: explanation under the store's name.")
    }

    static var searchItems: String {
        String(localized: "Search by name or identifier", comment: "Onboarding Link Items, a store's items: search field prompt (app name, bundle ID, package name, project ID or repository).")
    }

    static func noMatchingItems(_ query: String) -> String {
        String(localized: "No items match “\(query)”.", comment: "Onboarding Link Items, a store's items: the search matched nothing.")
    }

    static var selectAll: String {
        String(localized: "onboarding.project.items.selectAll", defaultValue: "Select all", comment: "Onboarding Link Items, a store's items: checks every item of a company (section header button).")
    }

    static var deselectAll: String {
        String(localized: "onboarding.project.items.deselectAll", defaultValue: "Deselect all", comment: "Onboarding Link Items, a store's items: unchecks every item of a company (section header button).")
    }

    static func selectAllLabel(_ company: String) -> String {
        String(localized: "Select all items of \(company)", comment: "Onboarding Link Items, a store's items: VoiceOver label of Select all, with the company (account or organization) name.")
    }

    static func deselectAllLabel(_ company: String) -> String {
        String(localized: "Deselect all items of \(company)", comment: "Onboarding Link Items, a store's items: VoiceOver label of Deselect all, with the company (account or organization) name.")
    }

    static var doneTitle: String {
        String(localized: "onboarding.project.items.done", defaultValue: "Done", comment: "Onboarding Link Items, a store's items: primary button, back to Link Items with the checked items.")
    }

    static var reviewTitle: String {
        String(localized: "onboarding.project.review.title", defaultValue: "Review", comment: "Onboarding project review step: title (check the project before creating it).")
    }

    static var reviewFootnote: String {
        String(localized: "The project gets its own dashboard and release timeline. You can add or remove items later in the project's settings.", comment: "Onboarding project review step: footnote.")
    }

    static var createFailed: String {
        String(localized: "Couldn't create the project. Try again.", comment: "Onboarding project review step: the project could not be saved.")
    }

    static func projectReady(_ name: String) -> String {
        String(localized: "\(name) is ready", comment: "Onboarding project created step: title; the placeholder is the project's name.")
    }

    static var projectReadyMessage: String {
        String(localized: "Find it in Projects. Have another product? Create its project now.", comment: "Onboarding project created step: explanation.")
    }
}
