import Foundation

/// What one step of the account expiry sheet shows above its buttons.
struct AccountExpirySheetStepContent: Equatable {
    let eyebrow: String
    let title: String
    let message: String
}

/// The account expiry sheet's text, by kind and step (keys
/// `accountExpiry.sheet.*`). Step 1 reuses the copy of the Home alerts it
/// replaced; Continue, Not Now and the step counter are the support sheets'.
/// Public text: it says "re-import its file", like the alerts did, and never
/// explains how the account signs in.
enum AccountExpirySheetCopy {

    static func content(_ subject: AccountExpirySubject, step: Int) -> AccountExpirySheetStepContent {
        step <= 1 ? firstStep(subject) : secondStep(subject.kind)
    }

    static var continueTitle: String { SupportSheetCopy.continueTitle }
    static var notNow: String { SupportSheetCopy.notNow }
    static func stepLabel(_ step: Int) -> String { SupportSheetCopy.stepLabel(step) }

    /// Step 2's primary: the button of the old alerts.
    static var reimportTitle: String {
        String(localized: "Re-import File")
    }

    // MARK: Steps

    private static func firstStep(_ subject: AccountExpirySubject) -> AccountExpirySheetStepContent {
        let eyebrow = String(localized: "accountExpiry.sheet.step1.eyebrow", defaultValue: "Shared account",
                             comment: "Account expiry sheet, step 1: small label above the title. The account was imported from a file someone shared.")
        let name = subject.accountName
        switch subject.kind {
        case .expired:
            return AccountExpirySheetStepContent(
                eyebrow: eyebrow,
                title: String(localized: "Account Expired"),
                message: String(localized: "The account \"\(name)\" has expired. Re-import its file to keep using it, or it will stay locked.")
            )
        case .expiringSoon:
            let message: String
            if let date = subject.expirationDate {
                let formatted = date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .app))
                message = String(localized: "The account \"\(name)\" will expire on \(formatted). Request a new file from the administrator before then.")
            } else {
                message = String(localized: "The account \"\(name)\" will expire soon. Request a new file from the administrator.")
            }
            return AccountExpirySheetStepContent(
                eyebrow: eyebrow,
                title: String(localized: "Account Expiring Soon"),
                message: message
            )
        }
    }

    private static func secondStep(_ kind: AccountExpiryKind) -> AccountExpirySheetStepContent {
        let eyebrow = String(localized: "accountExpiry.sheet.step2.eyebrow", defaultValue: "What to do",
                             comment: "Account expiry sheet, step 2: small label above the title.")
        switch kind {
        case .expired:
            return AccountExpirySheetStepContent(
                eyebrow: eyebrow,
                title: String(localized: "accountExpiry.sheet.expired.step2.title", defaultValue: "Re-import a new file",
                              comment: "Account expiry sheet (account expired), step 2 title."),
                message: String(localized: "accountExpiry.sheet.expired.step2.body",
                                defaultValue: "Ask the administrator who shared this account for a new file, then re-import it here. What the app keeps on this device stays linked to the account.",
                                comment: "Account expiry sheet (account expired), step 2 text, above the Re-import File button.")
            )
        case .expiringSoon:
            return AccountExpirySheetStepContent(
                eyebrow: eyebrow,
                title: String(localized: "accountExpiry.sheet.expiringSoon.step2.title", defaultValue: "Keep the account working",
                              comment: "Account expiry sheet (account expiring within a day), step 2 title."),
                message: String(localized: "accountExpiry.sheet.expiringSoon.step2.body",
                                defaultValue: "When the administrator sends you the new file, re-import it here before the current one ends. What the app keeps on this device stays linked to the account.",
                                comment: "Account expiry sheet (account expiring within a day), step 2 text, above the Re-import File button.")
            )
        }
    }
}
