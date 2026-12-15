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

    // MARK: Paywall

    static var paywallTitle: String {
        String(localized: "push.onb.paywall.title", defaultValue: "StackConnect Push",
               comment: "Onboarding push paywall: title, the subscription's name. Keep it as is.")
    }

    static var perks: [String] {
        [
            String(localized: "push.onb.paywall.perk.live", defaultValue: "CI/CD runs live on the Lock Screen and Dynamic Island",
                   comment: "Onboarding push paywall: what the subscription includes."),
            String(localized: "push.onb.paywall.perk.alerts", defaultValue: "Real-time alerts: reviews, approvals, builds, revenue",
                   comment: "Onboarding push paywall: what the subscription includes."),
            String(localized: "push.onb.paywall.perk.review", defaultValue: "App Store review status as a Live Activity",
                   comment: "Onboarding push paywall: what the subscription includes."),
            String(localized: "push.onb.paywall.perk.devices", defaultValue: "On every device signed in with your Apple ID",
                   comment: "Onboarding push paywall: what the subscription includes (no device limit).")
        ]
    }

    static func planName(_ plan: PushSubscriptionPlan) -> String {
        switch plan {
        case .yearly:
            return String(localized: "push.onb.plan.yearly", defaultValue: "Yearly", comment: "Onboarding push paywall: the yearly plan's name.")
        case .monthly:
            return String(localized: "push.onb.plan.monthly", defaultValue: "Monthly", comment: "Onboarding push paywall: the monthly plan's name.")
        }
    }

    /// "14 days free, then US$ 9.99/year" / "US$ 0.83/month, billed yearly".
    static func planDetail(_ product: PushSubscriptionProduct, trialDays: Int?) -> String {
        switch (product.plan, trialDays) {
        case (.yearly, let days?):
            return String(localized: "push.onb.plan.yearly.trial", defaultValue: "\(days) days free, then \(product.displayPrice)/year",
                          comment: "Onboarding push paywall: yearly plan with a free trial. Arguments: trial days, yearly price.")
        case (.monthly, let days?):
            return String(localized: "push.onb.plan.monthly.trial", defaultValue: "\(days) days free, then \(product.displayPrice)/month",
                          comment: "Onboarding push paywall: monthly plan with a free trial. Arguments: trial days, monthly price.")
        case (.yearly, nil):
            let perMonth = product.monthlyEquivalent ?? product.displayPrice
            return String(localized: "push.onb.plan.yearly.noTrial", defaultValue: "\(perMonth)/month, billed yearly",
                          comment: "Onboarding push paywall: yearly plan without trial. Argument: the yearly price divided by 12.")
        case (.monthly, nil):
            return String(localized: "push.onb.plan.monthly.noTrial", defaultValue: "Billed monthly",
                          comment: "Onboarding push paywall: monthly plan without trial.")
        }
    }

    /// "Save 16%".
    static func saveBadge(_ percent: String) -> String {
        String(localized: "push.onb.plan.save", defaultValue: "Save \(percent)",
               comment: "Onboarding push paywall: badge of the yearly plan. Argument: a formatted percentage such as 16%.")
    }

    /// App Review 3.1.2: price, period and auto-renewal, then "the rest is free".
    static func renewal(_ product: PushSubscriptionProduct, trialDays: Int?) -> String {
        let price = product.displayPrice
        let terms: String
        switch (product.plan, trialDays) {
        case (.yearly, let days?):
            terms = String(localized: "push.onb.renew.yearly.trial", defaultValue: "\(price) per year after a \(days)-day free trial. Renews automatically until you cancel in Settings › Apple ID › Subscriptions, at least 24 hours before the period ends.",
                           comment: "Onboarding push paywall: renewal terms (App Store rule). Arguments: yearly price, trial days. 'Settings › Apple ID › Subscriptions' is the iOS path.")
        case (.monthly, let days?):
            terms = String(localized: "push.onb.renew.monthly.trial", defaultValue: "\(price) per month after a \(days)-day free trial. Renews automatically until you cancel in Settings › Apple ID › Subscriptions, at least 24 hours before the period ends.",
                           comment: "Onboarding push paywall: renewal terms (App Store rule). Arguments: monthly price, trial days.")
        case (.yearly, nil):
            terms = String(localized: "push.onb.renew.yearly", defaultValue: "\(price) per year. Renews automatically until you cancel in Settings › Apple ID › Subscriptions, at least 24 hours before the period ends.",
                           comment: "Onboarding push paywall: renewal terms (App Store rule). Argument: yearly price.")
        case (.monthly, nil):
            terms = String(localized: "push.onb.renew.monthly", defaultValue: "\(price) per month. Renews automatically until you cancel in Settings › Apple ID › Subscriptions, at least 24 hours before the period ends.",
                           comment: "Onboarding push paywall: renewal terms (App Store rule). Argument: monthly price.")
        }
        return terms + " " + String(localized: "push.onb.renew.restFree", defaultValue: "Everything else in StackConnect stays free.",
                                    comment: "Onboarding push paywall: after the renewal terms.")
    }

    static func startTrial(days: Int) -> String {
        String(localized: "push.onb.paywall.startTrial", defaultValue: "Start \(days)-Day Free Trial",
               comment: "Onboarding push paywall: primary button when a free trial is offered. Argument: trial days.")
    }

    static var subscribe: String {
        String(localized: "push.onb.paywall.subscribe", defaultValue: "Subscribe",
               comment: "Onboarding push paywall: primary button without a free trial.")
    }

    static var notNow: String {
        String(localized: "push.onb.paywall.notNow", defaultValue: "Not now",
               comment: "Onboarding push paywall: secondary button; the onboarding goes on without push.")
    }

    static var redeemCode: String {
        String(localized: "push.onb.paywall.redeem", defaultValue: "Redeem Code",
               comment: "Onboarding push paywall: link that opens the App Store's offer code sheet.")
    }

    static var restorePurchases: String {
        String(localized: "push.onb.paywall.restore", defaultValue: "Restore Purchases",
               comment: "Onboarding push paywall: link that restores a subscription bought before.")
    }

    static var termsOfUse: String {
        String(localized: "push.onb.paywall.terms", defaultValue: "Terms of Use",
               comment: "Onboarding push paywall: link to the terms (Apple's standard license agreement).")
    }

    static var privacyPolicy: String {
        String(localized: "push.onb.paywall.privacy", defaultValue: "Privacy Policy",
               comment: "Onboarding push paywall: link to the privacy policy.")
    }

    static var purchasePending: String {
        String(localized: "push.onb.paywall.pending", defaultValue: "Waiting for approval. Push turns on once the purchase is approved.",
               comment: "Onboarding push paywall: the purchase waits for approval (Ask to Buy).")
    }

    static var purchaseFailed: String {
        String(localized: "push.onb.paywall.failed", defaultValue: "The App Store couldn’t complete the purchase. Try again.",
               comment: "Onboarding push paywall: the purchase failed.")
    }

    static var purchaseNotAllowed: String {
        String(localized: "push.onb.paywall.notAllowed", defaultValue: "Purchases aren’t allowed on this device.",
               comment: "Onboarding push paywall: Screen Time or a profile blocks purchases.")
    }

    static var nothingToRestore: String {
        String(localized: "push.onb.paywall.nothingToRestore", defaultValue: "No StackConnect Push subscription was found for this Apple ID.",
               comment: "Onboarding push paywall: Restore Purchases found nothing.")
    }

    static var restoreFailed: String {
        String(localized: "push.onb.paywall.restoreFailed", defaultValue: "Purchases couldn’t be restored. Try again.",
               comment: "Onboarding push paywall: Restore Purchases failed.")
    }

    static var redeemFailed: String {
        String(localized: "push.onb.paywall.redeemFailed", defaultValue: "The code sheet couldn’t open. Try again.",
               comment: "Onboarding push paywall: the App Store's offer code sheet failed.")
    }

    // MARK: Already subscribed

    static var alreadySubscribed: String {
        String(localized: "push.onb.owned.eyebrow", defaultValue: "Already subscribed",
               comment: "Onboarding push: eyebrow (shown uppercased) when a StackConnect Push subscription already exists.")
    }

    static var ownedTitle: String {
        String(localized: "push.onb.owned.title", defaultValue: "You already have StackConnect Push",
               comment: "Onboarding push: title in place of the paywall when the subscription already exists.")
    }

    /// "US$ 9.99 per year".
    static func pricePerPeriod(_ product: PushSubscriptionProduct) -> String {
        switch product.plan {
        case .yearly:
            return String(localized: "push.onb.owned.perYear", defaultValue: "\(product.displayPrice) per year",
                          comment: "Onboarding push: a price per year. Argument: price.")
        case .monthly:
            return String(localized: "push.onb.owned.perMonth", defaultValue: "\(product.displayPrice) per month",
                          comment: "Onboarding push: a price per month. Argument: price.")
        }
    }

    /// "US$ 9.99/year".
    static func priceSlashPeriod(_ product: PushSubscriptionProduct) -> String {
        switch product.plan {
        case .yearly:
            return String(localized: "push.onb.owned.slashYear", defaultValue: "\(product.displayPrice)/year",
                          comment: "Onboarding push: a price per year, short. Argument: price.")
        case .monthly:
            return String(localized: "push.onb.owned.slashMonth", defaultValue: "\(product.displayPrice)/month",
                          comment: "Onboarding push: a price per month, short. Argument: price.")
        }
    }

    static func ownedBody(_ entitlement: PushEntitlement, product: PushSubscriptionProduct) -> String {
        let renewal = pricePerPeriod(product)
        switch entitlement.source {
        case .offerCode:
            if let months = entitlement.freeMonths {
                return String(localized: "push.onb.owned.code", defaultValue: "Your code gave you \(months) months free. After that it renews at \(renewal) unless you cancel in Settings › Apple ID › Subscriptions.",
                              comment: "Onboarding push, already subscribed with an offer code. Arguments: free months, price per period.")
            }
            return String(localized: "push.onb.owned.codeNoMonths", defaultValue: "Your code gave you StackConnect Push for free. After that it renews at \(renewal) unless you cancel in Settings › Apple ID › Subscriptions.",
                          comment: "Onboarding push, already subscribed with an offer code of unknown length. Argument: price per period.")
        case .freeTrial:
            return String(localized: "push.onb.owned.trial", defaultValue: "You’re in your free trial. After it, it renews at \(renewal) unless you cancel in Settings › Apple ID › Subscriptions.",
                          comment: "Onboarding push, already subscribed in a free trial. Argument: price per period.")
        case .purchase:
            return String(localized: "push.onb.owned.purchase", defaultValue: "Your subscription renews at \(renewal) unless you cancel in Settings › Apple ID › Subscriptions.",
                          comment: "Onboarding push, already subscribed and paying. Argument: price per period.")
        }
    }

    static var planRow: String {
        String(localized: "push.onb.owned.plan", defaultValue: "Plan", comment: "Onboarding push, already subscribed: row label of the plan.")
    }

    static var freeUntilRow: String {
        String(localized: "push.onb.owned.freeUntil", defaultValue: "Free until", comment: "Onboarding push, already subscribed: row label of the end of the free period.")
    }

    static var thenRow: String {
        String(localized: "push.onb.owned.then", defaultValue: "Then", comment: "Onboarding push, already subscribed: row label of the price after the free period.")
    }

    static var renewsOnRow: String {
        String(localized: "push.onb.owned.renewsOn", defaultValue: "Renews on", comment: "Onboarding push, already subscribed: row label of the next renewal date.")
    }

    static var priceRow: String {
        String(localized: "push.onb.owned.price", defaultValue: "Price", comment: "Onboarding push, already subscribed: row label of the price.")
    }

    // MARK: Permission eyebrows

    static var subscribedEyebrow: String {
        String(localized: "push.onb.permission.subscribed", defaultValue: "Subscribed",
               comment: "Onboarding push permission step: eyebrow (shown uppercased) right after a purchase.")
    }

    static func codeRedeemedEyebrow(months: Int?) -> String {
        guard let months else {
            return String(localized: "push.onb.permission.redeemed", defaultValue: "Code redeemed",
                          comment: "Onboarding push permission step: eyebrow (shown uppercased) after an offer code was redeemed.")
        }
        return String(localized: "push.onb.permission.redeemedMonths", defaultValue: "Code redeemed · \(months) months free",
                      comment: "Onboarding push permission step: eyebrow (shown uppercased) after an offer code was redeemed. Argument: free months.")
    }

    // MARK: Permission

    static var permissionTitle: String {
        String(localized: "push.onb.permission.title", defaultValue: "One last thing: allow notifications",
               comment: "Onboarding push permission step: title.")
    }

    static var permissionMessage: String {
        String(localized: "push.onb.permission.message", defaultValue: "iOS asks once. Without it, StackConnect can’t show alerts or Live Activities.",
               comment: "Onboarding push permission step: body.")
    }

    static var allowNotifications: String {
        String(localized: "push.onb.permission.allow", defaultValue: "Allow Notifications",
               comment: "Onboarding push permission step: primary button; shows the iOS notification prompt.")
    }

    static var permissionDenied: String {
        String(localized: "push.onb.permission.denied", defaultValue: "Notifications are off, so push can’t reach you. Turn them on in iOS Settings › StackConnect › Notifications. Your subscription stays active.",
               comment: "Onboarding push permission step: banner after notifications were not allowed. 'Settings › StackConnect › Notifications' is the iOS path.")
    }

    // MARK: Configure

    static var configureEyebrow: String {
        String(localized: "push.onb.configure.eyebrow", defaultValue: "Set up alerts",
               comment: "Onboarding push setup: eyebrow (shown uppercased).")
    }

    static var configureTitle: String {
        String(localized: "push.onb.configure.title", defaultValue: "Choose what sends alerts",
               comment: "Onboarding push setup: title.")
    }

    static func configureMessage(projectName: String?) -> String {
        guard let projectName else {
            return String(localized: "push.onb.configure.recent", defaultValue: "Picked from your most recent apps and repositories. Change it any time in Settings › Push.",
                          comment: "Onboarding push setup: body when no project was created in the onboarding.")
        }
        return String(localized: "push.onb.configure.project", defaultValue: "Picked from your project \(projectName). Change it any time in Settings › Push.",
                      comment: "Onboarding push setup: body. Argument: the project created in the onboarding.")
    }

    static var notificationsOff: String {
        String(localized: "push.onb.configure.notificationsOff", defaultValue: "Notifications are off. Live Activities still work; alerts show once you turn notifications on in iOS Settings.",
               comment: "Onboarding push setup: banner when notifications were not allowed.")
    }

    static var nothingToSetUp: String {
        String(localized: "push.onb.configure.empty", defaultValue: "No repository or app to set up yet. Turn alerts on in Settings › Push once your accounts have synced.",
               comment: "Onboarding push setup: nothing to offer (no repository nor app).")
    }

    /// "GitHub · acme-mobile · Live CI runs".
    static func repositoriesHeader(hosts: [String], account: String?) -> String {
        let source = ([hosts.formatted(.list(type: .and))] + (account.map { [$0] } ?? [])).joined(separator: " · ")
        return String(localized: "push.onb.configure.repositoriesHeader", defaultValue: "\(source) · Live CI runs",
                      comment: "Onboarding push setup: section header (shown uppercased). Argument: code host and account, e.g. 'GitHub · acme'.")
    }

    static var repositoryDetail: String {
        String(localized: "push.onb.configure.repositoryDetail", defaultValue: "Live Activity and failed runs",
               comment: "Onboarding push setup: what a repository toggle turns on.")
    }

    static var myRuns: String {
        String(localized: "push.onb.configure.myRuns", defaultValue: "My runs",
               comment: "Onboarding push setup: segment; only CI runs the user started.")
    }

    static var allRuns: String {
        String(localized: "push.onb.configure.allRuns", defaultValue: "All runs",
               comment: "Onboarding push setup: segment; every CI run of the repository.")
    }

    static func appsHeader(account: String?) -> String {
        guard let account else { return "App Store Connect" }
        return String(localized: "push.onb.configure.appsHeader", defaultValue: "App Store Connect · \(account)",
                      comment: "Onboarding push setup: section header (shown uppercased). Argument: the App Store Connect account.")
    }

    static var appDetail: String {
        String(localized: "push.onb.configure.appDetail", defaultValue: "App Review live, builds, TestFlight feedback",
               comment: "Onboarding push setup: what an App Store Connect app toggle turns on.")
    }

    static func revenueHeader(app: String) -> String {
        String(localized: "push.onb.configure.revenueHeader", defaultValue: "Revenue alerts · \(app)",
               comment: "Onboarding push setup: section header (shown uppercased). Argument: app name.")
    }

    static func googlePlayHeader(app: String) -> String {
        String(localized: "push.onb.configure.googlePlayHeader", defaultValue: "Google Play · \(app)",
               comment: "Onboarding push setup: section header (shown uppercased). Argument: app name.")
    }

    static var googlePlayNote: String {
        String(localized: "push.onb.configure.googlePlayNote", defaultValue: "Revenue alerts need one step in Play Console. Set them up later in Settings › Push › Google Play.",
               comment: "Onboarding push setup: note about Google Play revenue alerts.")
    }

    static func turnOnAlerts(count: Int) -> String {
        String(localized: "push.onb.configure.turnOn", defaultValue: "Turn On Alerts · \(count) items",
               comment: "Onboarding push setup: primary button. Argument: number of items (plural).")
    }

    static var later: String {
        String(localized: "push.onb.configure.later", defaultValue: "Later",
               comment: "Onboarding push setup: secondary button; leaves every alert off for now.")
    }

    static var revenueURLInUse: String {
        String(localized: "push.onb.task.revenueInUse", defaultValue: "This app already sends its App Store server notifications to another address. Nothing was changed.",
               comment: "Onboarding push setup: revenue alerts can't be turned on because the app's server notification URL is already set.")
    }

    // MARK: Applying

    static var applyingTitle: String {
        String(localized: "push.onb.applying.title", defaultValue: "Setting up your alerts",
               comment: "Onboarding push setup progress: title.")
    }

    static var applyingMessage: String {
        String(localized: "push.onb.applying.message", defaultValue: "Your iPhone creates each webhook with your own keys.",
               comment: "Onboarding push setup progress: body.")
    }

    static var settingUp: String {
        String(localized: "push.onb.applying.button", defaultValue: "Setting up…",
               comment: "Onboarding push setup progress: the disabled primary button while it runs.")
    }

    static func failedCount(_ count: Int) -> String {
        String(localized: "push.onb.applying.failed", defaultValue: "\(count) items couldn’t be set up. Try them again in Settings › Push.",
               comment: "Onboarding push setup progress: some tasks failed. Argument: number of failed items (plural).")
    }

    static func taskState(_ state: StackStepState) -> String {
        switch state {
        case .done:
            return String(localized: "push.onb.task.done", defaultValue: "Done", comment: "Onboarding push setup: VoiceOver state of a finished task.")
        case .active:
            return String(localized: "push.onb.task.active", defaultValue: "In progress", comment: "Onboarding push setup: VoiceOver state of the running task.")
        case .pending:
            return String(localized: "push.onb.task.pending", defaultValue: "Waiting", comment: "Onboarding push setup: VoiceOver state of a task not started yet.")
        case .failed, .warning:
            return String(localized: "push.onb.task.failedState", defaultValue: "Failed", comment: "Onboarding push setup: VoiceOver state of a failed task.")
        }
    }

    // MARK: Done

    static var doneTitle: String {
        String(localized: "push.onb.done.title", defaultValue: "Your alerts are on",
               comment: "Onboarding push: last page title.")
    }

    static func doneMessage(summary: String) -> String {
        summary + " " + String(localized: "push.onb.done.more", defaultValue: "Add more or turn them off in Settings › Push.",
                               comment: "Onboarding push: last page, after the summary of what sends alerts.")
    }
}
