import SwiftUI

/// The Authenticator tab's first visit: four pages on how the codes work,
/// each an animation (`AuthenticatorIntro*Stage`), a title and a message.
///
/// A dumb view: the state comes from `AuthenticatorListViewModel` (`intro`,
/// `introPrimaryButton`) and every tap goes through the closures. Paging is
/// a swipe, a page dot or "Continue"; "Skip" and the last page's button
/// close it. The shell (top row, pages, footer, detent) is
/// `StackIntroSheet`; its presentation is `AuthenticatorListView`'s.
///
/// Identifiers: `authenticatorIntro.sheet`, `authenticatorIntro.counter`,
/// `authenticatorIntro.skip`, `authenticatorIntro.page.<n>`,
/// `authenticatorIntro.dot.<n>` (1-based) and `authenticatorIntro.next`
/// (the prominent button on every page).
struct AuthenticatorIntroSheet: View {

    let intro: AuthenticatorIntroState
    let primaryButton: AuthenticatorIntroPrimaryButton
    let onSelectPage: (Int) -> Void
    let onPrimary: () -> Void
    let onSkip: () -> Void

    var body: some View {
        StackIntroSheet(
            pageCount: AuthenticatorIntroState.pageCount,
            page: intro.page,
            identifierPrefix: "authenticatorIntro",
            screen: .authenticatorIntro,
            primaryTitle: primaryButton.title,
            primaryAnalyticsButton: primaryButton.analyticsButton,
            title: AuthenticatorIntroCopy.title(page:),
            message: AuthenticatorIntroCopy.message(page:),
            onSelectPage: onSelectPage,
            onPrimary: onPrimary,
            onSkip: onSkip
        ) { index, isActive in
            buildStage(index, isActive: isActive)
        }
    }

    @ViewBuilder
    private func buildStage(_ index: Int, isActive: Bool) -> some View {
        switch index {
        case 0: AuthenticatorIntroCodesStage(isActive: isActive)
        case 1: AuthenticatorIntroAddStage(isActive: isActive)
        case 2: AuthenticatorIntroImportStage(isActive: isActive)
        default: AuthenticatorIntroCopyStage(isActive: isActive)
        }
    }
}

// MARK: - Primary button

extension AuthenticatorIntroPrimaryButton {

    var title: String {
        switch self {
        case .continue:     return StackIntroCopy.continueTitle
        case .addFirstCode: return AuthenticatorIntroCopy.addFirstCode
        case .getStarted:   return AuthenticatorIntroCopy.getStarted
        }
    }

    /// "Add First Code" opens Add, like the toolbar's `add`; "Get Started"
    /// closes, like `done`.
    var analyticsButton: AnalyticsButton {
        switch self {
        case .continue:     return .continue
        case .addFirstCode: return .add
        case .getStarted:   return .done
        }
    }
}

// MARK: - Copy

enum AuthenticatorIntroCopy {

    static var addFirstCode: String {
        String(localized: "Add First Code", comment: "Authenticator intro sheet: last page's button when there is no code yet. Closes the intro and opens Add Code.")
    }

    /// Shares the projects intro's "Get Started" key.
    static var getStarted: String {
        String(localized: "Get Started", comment: "Projects intro sheet: last page's button when projects already exist. Closes the intro.")
    }

    static func title(page: Int) -> String {
        switch page {
        case 0:
            return String(localized: "Your two-factor codes, next to your accounts", comment: "Authenticator intro sheet, page 1 title: the tab keeps two-factor (2FA) codes in the same app as the accounts.")
        case 1:
            return String(localized: "Add a code in seconds", comment: "Authenticator intro sheet, page 2 title: adding a two-factor code is quick.")
        case 2:
            return String(localized: "Bring the codes you already have", comment: "Authenticator intro sheet, page 3 title: codes can be imported from other authenticator apps.")
        default:
            return String(localized: "Tap to copy, only on this device", comment: "Authenticator intro sheet, page 4 title: a tap copies a code; the codes stay on this device.")
        }
    }

    static func message(page: Int) -> String {
        switch page {
        case 0:
            return String(localized: "The 6-digit codes you use to sign in to App Store Connect, Google, GitHub and other services, always at hand in the same app.", comment: "Authenticator intro sheet, page 1 message: what the tab keeps. App Store Connect, Google and GitHub are service names, not translated.")
        case 1:
            return String(localized: "Point the camera at the QR code the service shows, pick a screenshot with the code, or type the setup key.", comment: "Authenticator intro sheet, page 2 message: the three ways to add a code (scan a QR code, choose a photo, enter the setup key).")
        case 2:
            return String(localized: "Import from Google Authenticator by scanning the Transfer Accounts QR codes, or from a Bitwarden .json or .csv export. Then link each code to its account.", comment: "Authenticator intro sheet, page 3 message: the imports. \"Transfer Accounts\" is the name of Google Authenticator's export screen; use the name that app shows in the language. Google Authenticator and Bitwarden are app names, not translated.")
        default:
            return String(localized: "Tap a code to copy it. The secrets stay in this device's Keychain, and the app lock in Settings › Security protects your codes. In Authenticator Settings you can hide codes until tapped.", comment: "Authenticator intro sheet, page 4 message: tap to copy, where the secrets are kept and what protects them. \"Settings › Security\" and \"Authenticator Settings\" are screens of the app; use their translated names.")
        }
    }

    // MARK: Stages (decorative)

    static var scanQRCode: String {
        String(localized: "Scan QR Code", comment: "Authenticator: add a code by scanning its QR code.")
    }

    static var choosePhoto: String {
        String(localized: "Choose Photo", comment: "Authenticator: read a setup QR code from a picture.")
    }

    static var enterSetupKey: String {
        String(localized: "Enter Setup Key", comment: "Authenticator: add a code by typing its setup key.")
    }

    static var codeCopied: String {
        String(localized: "Code copied", comment: "Authenticator: toast after a code was copied.")
    }

    static var storedInKeychain: String {
        String(localized: "Stored in the Keychain · protected by the app lock", comment: "Authenticator intro sheet, page 4 animation: caption next to a lock; the secrets are kept in the device's Keychain and the app lock protects them.")
    }
}

#Preview("Intro") {
    @Previewable @State var intro = AuthenticatorIntroState(isPresented: true)
    Color.clear.sheet(isPresented: .constant(true)) {
        AuthenticatorIntroSheet(
            intro: intro,
            primaryButton: intro.isLastPage ? .addFirstCode : .continue,
            onSelectPage: { page in withAnimation { intro.page = page } },
            onPrimary: { withAnimation { intro.page = min(intro.page + 1, AuthenticatorIntroState.lastPage) } },
            onSkip: {}
        )
    }
}
