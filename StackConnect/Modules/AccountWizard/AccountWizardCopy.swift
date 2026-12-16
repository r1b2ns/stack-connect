import Foundation

/// The wizard's copy, in one place. App Review rules (keep them when
/// editing): a store is only named on its own path, the email and password
/// method never reads as "Sign in with Apple", and no method gets a
/// "Recommended" badge (email and password, while its flag is ON, is
/// spotlighted only by its position and a plain fact).
enum AccountWizardCopy {

    // MARK: - Header

    static func headerTitle(for state: AccountWizardUiState) -> String {
        if state.entry.isReconnect {
            return String(localized: "Reconnect Account", comment: "Account wizard: navigation title while reconnecting an account.")
        }
        guard let kind = state.kind?.kind, state.step != .type else {
            return String(localized: "Add Account")
        }
        return title(of: kind)
    }

    /// "Step 2 of 4 · Credentials".
    static func stepLabel(for state: AccountWizardUiState) -> String {
        let short = shortTitle(of: state.step, state: state)
        return String(localized: "Step \(state.stepIndex + 1) of \(state.stepCount) · \(short)",
                      comment: "Account wizard: above the step title. Arguments: the step number, the number of steps, the step's short name.")
    }

    static func shortTitle(of step: AccountWizardStep, state: AccountWizardUiState) -> String {
        switch step {
        case .type:
            return String(localized: "Type", comment: "Account wizard: short name of the account type step.")
        case .method:
            return String(localized: "Method", comment: "Account wizard: short name of the connection method step.")
        case .credentials:
            return state.method?.authStyle == .webSignIn
                ? String(localized: "Sign In", comment: "Account wizard: short name of the web sign-in step.")
                : String(localized: "Credentials", comment: "Account wizard: short name of the credentials step.")
        case .code:
            return String(localized: "Code", comment: "Account wizard: short name of the verification code step.")
        case .items:
            switch state.kind?.selection?.kind {
            case .team?:     return String(localized: "Teams", comment: "Account wizard: short name of the team selection step.")
            case .apps?:     return String(localized: "Apps")
            case .projects?: return String(localized: "Projects")
            case .repositories?: return String(localized: "Repositories", comment: "Code host: the repositories of an account (step and section title).")
            case nil:        return ""
            }
        case .review:
            // Its own key: "Review" is also a customer review (pt-BR
            // "Avaliação"), which reads wrong as the step that checks the account.
            return String(localized: "accountWizard.step.review", defaultValue: "Review", comment: "Account wizard: short name of the last step, where the user checks the account before saving it (to review, not a customer review).")
        }
    }

    // MARK: - Step titles

    static func title(for state: AccountWizardUiState) -> String {
        switch state.step {
        case .type:
            return String(localized: "What account do you want to connect?", comment: "Account wizard: title of the account type step.")
        case .method:
            return String(localized: "How do you want to connect?", comment: "Account wizard: title of the connection method step.")
        case .credentials:
            if state.entry.isReconnect, state.method == .accessToken {
                return String(localized: "New Access Token", comment: "Account wizard: title when replacing the token of a GitHub, GitLab or Azure DevOps account.")
            }
            if state.entry.isReconnect {
                return state.method == .scexportFile
                    ? String(localized: "Import Again", comment: "Account wizard: title when re-importing the file of an expired shared account.")
                    : String(localized: "Sign In Again", comment: "Account wizard: title when reconnecting a personal sign-in.")
            }
            switch state.method {
            case .teamApiKey?, .individualApiKey?:
                return String(localized: "API Key Details", comment: "Account wizard: credentials step title of the App Store Connect API key.")
            case .appleIdSignIn?:  return String(localized: "Sign in to App Store Connect",
                                                 comment: "Title of the App Store Connect email and password screen. Must not read as Apple's \"Sign in with Apple\".")
            case .googleSignIn?:   return String(localized: "Sign In with Your Google Account", comment: "Account wizard: credentials step title of the Google sign-in.")
            case .serviceAccount?: return String(localized: "Service Account Key", comment: "Account wizard: credentials step title of a Google service account JSON key.")
            case .scexportFile?:   return String(localized: "File and Password", comment: "Account wizard: credentials step title of an import.")
            case .accessToken?:    return String(localized: "Personal Access Token", comment: "Accounts lists: how a GitHub, GitLab or Azure DevOps account is connected.")
            case nil:              return ""
            }
        case .code:
            return String(localized: "Verification Code", comment: "Account wizard: title of the two-factor code step.")
        case .items:
            switch state.kind?.selection?.kind {
            case .team?:     return String(localized: "Choose Teams")
            case .apps?:     return String(localized: "Choose the Apps", comment: "Account wizard: title of the Google Play app selection step.")
            case .projects?: return String(localized: "Choose the Projects", comment: "Account wizard: title of the Firebase project selection step.")
            case .repositories?: return String(localized: "Choose the Repositories", comment: "Account wizard: title of the code host repository selection step.")
            case nil:        return ""
            }
        case .review:
            return String(localized: "Review and Name", comment: "Account wizard: title of the review step.")
        }
    }

    static func caption(for state: AccountWizardUiState, featureFlags: FeatureFlags = .shared) -> String? {
        switch state.step {
        case .type:
            return String(localized: "The next steps adjust to the type you choose.", comment: "Account wizard: caption of the account type step.")
        case .method:
            return String(localized: "Choose one. You can add another one later.", comment: "Account wizard: caption of the connection method step (two or three ways to connect).")
        case .credentials:
            if let account = state.reconnectAccount {
                let name = account.name
                switch state.method {
                case .accessToken?:
                    return String(localized: "Paste a new token for “\(name)”. Its repositories stay as they are.",
                                  comment: "Account wizard: replacing the token of a code host account. The placeholder is the account name.")
                case .appleIdSignIn?:
                    return String(localized: "The session of “\(name)” expired. Use the same Apple ID.",
                                  comment: "Account wizard: reconnecting an email and password account. The placeholder is the account name.")
                case .googleSignIn?:
                    return String(localized: "The sign-in of “\(name)” expired. Sign in with the same Google account.",
                                  comment: "Account wizard: reconnecting a Google account. The placeholder is the account name.")
                default:
                    return String(localized: "“\(name)” expired. Import a new file of this account and its password.",
                                  comment: "Account wizard: re-importing an expired shared account. The placeholder is the account name.")
                }
            }
            switch state.method {
            case .teamApiKey?:
                return String(localized: "In App Store Connect › Users and Access › Integrations › App Store Connect API › Team Keys.",
                              comment: "Account wizard: where a team API key is created.")
            case .individualApiKey?:
                return String(localized: "In App Store Connect › Users and Access › your user › Individual API Key.",
                              comment: "Account wizard: where an individual API key is created (the user's own profile in Users and Access, its \"Individual API Key\" section).")
            case .appleIdSignIn?:
                return String(localized: "Use the email and password of the Apple ID you use in App Store Connect.",
                              comment: "Account wizard: caption of the email and password step.")
            case .googleSignIn?:
                return String(localized: "You sign in on Google's page and come back here.", comment: "Account wizard: caption of the Google sign-in step.")
            case .serviceAccount?:
                return state.kind?.kind == .provider(.googlePlay)
                    ? String(localized: "Do this once in Google Cloud and Play Console. Access can take a few hours to apply.",
                             comment: "Account wizard: caption of the Google Play service account step.")
                    : String(localized: "In the Firebase console: Settings › Service accounts › Generate new private key.",
                             comment: "Account wizard: caption of the Firebase service account step.")
            case .scexportFile?:
                return String(localized: ".scexport files are encrypted with the password set when exporting.",
                              comment: "Account wizard: caption of the import step.")
            case .accessToken?:
                return accessTokenCaption(featureFlags: featureFlags)
            case nil:
                return nil
            }
        case .code:
            return String(localized: "Enter the code Apple sent to your devices or phone.", comment: "Account wizard: caption of the two-factor code step.")
        case .items:
            switch state.kind?.selection?.kind {
            case .team?:     return String(localized: "This Apple ID belongs to these App Store Connect teams.", comment: "Account wizard: caption of the team selection step.")
            case .apps?:     return String(localized: "Apps this account can access in Play Console.", comment: "Account wizard: caption of the Google Play app selection step.")
            case .projects?: return String(localized: "Projects this account can access.", comment: "Account wizard: caption of the Firebase project selection step.")
            case .repositories?: return String(localized: "Repositories this token can read.", comment: "Account wizard: caption of the code host repository selection step.")
            case nil:        return nil
            }
        case .review:
            return String(localized: "The name only appears in StackConnect, so you can recognize the account.", comment: "Account wizard: caption of the review step.")
        }
    }

    /// The code host token step's caption: read only, or read only by
    /// default with optional write access, for CI actions
    /// (`codeHostCIWrites`) and pull request reviews and merges (on with
    /// `codeBrowsing`).
    static func accessTokenCaption(featureFlags: FeatureFlags = .shared) -> String {
        if featureFlags.allowsCodeHostCIWrites {
            return String(localized: "code.write.wizard.caption",
                          defaultValue: "Read-only by default. Add write access only if you want to run pipelines, review or merge pull requests from the app.",
                          comment: "Account wizard: caption of the code host token step when CI actions (restart, cancel, run) and pull request reviews and merges are available.")
        }
        if featureFlags.allowsCodePullRequestReviews {
            return String(localized: "code.review.wizard.caption",
                          defaultValue: "Read-only by default. Add write access only if you want to review or merge pull requests from the app.",
                          comment: "Account wizard: caption of the code host token step when pull request reviews and merges are available (CI actions aren't).")
        }
        return String(localized: "Read-only: StackConnect never changes anything on your repositories.",
                      comment: "Account wizard: caption of the code host token step.")
    }

    // MARK: - Kinds

    static func title(of kind: AccountWizardKind) -> String {
        switch kind {
        case .provider(let provider): return provider.displayName
        case .importFile:             return String(localized: "Import from Another Device", comment: "Account wizard: the import kind of the Type step (a StackConnect export file, not an API key).")
        }
    }

    static func subtitle(of kind: AccountWizardKind) -> String {
        switch kind {
        case .provider(.apple):
            return String(localized: "Apps, builds, TestFlight and reviews", comment: "Account wizard: what an App Store Connect account gives.")
        case .provider(.googlePlay):
            return String(localized: "Apps, releases, reviews and users", comment: "Account wizard: what a Google Play account gives.")
        case .provider(.firebase):
            return String(localized: "Projects, Remote Config and Messaging", comment: "Account wizard: what a Firebase account gives.")
        case .provider(.github):
            return String(localized: "Repositories, Actions runs and pull requests", comment: "Account wizard: what a GitHub account gives.")
        case .provider(.gitlab):
            return String(localized: "Projects, pipelines and merge requests", comment: "Account wizard: what a GitLab account gives.")
        case .provider(.azureDevOps):
            return String(localized: "Repositories, builds and pull requests", comment: "Account wizard: what an Azure DevOps account gives.")
        case .importFile:
            return String(localized: "A StackConnect export file (.scexport) from another device. Not an API key.", comment: "Account wizard: subtitle of the import kind of the Type step.")
        }
    }

    /// "API key or email and password".
    static func methodsLabel(of kind: AccountWizardKindConfig) -> String {
        kind.methods.map(label(of:)).formatted(.list(type: .or).locale(.app))
    }

    static func systemImage(of kind: AccountWizardKind) -> String {
        switch kind {
        case .provider(let provider): return provider.iconName
        case .importFile:             return "square.and.arrow.down"
        }
    }

    // MARK: - Methods

    /// The short name of a method (Type rows, the Review summary).
    static func label(of method: AccountWizardMethod) -> String {
        switch method {
        case .teamApiKey:       return String(localized: "Team API key", comment: "Account wizard: short name of the App Store Connect team API key method.")
        case .individualApiKey: return String(localized: "Individual API key", comment: "Account wizard: short name of the App Store Connect individual API key method.")
        case .appleIdSignIn:  return String(localized: "Email and password", comment: "Account wizard: short name of the App Store Connect email and password method.")
        case .googleSignIn:   return String(localized: "Google account", comment: "Account wizard: short name of the Google sign-in method.")
        case .serviceAccount: return String(localized: "Service account", comment: "Account wizard: short name of the service account method.")
        case .scexportFile:   return String(localized: ".scexport file", comment: "Account wizard: short name of the import method.")
        case .accessToken:    return String(localized: "Personal access token", comment: "Account wizard: short name of the code host token method.")
        }
    }

    /// The Method step card of `method` on `provider`'s path: title, who it's
    /// for, and a neutral glyph (never the Apple logo). `nil` for the import.
    static func methodCard(of method: AccountWizardMethod, provider: ProviderType) -> (title: String, message: String, systemImage: String)? {
        switch method {
        case .teamApiKey:
            return (String(localized: "Team API Key", comment: "Account wizard Method step: card of the App Store Connect team API key."),
                    String(localized: "For Admins. Access for the whole team.", comment: "Account wizard Method step: who the team API key is for."),
                    "person.3.fill")
        case .individualApiKey:
            return (String(localized: "Individual API Key", comment: "Account wizard Method step: card of the App Store Connect individual API key."),
                    String(localized: "For any team member. Uses your own access level.", comment: "Account wizard Method step: who the individual API key is for."),
                    "person.crop.circle.fill")
        case .appleIdSignIn:
            return (AccountConnectionMethod.appleIdSignIn.title,
                    String(localized: "Sign in with your App Store Connect email and password.", comment: "Account wizard Method step: the email and password card. Must not read as Apple's \"Sign in with Apple\"."),
                    AccountConnectionMethod.appleIdSignIn.systemImage)
        case .googleSignIn, .serviceAccount:
            guard let connectionMethod = method.connectionMethod else { return nil }
            return (connectionMethod.title, connectionMethod.summary(for: provider), connectionMethod.systemImage)
        case .scexportFile, .accessToken:
            return nil
        }
    }

    /// The plain fact under the first method card (email and password
    /// while the `appleIdSignIn` flag is ON). A fact, never a "Recommended".
    static func methodFact(of method: AccountWizardMethod) -> String? {
        switch method {
        case .appleIdSignIn:
            return String(localized: "About 1 minute · No computer needed",
                          comment: "Account wizard Method step: plain fact under the email and password card. Not a recommendation badge.")
        default:
            return nil
        }
    }

    /// Method step: header of the group with the Team and Individual API Key
    /// rows (only while email and password is listed first, above them).
    static var apiKeyGroupHeader: String {
        String(localized: "API Key")
    }

    /// Method step: what the API keys offer over email and password, so the
    /// choice is informed.
    static var apiKeyGroupFooter: String {
        String(localized: "Keys keep working in the background and can be shared with your team. They're created on the App Store Connect website.",
               comment: "Account wizard Method step: footer of the API Key group (Team and Individual API Key), under the email and password card.")
    }

    // MARK: - Email and password from the API key form

    /// The row on top of the API key Credentials step (`appleIdSignIn` ON).
    static var switchToEmailAndPasswordTitle: String {
        String(localized: "No computer nearby? Use email and password",
               comment: "Account wizard, API key Credentials step: row that switches to the App Store Connect email and password sign-in. Must not read as Apple's \"Sign in with Apple\".")
    }

    /// The rescue prompt shown once when cancelling the API key Credentials
    /// step (`appleIdSignIn` ON).
    static var rescueTitle: String {
        String(localized: "Don't have a key at hand?",
               comment: "Account wizard: title of the prompt shown when cancelling on the API key step, offering email and password instead.")
    }

    static var rescueMessage: String {
        String(localized: "Sign in with your App Store Connect email and password instead. It takes about a minute.",
               comment: "Account wizard: message of the prompt shown when cancelling on the API key step. Must not read as Apple's \"Sign in with Apple\".")
    }

    static var rescueAccept: String {
        String(localized: "Use Email and Password",
               comment: "Account wizard: cancel prompt button that switches to the App Store Connect email and password sign-in.")
    }

    static var rescueCancelAnyway: String {
        String(localized: "Cancel Anyway",
               comment: "Account wizard: cancel prompt button that closes the wizard.")
    }

    /// Review: where the credentials are kept.
    static func storage(of method: AccountWizardMethod, savesPassword: Bool) -> String {
        switch method {
        case .teamApiKey, .individualApiKey, .serviceAccount, .scexportFile:
            return String(localized: "The key, in this device's Keychain", comment: "Account wizard review: where a key file is stored.")
        case .accessToken:
            return String(localized: "The token, in this device's Keychain", comment: "Account wizard review: where a code host token is stored.")
        case .googleSignIn:
            return String(localized: "The sign-in, in this device's Keychain", comment: "Account wizard review: where a Google login is stored.")
        case .appleIdSignIn:
            return savesPassword
                ? String(localized: "The session and the password, in this device's Keychain", comment: "Account wizard review: email and password with Save password on.")
                : String(localized: "Only the session, in this device's Keychain", comment: "Account wizard review: email and password with Save password off.")
        }
    }

    // MARK: - Done

    static func doneTitle(for result: AccountWizardResult) -> String {
        if result.isReconnect {
            return String(localized: "Account Reconnected", comment: "Account wizard done screen: an account works again.")
        }
        return result.names.count > 1
            ? String(localized: "\(result.names.count) Accounts Connected", comment: "Account wizard done screen: several accounts added.")
            : String(localized: "Account Connected", comment: "Account wizard done screen: one account added.")
    }

    static func doneMessage(for result: AccountWizardResult, origin: AccountWizardOrigin = .standard) -> String {
        if result.isReconnect {
            return String(localized: "It syncs again now.", comment: "Account wizard done screen: after reconnecting.")
        }
        // The onboarding has no accounts list in sight: point back to it.
        if origin == .onboarding {
            return result.names.count > 1
                ? String(localized: "They're ready to use. Tap OK to continue the setup.", comment: "Account wizard done screen opened from the onboarding: several accounts added; OK goes back to the onboarding.")
                : String(localized: "It's ready to use. Tap OK to continue the setup.", comment: "Account wizard done screen opened from the onboarding: one account added; OK goes back to the onboarding.")
        }
        // Code hosts share one "Code" section of the accounts list.
        let store = result.provider.map { $0.category.groupTitle ?? $0.displayName } ?? ""
        return result.names.count > 1
            ? String(localized: "They're already in the \(store) group of your accounts list.", comment: "Account wizard done screen. The placeholder is the store, e.g. Firebase.")
            : String(localized: "It's already in the \(store) group of your accounts list.", comment: "Account wizard done screen. The placeholder is the store, e.g. Firebase.")
    }

    /// The done screen's closing button.
    static func doneCloseTitle(for action: AccountWizardDoneCloseAction) -> String {
        switch action {
        case .viewInList:
            return String(localized: "View in List", comment: "Account wizard done screen: closes the wizard on the accounts list.")
        case .done:
            return String(localized: "Done")
        case .ok:
            return String(localized: "OK")
        }
    }
}
