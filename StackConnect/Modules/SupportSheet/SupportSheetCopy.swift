import Foundation

/// The support sheets' text, by kind and step (keys `support.sheet.*`).
/// Public text: it never explains how the app signs in to the stores.
enum SupportSheetCopy {

    // MARK: Common

    static var continueTitle: String {
        String(localized: "support.sheet.continue", defaultValue: "Continue",
               comment: "Support sheet: step 1's primary button, moves to step 2.")
    }

    static var notNow: String {
        String(localized: "support.sheet.notNow", defaultValue: "Not Now",
               comment: "Support sheet: secondary button on both steps; closes the sheet, it may show again on a later launch.")
    }

    static func stepLabel(_ step: Int) -> String {
        String(localized: "support.sheet.stepLabel", defaultValue: "\(step) of 2",
               comment: "Support sheet: step counter at the top right, e.g. \"1 of 2\". Argument: the current step.")
    }

    // MARK: Steps

    static func content(_ kind: SupportSheetKind, step: Int) -> SupportSheetStepContent {
        step <= 1 ? firstStep(kind) : secondStep(kind)
    }

    /// Step 2's primary button.
    static func primaryTitle(_ kind: SupportSheetKind) -> String {
        switch kind {
        case .openSource:
            return String(localized: "support.sheet.openSource.primary", defaultValue: "Contribute on GitHub",
                          comment: "Support sheet (open source), step 2 button: opens the repository's contributing guide on GitHub.")
        case .gitHubStar:
            return String(localized: "support.sheet.gitHubStar.primary", defaultValue: "Open on GitHub",
                          comment: "Support sheet (GitHub star), step 2 button: opens the repository on GitHub.")
        case .appStoreRating:
            return String(localized: "support.sheet.appStoreRating.primary", defaultValue: "Rate on the App Store",
                          comment: "Support sheet (App Store rating), step 2 button: asks for an App Store rating.")
        case .pushPlan:
            return String(localized: "support.sheet.pushPlan.primary", defaultValue: "See plans",
                          comment: "Support sheet (StackConnect Push), step 2 button: opens the subscription plans.")
        case .tipJar:
            return String(localized: "support.sheet.tipJar.primary", defaultValue: "Send a tip",
                          comment: "Support sheet (tip jar), step 2 button: opens the tip jar.")
        }
    }

    private static func firstStep(_ kind: SupportSheetKind) -> SupportSheetStepContent {
        switch kind {
        case .openSource:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.openSource.step1.eyebrow", defaultValue: "Open source",
                                comment: "Support sheet (open source), step 1: small label above the title."),
                title: String(localized: "support.sheet.openSource.step1.title", defaultValue: "StackConnect is open to everyone",
                              comment: "Support sheet (open source), step 1 title."),
                message: String(localized: "support.sheet.openSource.step1.body",
                                defaultValue: "All the code is on GitHub under the MIT license. You can read, change and modify the app as you like, and check for yourself what it does with your data.",
                                comment: "Support sheet (open source), step 1 text."),
                features: [
                    String(localized: "support.sheet.openSource.step1.row1", defaultValue: "The complete code, nothing closed",
                           comment: "Support sheet (open source), step 1: first checkmark line."),
                    String(localized: "support.sheet.openSource.step1.row2", defaultValue: "Free to fork and modify",
                           comment: "Support sheet (open source), step 1: second checkmark line.")
                ]
            )
        case .gitHubStar:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.gitHubStar.step1.eyebrow", defaultValue: "Independent project",
                                comment: "Support sheet (GitHub star), step 1: small label above the title."),
                title: String(localized: "support.sheet.gitHubStar.step1.title", defaultValue: "No ads, no selling data",
                              comment: "Support sheet (GitHub star), step 1 title."),
                message: String(localized: "support.sheet.gitHubStar.step1.body",
                                defaultValue: "StackConnect is maintained independently. Visibility on GitHub is what brings new users and new people to collaborate.",
                                comment: "Support sheet (GitHub star), step 1 text.")
            )
        case .appStoreRating:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.appStoreRating.step1.eyebrow", defaultValue: "Your opinion",
                                comment: "Support sheet (App Store rating), step 1: small label above the title."),
                title: String(localized: "support.sheet.appStoreRating.step1.title", defaultValue: "Next versions grow from how you use it",
                              comment: "Support sheet (App Store rating), step 1 title."),
                message: String(localized: "support.sheet.appStoreRating.step1.body",
                                defaultValue: "What people ask for defines what comes next. Ratings also show the app to people who don't know it yet.",
                                comment: "Support sheet (App Store rating), step 1 text.")
            )
        case .pushPlan:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.pushPlan.step1.eyebrow", defaultValue: "StackConnect Push",
                                comment: "Support sheet (StackConnect Push), step 1: small label above the title. The product name, keep it as is."),
                title: String(localized: "support.sheet.pushPlan.step1.title", defaultValue: "Know right away what changed",
                              comment: "Support sheet (StackConnect Push), step 1 title."),
                message: String(localized: "support.sheet.pushPlan.step1.body",
                                defaultValue: "Alerts when a build finishes, when App Review answers or when a sale comes in, with Live Activities on the Lock Screen.",
                                comment: "Support sheet (StackConnect Push), step 1 text."),
                features: [
                    String(localized: "support.sheet.pushPlan.step1.row1", defaultValue: "CI, App Review and sales alerts",
                           comment: "Support sheet (StackConnect Push), step 1: first checkmark line."),
                    String(localized: "support.sheet.pushPlan.step1.row2", defaultValue: "Build and review Live Activities",
                           comment: "Support sheet (StackConnect Push), step 1: second checkmark line.")
                ]
            )
        case .tipJar:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.tipJar.step1.eyebrow", defaultValue: "Free",
                                comment: "Support sheet (tip jar), step 1: small label above the title."),
                title: String(localized: "support.sheet.tipJar.step1.title", defaultValue: "Everything you use is free",
                              comment: "Support sheet (tip jar), step 1 title."),
                message: String(localized: "support.sheet.tipJar.step1.body",
                                defaultValue: "There are no ads and no selling of data. The project keeps going thanks to the people who use and support it.",
                                comment: "Support sheet (tip jar), step 1 text.")
            )
        }
    }

    private static func secondStep(_ kind: SupportSheetKind) -> SupportSheetStepContent {
        switch kind {
        case .openSource:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.openSource.step2.eyebrow", defaultValue: "Contribute",
                                comment: "Support sheet (open source), step 2: small label above the title."),
                title: String(localized: "support.sheet.openSource.step2.title", defaultValue: "Build it with us",
                              comment: "Support sheet (open source), step 2 title."),
                message: String(localized: "support.sheet.openSource.step2.body",
                                defaultValue: "Found a bug or have an idea? Open an issue or send a pull request. Every contribution, small or large, moves the project forward.",
                                comment: "Support sheet (open source), step 2 text. \"Issue\" and \"pull request\" are GitHub terms."),
                features: [
                    String(localized: "support.sheet.openSource.step2.row1", defaultValue: "Report bugs and suggest features",
                           comment: "Support sheet (open source), step 2: first checkmark line."),
                    String(localized: "support.sheet.openSource.step2.row2", defaultValue: "Send a pull request",
                           comment: "Support sheet (open source), step 2: second checkmark line. \"Pull request\" is a GitHub term.")
                ]
            )
        case .gitHubStar:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.gitHubStar.step2.eyebrow", defaultValue: "Support on GitHub",
                                comment: "Support sheet (GitHub star), step 2: small label above the title."),
                title: String(localized: "support.sheet.gitHubStar.step2.title", defaultValue: "Star the project",
                              comment: "Support sheet (GitHub star), step 2 title: give the repository a star on GitHub."),
                message: String(localized: "support.sheet.gitHubStar.step2.body",
                                defaultValue: "It takes a second and helps StackConnect reach more developers.",
                                comment: "Support sheet (GitHub star), step 2 text.")
            )
        case .appStoreRating:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.appStoreRating.step2.eyebrow", defaultValue: "Rate the app",
                                comment: "Support sheet (App Store rating), step 2: small label above the title."),
                title: String(localized: "support.sheet.appStoreRating.step2.title", defaultValue: "Rate it on the App Store",
                              comment: "Support sheet (App Store rating), step 2 title."),
                message: String(localized: "support.sheet.appStoreRating.step2.body",
                                defaultValue: "Tell us what you think of StackConnect. It takes less than a minute.",
                                comment: "Support sheet (App Store rating), step 2 text.")
            )
        case .pushPlan:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.pushPlan.step2.eyebrow", defaultValue: "Support by subscribing",
                                comment: "Support sheet (StackConnect Push), step 2: small label above the title."),
                title: String(localized: "support.sheet.pushPlan.step2.title", defaultValue: "Subscribe to StackConnect Push",
                              comment: "Support sheet (StackConnect Push), step 2 title. \"StackConnect Push\" is the product name."),
                message: String(localized: "support.sheet.pushPlan.step2.body",
                                defaultValue: "The subscription pays for the notification servers and keeps everything else in the app free.",
                                comment: "Support sheet (StackConnect Push), step 2 text.")
            )
        case .tipJar:
            return SupportSheetStepContent(
                eyebrow: String(localized: "support.sheet.tipJar.step2.eyebrow", defaultValue: "Send a tip",
                                comment: "Support sheet (tip jar), step 2: small label above the title."),
                title: String(localized: "support.sheet.tipJar.step2.title", defaultValue: "Buy the project a coffee",
                              comment: "Support sheet (tip jar), step 2 title."),
                message: String(localized: "support.sheet.tipJar.step2.body",
                                defaultValue: "A one-time tip, no subscription. It helps cover the time behind each new version.",
                                comment: "Support sheet (tip jar), step 2 text.")
            )
        }
    }

    // MARK: Visuals

    /// The repository card's subtitle (`gitHubStar`, step 2).
    static var repositorySubtitle: String {
        String(localized: "support.sheet.gitHubStar.repoSubtitle", defaultValue: "MIT license · Swift",
               comment: "Support sheet (GitHub star), step 2: the repository card's subtitle (its license and language).")
    }

    /// The repository card's star pill (`gitHubStar`, step 2), GitHub's
    /// own "Star" button.
    static var star: String {
        String(localized: "support.sheet.gitHubStar.starPill", defaultValue: "Star",
               comment: "Support sheet (GitHub star), step 2: the pill on the repository card that looks like GitHub's Star button.")
    }

    /// The repository card read by VoiceOver.
    static var repositoryAccessibility: String {
        String(localized: "support.sheet.gitHubStar.repoAccessibility", defaultValue: "stack-connect repository on GitHub, MIT license, Swift",
               comment: "Support sheet (GitHub star), step 2: VoiceOver label of the repository card. \"stack-connect\" is the repository name, keep it as is.")
    }

    static func planName(_ plan: PushSubscriptionPlan) -> String {
        switch plan {
        case .monthly:
            return String(localized: "support.sheet.pushPlan.monthly", defaultValue: "Monthly",
                          comment: "Support sheet (StackConnect Push), step 2: the monthly plan's tile.")
        case .yearly:
            return String(localized: "support.sheet.pushPlan.yearly", defaultValue: "Yearly",
                          comment: "Support sheet (StackConnect Push), step 2: the yearly plan's tile.")
        }
    }

    static func tipName(_ tip: TipJarCatalog.Tip) -> String {
        switch tip {
        case .coffee:
            return String(localized: "support.sheet.tipJar.coffee", defaultValue: "Coffee",
                          comment: "Support sheet (tip jar), step 2: the smallest tip's tile.")
        case .snack:
            return String(localized: "support.sheet.tipJar.snack", defaultValue: "Snack",
                          comment: "Support sheet (tip jar), step 2: the middle tip's tile.")
        case .lunch:
            return String(localized: "support.sheet.tipJar.lunch", defaultValue: "Lunch",
                          comment: "Support sheet (tip jar), step 2: the largest tip's tile.")
        }
    }
}

/// What one step of a support sheet says.
struct SupportSheetStepContent: Equatable {
    let eyebrow: String
    let title: String
    let message: String
    /// Checkmark lines under the text (may be empty).
    var features: [String] = []
}
