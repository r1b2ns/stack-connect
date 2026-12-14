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
                    onFileImported: { viewModel.privateKeyFileImported(fileName: $0) }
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
            ]
        )
    }

    // MARK: - Service account (Firebase, Google Play)

    private func buildServiceAccountKeySection(text: Binding<String>, header: String, footer: String) -> some View {
        Section {
            StackKeyFileInput(
                title: String(localized: "Service Account Key (JSON)"),
                text: text,
                importTitle: String(localized: "Import .json file"),
                allowedContentTypes: [.json],
                trackingScreen: .accountWizardCredentials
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
            caption: FirebaseKeyTutorial.caption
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
                    steps: [
                        TutorialStep(
                            text: String(localized: "Open Google Cloud Console"),
                            detail: String(localized: "Go to console.cloud.google.com and select the project that will own the service account.")
                        ),
                        TutorialStep(
                            text: String(localized: "Enable the Reporting API"),
                            detail: String(localized: "In APIs & Services › Library, search for \"Google Play Developer Reporting API\" and tap Enable.")
                        ),
                        TutorialStep(
                            text: String(localized: "Create a service account"),
                            detail: String(localized: "In IAM & Admin › Service Accounts, create a service account. It doesn't need any Google Cloud role.")
                        ),
                        TutorialStep(
                            text: String(localized: "Create a JSON key"),
                            detail: String(localized: "Open the service account, go to Keys › Add key › Create new key, choose JSON and download the file.")
                        ),
                        TutorialStep(
                            text: String(localized: "Invite it in Play Console"),
                            detail: String(localized: "In play.google.com/console, go to Users and permissions, invite the service account e-mail and grant at least \"View app information (read-only)\".")
                        ),
                        TutorialStep(
                            text: String(localized: "Import the .json file"),
                            detail: String(localized: "A .json file will be downloaded. Use \"Import .json file\" above to load it.")
                        )
                    ],
                    isShareable: false
                )
            ],
            caption: String(localized: "Play Console access can take a while (sometimes hours) to propagate. If no apps show up right away, try again later.")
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
                detail: String(localized: "Select the Integrations tab, then choose App Store Connect API. Make sure Team Keys is selected.")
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
            TutorialStep(
                text: String(localized: "Download the .p8 file"),
                detail: String(localized: "Tap \"Download API Key\" — this is the only time you can download it. Use \"Import .p8 file\" above to load it.")
            )
        ]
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
                               comment: "API key tutorial: individual keys, where and what access.")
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
            TutorialStep(
                text: String(localized: "Download the .p8 file"),
                detail: String(localized: "Tap \"Download API Key\" — this is the only time you can download it. Use \"Import .p8 file\" above to load it.")
            )
        ]
    }
}

// MARK: - Firebase key tutorial

/// The steps of "How to generate the JSON key" for Firebase. Kept apart from
/// the view so the console path can be pinned by tests. Mirrors the current
/// Firebase console: Settings (gear, below Project Overview) › Service
/// accounts › Firebase Admin SDK › Generate new private key › Generate key.
enum FirebaseKeyTutorial {

    static var steps: [TutorialStep] {
        [
            TutorialStep(
                text: String(localized: "Open Firebase Console"),
                detail: String(localized: "Go to console.firebase.google.com and select your project.")
            ),
            TutorialStep(
                text: String(localized: "Settings › Service accounts",
                             comment: "Add Firebase account, JSON key tutorial: step title. Settings and Service accounts are Firebase console labels, keep them in English."),
                detail: String(localized: "In the left menu, open Settings (the gear icon) and choose Service accounts.",
                               comment: "Add Firebase account, JSON key tutorial: where the service accounts page is in the Firebase console. Keep Settings and Service accounts in English.")
            ),
            TutorialStep(
                text: String(localized: "Generate new private key"),
                detail: String(localized: "Under Firebase Admin SDK, tap \"Generate new private key\", then \"Generate key\" to confirm. You need the Owner or Editor role on the project.",
                               comment: "Add Firebase account, JSON key tutorial: how to create the key. Firebase Admin SDK, Generate new private key, Generate key, Owner and Editor are Firebase console labels, keep them in English.")
            ),
            TutorialStep(
                text: String(localized: "Import the .json file"),
                detail: String(localized: "Your browser downloads a .json file. Load it with \"Import .json file\" in the Firebase Credentials box above, or paste its content.",
                               comment: "Add Firebase account, JSON key tutorial: last step. \"Import .json file\" and \"Firebase Credentials\" are this app's own button and section titles.")
            )
        ]
    }

    static var caption: String {
        String(localized: "For Analytics, also enable the Google Analytics Data API in this project. If access is denied, add the service account e-mail (client_email in the file) as a Viewer of the Analytics property.",
               comment: "Add Firebase account, JSON key tutorial: caption below the steps. Google Analytics Data API, client_email and Viewer stay in English.")
    }
}
