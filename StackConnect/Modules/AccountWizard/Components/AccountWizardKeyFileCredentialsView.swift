import SwiftUI

/// The `.configFile` Credentials component of a store: the App Store Connect
/// API key (Issuer ID, Key ID, `.p8`), or a Google service account JSON key
/// (Firebase, Google Play), with how to create it. Bound to the existing
/// `AddAccountViewModel`, which validates and saves it on Review.
struct AccountWizardKeyFileCredentialsView<ViewModel: AddAccountViewModelProtocol>: View {

    /// Which sections to render: the wizard puts its Continue button between
    /// the fields and the "how to generate" tutorial.
    enum Part {
        case fields
        case tutorial
    }

    @ObservedObject var viewModel: ViewModel
    let part: Part
    /// The key file picker, shared by both parts: the fields' input presents
    /// it (its `.fileImporter` is the only one), the tutorial's "Import"
    /// button sets it. `nil`: the input owns it and the tutorial shows no
    /// import button.
    var importerPresentation: Binding<Bool>? = nil

    var body: some View {
        switch part {
        case .fields:   buildFields()
        case .tutorial: buildTutorial()
        }
    }

    @ViewBuilder
    private func buildFields() -> some View {
        switch viewModel.uiState.providerType {
        case .apple:
            buildAppleCredentialsSection()
        case .firebase:
            buildServiceAccountKeySection(
                text: $viewModel.uiState.firebaseJSON,
                header: String(localized: "Firebase Credentials"),
                footer: String(localized: "Paste or import the full JSON content of your Google Service Account key file.")
            )
        case .googlePlay:
            buildServiceAccountKeySection(
                text: $viewModel.uiState.googlePlayJSON,
                header: String(localized: "Google Play Credentials"),
                footer: String(localized: "Paste or import the service account's JSON key. Enable the Google Play Developer Reporting API in its Google Cloud project, then invite the service account e-mail in Play Console › Users and permissions with at least \"View app information (read-only)\". Access can take a while to propagate.")
            )
        case .github, .gitlab, .azureDevOps:
            // Code hosts use `AccountWizardCodeHostCredentialsView`.
            EmptyView()
        }
    }

    @ViewBuilder
    private func buildTutorial() -> some View {
        switch viewModel.uiState.providerType {
        case .apple:      buildAppleTutorialSection()
        case .firebase:   buildFirebaseTutorialSection()
        case .googlePlay: buildGooglePlayTutorialSection()
        case .github, .gitlab, .azureDevOps: EmptyView()
        }
    }

    // MARK: - App Store Connect

    private var isTeamKey: Bool { viewModel.uiState.appleKeyType == .team }

    /// The fields of the key kind chosen on the Method step: a team key asks
    /// for its Issuer ID; an individual key has none, so no field at all.
    private func buildAppleCredentialsSection() -> some View {
        Section {
            if isTeamKey {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        TextField(String(localized: "Issuer ID"), text: $viewModel.uiState.issuerID)
                            .font(.system(.body, design: .monospaced))
                            .textContentType(.none)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .accessibilityIdentifier("accountWizard.apiKey.issuerID")

                        StackPasteButton(trackingScreen: .accountWizardCredentials) { viewModel.uiState.issuerID = $0 }
                    }
                    buildKeyIssue(for: [.issuerID])
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    TextField(String(localized: "Private Key ID"), text: $viewModel.uiState.privateKeyID)
                        .font(.system(.body, design: .monospaced))
                        .textContentType(.none)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.characters)
                        .accessibilityIdentifier("accountWizard.apiKey.keyID")

                    StackPasteButton(trackingScreen: .accountWizardCredentials) { viewModel.uiState.privateKeyID = $0 }
                }
                buildKeyIssue(for: [.keyID, .swappedIDs])
                if let hint = viewModel.uiState.keyIDFileNameHint {
                    Label(hint, systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                StackKeyFileInput(
                    title: String(localized: "Private Key (.p8)"),
                    text: $viewModel.uiState.privateKey,
                    importTitle: String(localized: "Import .p8 file"),
                    allowedContentTypes: AuthStyle.p8FileTypes,
                    editorFont: .system(.body, design: .monospaced),
                    minEditorHeight: 120,
                    trackingScreen: .accountWizardCredentials,
                    onFileImported: { viewModel.privateKeyFileImported(fileName: $0) },
                    importerPresentation: importerPresentation
                )
                buildKeyIssue(for: [.privateKey])
            }
        } header: {
            Text("App Store Connect Credentials")
        } footer: {
            if isTeamKey {
                Text("Paste or import the .p8 file and enter its Key ID, plus the Issuer ID shown at the top of the Team Keys page.",
                     comment: "Add App Store Connect account: footer of the team API key fields.")
            } else {
                Text("Paste or import the .p8 file and enter its Key ID. Individual keys have no Issuer ID.",
                     comment: "Add App Store Connect account: footer of the individual API key fields.")
            }
        }
    }

    /// The local format problem of the key form, under the field it names.
    @ViewBuilder
    private func buildKeyIssue(for fields: Set<AppStoreConnectKeyField>) -> some View {
        if let issue = viewModel.uiState.keyIssue, fields.contains(issue.field) {
            Label(issue.message, systemImage: "exclamationmark.circle.fill")
                .font(.footnote)
                .foregroundStyle(.red)
                .accessibilityLabel(issue.message)
        }
    }

    /// "How to generate the API key", with only the steps of the key kind
    /// chosen on the Method step.
    private func buildAppleTutorialSection() -> some View {
        TutorialGuideView(
            label: String(localized: "How to generate the API key"),
            systemImage: "questionmark.circle",
            blocks: [
                TutorialBlock(
                    icon: "questionmark.circle",
                    title: String(localized: "How to generate the API key"),
                    steps: AppStoreConnectKeyTutorial.steps(for: isTeamKey ? .team : .individual),
                    isShareable: false
                )
            ],
            trackingScreen: .accountWizardCredentials,
            onImportFile: importAction
        )
    }

    /// Opens the key file picker from a tutorial step; `nil` hides its button.
    private var importAction: (() -> Void)? {
        guard let importerPresentation else { return nil }
        return { importerPresentation.wrappedValue = true }
    }

    // MARK: - Service account (Firebase, Google Play)

    private func buildServiceAccountKeySection(text: Binding<String>, header: String, footer: String) -> some View {
        Section {
            StackKeyFileInput(
                title: String(localized: "Service Account Key (JSON)"),
                text: text,
                importTitle: String(localized: "Import .json file"),
                allowedContentTypes: [.json],
                trackingScreen: .accountWizardCredentials,
                importerPresentation: importerPresentation
            )
        } header: {
            Text(header)
        } footer: {
            Text(footer)
        }
    }

    private func buildFirebaseTutorialSection() -> some View {
        TutorialGuideView(
            label: String(localized: "How to generate the JSON key"),
            systemImage: "questionmark.circle",
            blocks: [
                TutorialBlock(
                    icon: "questionmark.circle",
                    title: String(localized: "How to generate the JSON key"),
                    steps: FirebaseKeyTutorial.steps,
                    isShareable: false
                )
            ],
            caption: FirebaseKeyTutorial.caption,
            captionLink: FirebaseKeyTutorial.captionLink,
            trackingScreen: .accountWizardCredentials,
            onImportFile: importAction
        )
    }

    private func buildGooglePlayTutorialSection() -> some View {
        TutorialGuideView(
            label: String(localized: "How to set up the service account"),
            systemImage: "questionmark.circle",
            blocks: [
                TutorialBlock(
                    icon: "questionmark.circle",
                    title: String(localized: "How to set up the service account"),
                    steps: GooglePlayKeyTutorial.steps,
                    isShareable: false
                )
            ],
            caption: GooglePlayKeyTutorial.caption,
            trackingScreen: .accountWizardCredentials,
            onImportFile: importAction
        )
    }
}

// MARK: - App Store Connect key tutorial

/// The steps of "How to generate the API key", per key kind. Kept apart from
/// the view so the paths can be pinned by tests.
enum AppStoreConnectKeyTutorial {

    static func steps(for keyType: AppleAPIKeyType) -> [TutorialStep] {
        switch keyType {
        case .team:       return teamKeySteps
        case .individual: return individualKeySteps
        }
    }

    static var teamKeySteps: [TutorialStep] {
        [
            TutorialStep(
                text: String(localized: "Open App Store Connect"),
                detail: String(localized: "Go to appstoreconnect.apple.com and sign in with your Apple ID.")
            ),
            TutorialStep(
                text: String(localized: "Users and Access"),
                detail: String(localized: "In the top navigation, go to Users and Access.")
            ),
            TutorialStep(
                text: String(localized: "Integrations > App Store Connect API"),
                detail: String(localized: "Select the Integrations tab, then choose App Store Connect API. Make sure Team Keys is selected."),
                action: .link(KeyTutorialLinks.link(
                    String(localized: "Open App Store Connect API",
                           comment: "Add App Store Connect account, API key tutorial: button that opens the App Store Connect API page (team keys) in the browser. App Store Connect API is a console label, keep it in English."),
                    url: KeyTutorialLinks.appStoreConnectAPI,
                    button: .tutorialASCAPIKeys,
                    copyButton: .copyTutorialASCAPIKeys
                ))
            ),
            TutorialStep(
                text: String(localized: "Team keys need the Admin role",
                             comment: "API key tutorial: step title about who can create team keys."),
                detail: String(localized: "Only users with the Admin role can create team keys, and the Account Holder must first request access to the App Store Connect API on that page.",
                               comment: "API key tutorial: who can create team keys.")
            ),
            TutorialStep(
                text: String(localized: "Generate a new key"),
                detail: String(localized: "Tap the + button, give the key a name, choose the desired access level, and confirm.")
            ),
            TutorialStep(
                text: String(localized: "Copy the Issuer ID and Key ID"),
                detail: String(localized: "The Issuer ID appears at the top of the page. The Key ID is listed next to your newly created key.")
            ),
            downloadKeyStep
        ]
    }

    /// The last step of both kinds: download the key, then import it.
    static var downloadKeyStep: TutorialStep {
        TutorialStep(
            text: String(localized: "Download the .p8 file"),
            detail: String(localized: "Tap \"Download API Key\" — this is the only time you can download it. Then tap the button below and pick the .p8 file (on iPhone it's usually in Files › Downloads). If you downloaded it on a computer, AirDrop it or save it to iCloud Drive first.",
                           comment: "Add App Store Connect account, API key tutorial: last step. Download API Key is a console label, keep it in English. Files › Downloads, AirDrop and iCloud Drive: use the official Apple names of your language."),
            action: .importFile(title: String(localized: "Import .p8 file"))
        )
    }

    /// Individual keys live on the user's own profile, not under
    /// Integrations: Users and Access › your user › "Individual API Key" ›
    /// Generate API Key.
    static var individualKeySteps: [TutorialStep] {
        [
            TutorialStep(
                text: String(localized: "Open App Store Connect"),
                detail: String(localized: "Go to appstoreconnect.apple.com and sign in with your Apple ID.")
            ),
            TutorialStep(
                text: String(localized: "Users and Access › your user",
                             comment: "API key tutorial: where individual keys are created (the user's own profile in Users and Access)."),
                detail: String(localized: "In Users and Access, select your own name in the list of people. An Admin may first need to give you the \"Generate Individual API Keys\" permission. The key has the same access as your App Store Connect role.",
                               comment: "API key tutorial: individual keys, where and what access."),
                action: .link(KeyTutorialLinks.link(
                    String(localized: "Open People in App Store Connect",
                           comment: "Add App Store Connect account, API key tutorial: button that opens the People list of Users and Access in the browser. People is a console label, keep it in English."),
                    url: KeyTutorialLinks.appStoreConnectPeople,
                    button: .tutorialASCPeople,
                    copyButton: .copyTutorialASCPeople
                ))
            ),
            TutorialStep(
                text: String(localized: "Generate your key",
                             comment: "API key tutorial (individual key): step title."),
                detail: String(localized: "In the Individual API Key section of your profile, tap Generate API Key and confirm.",
                               comment: "API key tutorial (individual key): how to create it, on the user's own profile.")
            ),
            TutorialStep(
                text: String(localized: "Copy the Key ID",
                             comment: "API key tutorial (individual key): step title."),
                detail: String(localized: "The Key ID is listed next to your key. Individual keys have no Issuer ID.",
                               comment: "API key tutorial (individual key): where the Key ID is.")
            ),
            downloadKeyStep
        ]
    }
}

// MARK: - Firebase key tutorial

/// The steps of "How to generate the JSON key" for Firebase. Kept apart from
/// the view so the console path can be pinned by tests. Mirrors the current
/// Firebase console: Settings › Service accounts (opened straight away by the
/// first step's link) › Firebase Admin SDK › Generate new private key ›
/// Generate key.
enum FirebaseKeyTutorial {

    static var steps: [TutorialStep] {
        [
            TutorialStep(
                text: String(localized: "Open Service accounts",
                             comment: "Add Firebase account, JSON key tutorial: step title. Service accounts is a Firebase console label, keep it in English."),
                detail: String(localized: "Tap the button below and sign in with your Google account. Choose your project and Firebase opens its Service accounts page (in the console: Settings › Service accounts).",
                               comment: "Add Firebase account, JSON key tutorial: first step. Service accounts and Settings are Firebase console labels, keep them in English."),
                action: .link(KeyTutorialLinks.link(
                    String(localized: "Open Service accounts in Firebase",
                           comment: "Add Firebase account, JSON key tutorial: button that opens the Firebase Service accounts page in the browser. Service accounts is a console label, keep it in English."),
                    url: KeyTutorialLinks.firebaseServiceAccounts,
                    button: .tutorialFirebaseServiceAccounts,
                    copyButton: .copyTutorialFirebaseServiceAccounts
                ))
            ),
            TutorialStep(
                text: String(localized: "Generate new private key"),
                detail: String(localized: "Under Firebase Admin SDK, tap \"Generate new private key\", then \"Generate key\" to confirm. You need the Owner or Editor role on the project.",
                               comment: "Add Firebase account, JSON key tutorial: how to create the key. Firebase Admin SDK, Generate new private key, Generate key, Owner and Editor are Firebase console labels, keep them in English.")
            ),
            KeyTutorialLinks.importJSONStep
        ]
    }

    static var caption: String {
        String(localized: "For Analytics, also enable the Google Analytics Data API in this project. If access is denied, add the service account e-mail (client_email in the file) as a Viewer of the Analytics property.",
               comment: "Add Firebase account, JSON key tutorial: caption below the steps. Google Analytics Data API, client_email and Viewer stay in English.")
    }

    /// Below the caption: the API it asks to enable.
    static var captionLink: TutorialLink {
        KeyTutorialLinks.link(
            String(localized: "Open the Google Analytics Data API",
                   comment: "Add Firebase account, JSON key tutorial: link below the caption that opens the Google Analytics Data API in Google Cloud. Google Analytics Data API stays in English."),
            url: KeyTutorialLinks.analyticsDataAPI,
            button: .tutorialAnalyticsDataAPI,
            copyButton: .copyTutorialAnalyticsDataAPI
        )
    }
}

// MARK: - Google Play key tutorial

/// The steps of "How to set up the service account" for Google Play. Kept
/// apart from the view so the console pages can be pinned by tests.
enum GooglePlayKeyTutorial {

    static var steps: [TutorialStep] {
        [
            TutorialStep(
                text: String(localized: "Open Google Cloud Console"),
                detail: String(localized: "Go to console.cloud.google.com and select the project that will own the service account.")
            ),
            TutorialStep(
                text: String(localized: "Enable the Reporting API"),
                detail: String(localized: "In APIs & Services › Library, search for \"Google Play Developer Reporting API\" and tap Enable."),
                action: .link(KeyTutorialLinks.link(
                    String(localized: "Open the Reporting API",
                           comment: "Add Google Play account, service account tutorial: button that opens the Google Play Developer Reporting API page in Google Cloud."),
                    url: KeyTutorialLinks.playReportingAPI,
                    button: .tutorialPlayReportingAPI,
                    copyButton: .copyTutorialPlayReportingAPI
                ))
            ),
            TutorialStep(
                text: String(localized: "Create a service account"),
                detail: String(localized: "In IAM & Admin › Service Accounts, create a service account. It doesn't need any Google Cloud role."),
                action: .link(KeyTutorialLinks.link(
                    String(localized: "Open Service Accounts in Google Cloud",
                           comment: "Add Google Play account, service account tutorial: button that opens the Service Accounts page of Google Cloud. Service Accounts is a console label, keep it in English."),
                    url: KeyTutorialLinks.googleCloudServiceAccounts,
                    button: .tutorialGCPServiceAccounts,
                    copyButton: .copyTutorialGCPServiceAccounts
                ))
            ),
            TutorialStep(
                text: String(localized: "Create a JSON key"),
                detail: String(localized: "Open the service account, go to Keys › Add key › Create new key, choose JSON and download the file.")
            ),
            TutorialStep(
                text: String(localized: "Invite it in Play Console"),
                detail: String(localized: "In play.google.com/console, go to Users and permissions, invite the service account e-mail and grant at least \"View app information (read-only)\"."),
                action: .link(KeyTutorialLinks.link(
                    String(localized: "Open Users and permissions",
                           comment: "Add Google Play account, service account tutorial: button that opens Users and permissions in Play Console. Users and permissions is a console label, keep it in English."),
                    url: KeyTutorialLinks.playUsersAndPermissions,
                    button: .tutorialPlayUsersPermissions,
                    copyButton: .copyTutorialPlayUsersPermissions
                ))
            ),
            KeyTutorialLinks.importJSONStep
        ]
    }

    static var caption: String {
        String(localized: "Play Console access can take a while (sometimes hours) to propagate. If no apps show up right away, try again later.")
    }
}

// MARK: - Links

/// The console pages the key tutorials open, and what they share.
enum KeyTutorialLinks {

    // Constant, well-formed URLs: the force unwraps cannot fail.

    /// Firebase's project picker (`_`), then Settings › Service accounts.
    static let firebaseServiceAccounts = URL(string: "https://console.firebase.google.com/project/_/settings/serviceaccounts/adminsdk")!
    static let analyticsDataAPI = URL(string: "https://console.cloud.google.com/apis/library/analyticsdata.googleapis.com")!
    static let playReportingAPI = URL(string: "https://console.cloud.google.com/apis/library/playdeveloperreporting.googleapis.com")!
    static let googleCloudServiceAccounts = URL(string: "https://console.cloud.google.com/iam-admin/serviceaccounts")!
    /// Play asks for the developer account, then opens Users and permissions.
    static let playUsersAndPermissions = URL(string: "https://play.google.com/console/users-and-permissions")!
    /// Users and Access › Integrations › App Store Connect API (team keys).
    static let appStoreConnectAPI = URL(string: "https://appstoreconnect.apple.com/access/integrations/api")!
    /// Users and Access › People. There is no generic address of one's own
    /// profile, so the step says to select your own name.
    static let appStoreConnectPeople = URL(string: "https://appstoreconnect.apple.com/access/users")!

    /// A console link of a key tutorial, reported as its own `button`, with
    /// a "Copy Link" (its own `copyButton`) for users who follow the guide on
    /// a computer.
    static func link(_ title: String, url: URL, button: AnalyticsButton, copyButton: AnalyticsButton) -> TutorialLink {
        TutorialLink(
            item: StackExternalLinkItem(title: title, systemImage: "safari", url: url, button: button),
            copyButton: copyButton
        )
    }

    /// The last step of the service account tutorials (Firebase, Google Play).
    static var importJSONStep: TutorialStep {
        TutorialStep(
            text: String(localized: "Import the .json file"),
            detail: String(localized: "Your browser downloads a .json file. Tap the button below and pick it (on iPhone it's usually in Files › Downloads), or paste its content. If you downloaded it on a computer, AirDrop it or save it to iCloud Drive first.",
                           comment: "Add Firebase or Google Play account, key tutorial: last step. Files › Downloads, AirDrop and iCloud Drive: use the official Apple names of your language."),
            action: .importFile(title: String(localized: "Import .json file"))
        )
    }
}
