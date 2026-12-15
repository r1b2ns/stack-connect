import Foundation

/// The account deletion screen's words. Never names the push relay's host:
/// it is "StackConnect's push service".
enum AccountDeletionCopy {

    // MARK: - Header

    static func deletingTitle(_ name: String) -> String {
        String(localized: "Deleting \(name)", comment: "Account deletion screen: title while an account is being deleted. The placeholder is the account's name.")
    }

    static var resettingTitle: String {
        String(localized: "Resetting StackConnect", comment: "Account deletion screen (Delete All Accounts): title of the last phase, after every account was deleted.")
    }

    static var resettingSubtitle: String {
        String(localized: "Settings, Home and onboarding", comment: "Account deletion screen (Delete All Accounts): subtitle of the last phase, what is reset.")
    }

    static func allAccountsEyebrow(_ current: Int, of total: Int) -> String {
        String(localized: "Deleting all accounts · \(current) of \(total)", comment: "Account deletion screen (Delete All Accounts): small heading above the title, which account of how many is being deleted. Shown in capitals.")
    }

    static func stepCounter(_ current: Int, of total: Int) -> String {
        String(localized: "Step \(current) of \(total)", comment: "Account deletion screen: which step of how many is running.")
    }

    static var lockedFooter: String {
        String(localized: "StackConnect is locked until this finishes. Keep the app open.", comment: "Account deletion screen: footer while the deletion runs and the app takes no input.")
    }

    // MARK: - Accounts (Delete All Accounts)

    static var accountDeleted: String {
        String(localized: "Deleted", comment: "Account deletion screen (Delete All Accounts): status of an account already deleted.")
    }

    static var accountWaiting: String {
        String(localized: "Waiting", comment: "Account deletion screen (Delete All Accounts): status of an account not deleted yet.")
    }

    // MARK: - Steps

    static func title(of step: AccountDeletionStep, providerType: ProviderType, signOut: AccountDeletionPlan.SignOut?) -> String {
        switch step {
        case .preparing:
            return String(localized: "Preparing", comment: "Account deletion step: reading what belongs to the account before deleting anything.")
        case .removingItems:
            switch providerType {
            case .apple:
                return String(localized: "Removing apps and versions", comment: "Account deletion step (App Store Connect): the account's apps and versions are deleted from the device.")
            case .github, .gitlab, .azureDevOps:
                return String(localized: "Removing repositories", comment: "Account deletion step (code host): the account's repositories are deleted from the device.")
            case .googlePlay, .firebase:
                return String(localized: "Removing apps", comment: "Account deletion step (Google Play): the account's apps are deleted from the device.")
            }
        case .clearingCache:
            return String(localized: "Clearing cached data", comment: "Account deletion step: the account's cached data is deleted from the device.")
        case .unlinkingProjects:
            return String(localized: "Unlinking from projects", comment: "Account deletion step: the account's items are removed from every project (the projects stay).")
        case .turningOffPush:
            return String(localized: "Turning off push notifications", comment: "Account deletion step: the account's push webhooks are removed.")
        case .removingAccount:
            return String(localized: "Removing the account", comment: "Account deletion step: the account itself is deleted from the device.")
        case .deletingCredentials:
            if providerType.codeHost != nil {
                return String(localized: "Deleting the token from the Keychain", comment: "Account deletion step (code host): the account's access token is deleted from the Keychain.")
            }
            return String(localized: "Deleting the key from the Keychain", comment: "Account deletion step: the account's key is deleted from the Keychain.")
        case .signingOut:
            if signOut == .appleId {
                return String(localized: "Signing out of the Apple ID", comment: "Account deletion step: the Apple ID's session is removed because no other account uses it.")
            }
            return String(localized: "Signing out of Google", comment: "Account deletion step: the Google login is signed out because no other account uses it.")
        }
    }

    static func detail(of step: AccountDeletionStep, providerType: ProviderType, plan: AccountDeletionPlan?) -> String? {
        switch step {
        case .preparing:
            return String(localized: "Reading what belongs to this account", comment: "Account deletion step detail of Preparing.")
        case .removingItems:
            guard let plan else { return nil }
            switch providerType {
            case .apple:
                return [appsCount(plan.itemCount), versionsCount(plan.versionCount)].joined(separator: ", ")
            case .github, .gitlab, .azureDevOps:
                let repositories = repositoriesCount(plan.itemCount)
                return String(localized: "\(repositories) and their cached summaries", comment: "Account deletion step detail (code host). The placeholder is a count of repositories, e.g. 38 repositories.")
            case .googlePlay, .firebase:
                return appsCount(plan.itemCount)
            }
        case .clearingCache:
            switch providerType {
            case .apple:
                return String(localized: "Reviews, builds and certificates", comment: "Account deletion step detail (App Store Connect): what cached data is cleared.")
            case .googlePlay:
                return String(localized: "Store listings, tracks, reviews and users", comment: "Account deletion step detail (Google Play): what cached data is cleared.")
            case .github, .gitlab, .azureDevOps:
                return String(localized: "Pending reviews, viewed files and Today snapshots", comment: "Account deletion step detail (code host): what cached data is cleared.")
            case .firebase:
                return String(localized: "Today snapshots and saved records", comment: "Account deletion step detail (Firebase): what cached data is cleared.")
            }
        case .unlinkingProjects:
            return String(localized: "Projects stay, with their other items", comment: "Account deletion step detail: projects are kept, only this account's items leave them.")
        case .turningOffPush:
            return pushDetail(host: pushHostName(for: providerType))
        case .signingOut:
            return String(localized: "No other account uses this sign-in", comment: "Account deletion step detail: why the sign-in goes with the account.")
        case .removingAccount, .deletingCredentials:
            return nil
        }
    }

    static func pushDetail(host: String) -> String {
        String(localized: "Webhooks on \(host) and on StackConnect's push service", comment: "Account deletion step detail: where the push webhooks are removed. The placeholder is the provider, e.g. GitHub.")
    }

    static func pushWarningDetail(host: String) -> String {
        String(localized: "Some webhooks couldn't be removed on \(host)", comment: "Account deletion step detail when a webhook stayed on the provider. The placeholder is the provider, e.g. GitHub.")
    }

    /// Where a provider's push hooks live (Google Play: the Pub/Sub
    /// subscription, on Google Cloud).
    static func pushHostName(for providerType: ProviderType) -> String {
        providerType == .googlePlay ? "Google Cloud" : providerType.displayName
    }

    static var resetClearingTitle: String {
        String(localized: "Clearing data, settings and caches", comment: "Account deletion screen (Delete All Accounts): step of the last phase, everything else the app stored is deleted.")
    }

    static var resetRestartingTitle: String {
        String(localized: "Restarting StackConnect", comment: "Account deletion screen (Delete All Accounts): step of the last phase, the app starts over as freshly installed.")
    }

    static func appsCount(_ count: Int) -> String {
        String(localized: "\(count) apps", comment: "Account deletion: a number of apps (plural).")
    }

    static func versionsCount(_ count: Int) -> String {
        String(localized: "\(count) versions", comment: "Account deletion: a number of App Store versions (plural).")
    }

    static func repositoriesCount(_ count: Int) -> String {
        String(localized: "\(count) repositories", comment: "Account deletion: a number of code repositories (plural).")
    }

    // MARK: - States (VoiceOver)

    static func stateDescription(_ state: AccountDeletionStepState) -> String {
        switch state {
        case .pending:
            return accountWaiting
        case .active:
            return String(localized: "In progress", comment: "Account deletion step state (VoiceOver): running now.")
        case .done:
            return String(localized: "Done")
        case .warning:
            return String(localized: "Needs attention", comment: "Account deletion step state (VoiceOver): finished, but something couldn't be removed.")
        case .failed:
            return String(localized: "Failed")
        }
    }

    // MARK: - End states

    static func deletedTitle(_ name: String) -> String {
        String(localized: "\(name) was deleted", comment: "Account deletion screen: title once the account was deleted. The placeholder is the account's name.")
    }

    static func deletedWithWarningTitle(_ name: String) -> String {
        String(localized: "\(name) was deleted, with something to check", comment: "Account deletion screen: title once the account was deleted but a webhook stayed on the provider. The placeholder is the account's name.")
    }

    static func failedTitle(_ name: String) -> String {
        String(localized: "Couldn't delete \(name)", comment: "Account deletion screen: title when the account couldn't be deleted. The placeholder is the account's name.")
    }

    static var allDeletedTitle: String {
        String(localized: "All accounts were deleted", comment: "Account deletion screen (Delete All Accounts): title once everything was deleted.")
    }

    static var allDeletedWithWarningTitle: String {
        String(localized: "All accounts were deleted, with something to check", comment: "Account deletion screen (Delete All Accounts): title once everything was deleted but a webhook stayed on a provider.")
    }

    static var resetFailedTitle: String {
        String(localized: "Couldn't reset StackConnect", comment: "Account deletion screen (Delete All Accounts): title when some data couldn't be deleted.")
    }

    static func deletedBody(provider: String) -> String {
        String(localized: "Nothing of it is left on this iPhone. Your account on \(provider) is not changed.", comment: "Account deletion screen: text once the account was deleted. The placeholder is the provider, e.g. GitHub.")
    }

    static var accountKeptBody: String {
        String(localized: "Its cached data was cleared, but the account and its credentials are still on this iPhone, so it keeps working. Try again, or close and try later.", comment: "Account deletion screen: text when the account itself couldn't be deleted.")
    }

    static var nothingDeletedBody: String {
        String(localized: "Its data couldn't be read, so nothing was deleted. Try again, or close and try later.", comment: "Account deletion screen: text when the deletion stopped before deleting anything.")
    }

    static var allDeletedBody: String {
        String(localized: "StackConnect is back to how it was when you installed it.", comment: "Account deletion screen (Delete All Accounts): text once everything was deleted.")
    }

    static var resetFailedBody: String {
        String(localized: "Some data couldn't be deleted from this iPhone. Try again, or close and try later.", comment: "Account deletion screen (Delete All Accounts): text when the store couldn't be emptied.")
    }

    // MARK: - Summary

    static var appsRemoved: String {
        String(localized: "Apps removed", comment: "Account deletion summary row label: how many apps were removed.")
    }

    static var repositoriesRemoved: String {
        String(localized: "Repositories removed", comment: "Account deletion summary row label: how many repositories were removed.")
    }

    static var appsAndRepositoriesRemoved: String {
        String(localized: "Apps and repositories removed", comment: "Account deletion summary row label (Delete All Accounts): how many apps and repositories were removed.")
    }

    static var projectLinksRemoved: String {
        String(localized: "Project links removed", comment: "Account deletion summary row label: how many project items were removed.")
    }

    static var pushWebhooksRemoved: String {
        String(localized: "Push webhooks removed", comment: "Account deletion summary row label: how many push webhooks were removed.")
    }

    static var accountsDeleted: String {
        String(localized: "Accounts deleted", comment: "Account deletion summary row label (Delete All Accounts): how many accounts were deleted.")
    }

    static var credentials: String {
        String(localized: "Credentials")
    }

    static var deleted: String { accountDeleted }

    static var kept: String {
        String(localized: "Kept", comment: "Account deletion summary row value: the credentials stay in the Keychain.")
    }

    static var cachedData: String {
        String(localized: "Cached data", comment: "Account deletion summary row label (failure): the account's cached data.")
    }

    static var cleared: String {
        String(localized: "Cleared", comment: "Account deletion summary row value (failure): the cached data was deleted.")
    }

    static var account: String {
        String(localized: "Account")
    }

    static var stillHere: String {
        String(localized: "Still here", comment: "Account deletion summary row value (failure): the account was not deleted.")
    }

    static func partialCount(_ removed: Int, of total: Int) -> String {
        String(localized: "\(removed) of \(total)")
    }

    // MARK: - Leftover webhooks

    static func leftoverMessage(_ leftover: AccountDeletionLeftover, host: String, isCodeHost: Bool) -> String {
        guard isCodeHost else {
            return String(localized: "Push notifications for \(leftover.name) couldn't be turned off on \(host). Turn them off there to stop them.", comment: "Account deletion screen: a webhook stayed on App Store Connect or Google Cloud. Placeholders: the app or account name, then the provider.")
        }
        if leftover.isDisconnected {
            return String(localized: "A webhook on \(host) couldn't be removed (\(leftover.name)). It no longer reaches StackConnect. To remove it, open the repository's Settings › Webhooks.", comment: "Account deletion screen: a repository webhook stayed on the code host. Placeholders: the code host, e.g. GitHub, then the repository, e.g. owner/repo.")
        }
        return String(localized: "A webhook on \(host) couldn't be removed (\(leftover.name)). To remove it, open the repository's Settings › Webhooks.", comment: "Account deletion screen: a repository webhook stayed on the code host and may still deliver. Placeholders: the code host, e.g. GitHub, then the repository, e.g. owner/repo.")
    }

    static func openLeftover(_ name: String, host: String) -> String {
        String(localized: "Open \(name) on \(host)", comment: "Account deletion screen: link to the repository's webhook settings. Placeholders: the repository, e.g. owner/repo, then the code host, e.g. GitHub.")
    }

    // MARK: - Buttons

    static var done: String { String(localized: "Done") }
    static var tryAgain: String { String(localized: "Try Again") }
    static var close: String { String(localized: "Close") }
    static var startOver: String {
        String(localized: "Start Over", comment: "Account deletion screen (Delete All Accounts): closes the screen once the app was reset; the onboarding shows next.")
    }
}
