import Foundation

// The step-by-step messages of store account requests
// (`StoreAccountPermissionRequest`): a greeting with the ask, the exact
// values, numbered steps, a closing line, then the App Store link. Built only
// from display values: never a token, a key, an account id or a StackConnect
// URL. Product and menu names (Pub/Sub Admin, IAM, APIs & Services,
// Monetization setup, Users and Access, App Manager, …) stay as the consoles
// show them.

extension PermissionRequestMessage {

    /// Google's own account that publishes Real-time developer notifications
    /// to the topic (without the IAM `serviceAccount:` prefix).
    static let googlePlayPublisherEmail = "google-play-developer-notifications@system.gserviceaccount.com"
    /// Domain restricted sharing, by its constraint id.
    static let domainRestrictedSharingConstraint = "constraints/iam.allowedPolicyMemberDomains"
    /// App Store Connect › Users and Access › Integrations › App Store
    /// Connect API.
    static let appStoreConnectAPIKeysLink = "https://appstoreconnect.apple.com/access/integrations/api"
    /// Google Play Console's home: no developer account id or app id is
    /// known here, so the console picks the account and the app list.
    static let playConsoleLink = "https://play.google.com/console"

    /// Any request: a code host permission or a store account step.
    static func make(_ request: PermissionRequest) -> PermissionRequestMessage {
        switch request {
        case .codeHost(let request):     return make(request)
        case .storeAccount(let request): return make(request)
        case .firebaseAccess(let request): return make(request)
        }
    }

    static func make(_ request: StoreAccountPermissionRequest) -> PermissionRequestMessage {
        switch request {
        case .pubSubAdmin(let projectId, let email):
            return pubSubAdmin(projectId: projectId, serviceAccountEmail: email)
        case .enablePubSubAPI(let projectId):
            return enablePubSubAPI(projectId: projectId)
        case .allowGooglePlayPublisher(let projectId):
            return allowGooglePlayPublisher(projectId: projectId)
        case .playConsoleNotifications(let topicName, let appNames):
            return playConsoleNotifications(topicName: topicName, appNames: appNames)
        case .appStoreConnectKey(let purpose):
            return appStoreConnectKey(purpose)
        }
    }

    // MARK: - Google Cloud

    private static func pubSubAdmin(projectId: String, serviceAccountEmail: String?) -> PermissionRequestMessage {
        let email = serviceAccountEmail.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        var values = [projectLine(projectId)]
        if let email {
            values.append(String(localized: "Service account: \(email)",
                                 comment: "Ask an Admin message line (Google Cloud). Argument: the service account email."))
        }
        let principalStep = email.map {
            String(localized: "In New principals, enter: \($0)",
                   comment: "Ask an Admin message step (Google Cloud IAM). Argument: the service account email. 'New principals' is Google Cloud's field name: keep it.")
        } ?? String(localized: "In New principals, enter the service account of the StackConnect key.",
                    comment: "Ask an Admin message step (Google Cloud IAM), when the service account email is unknown. 'New principals' is Google Cloud's field name: keep it.")
        return compose(
            greeting: String(localized: "Hi, could you give a service account the Pub/Sub Admin role in Google Cloud? I need it for Google Play revenue alerts in StackConnect.",
                             comment: "First line of the Ask an Admin message: the service account lacks Pub/Sub rights. 'Pub/Sub Admin' is Google's role name: keep it."),
            values: values,
            steps: [
                String(localized: "Open IAM for the project: \(iamLink(projectId))",
                       comment: "Ask an Admin message step (Google Cloud). Argument: the IAM page link. 'IAM' is Google Cloud's name: keep it."),
                String(localized: "Click Grant access.",
                       comment: "Ask an Admin message step (Google Cloud IAM). 'Grant access' is Google Cloud's button name: keep it."),
                principalStep,
                String(localized: "In Select a role, choose Pub/Sub Admin.",
                       comment: "Ask an Admin message step (Google Cloud IAM). 'Select a role' and 'Pub/Sub Admin' are Google Cloud's names: keep them."),
                String(localized: "Click Save.",
                       comment: "Ask an Admin message step (Google Cloud). 'Save' is the console's button name.")
            ],
            closing: [retryClosing],
            subject: googleCloudSubject(projectId)
        )
    }

    private static func enablePubSubAPI(projectId: String) -> PermissionRequestMessage {
        compose(
            greeting: String(localized: "Hi, could you turn on the Cloud Pub/Sub API in Google Cloud? I need it for Google Play revenue alerts in StackConnect.",
                             comment: "First line of the Ask an Admin message: the Pub/Sub API is off in the project. 'Cloud Pub/Sub API' is Google's name: keep it."),
            values: [projectLine(projectId)],
            steps: [
                String(localized: "Open the Cloud Pub/Sub API in APIs & Services › Library: \(pubSubAPILink(projectId))",
                       comment: "Ask an Admin message step (Google Cloud). Argument: the API's page link. 'Cloud Pub/Sub API', 'APIs & Services' and 'Library' are Google Cloud's names: keep them."),
                String(localized: "Click Enable.",
                       comment: "Ask an Admin message step (Google Cloud). 'Enable' is Google Cloud's button name.")
            ],
            closing: [
                String(localized: "It can take a few minutes to apply.",
                       comment: "Ask an Admin message line: enabling the Pub/Sub API takes a few minutes."),
                retryClosing
            ],
            subject: googleCloudSubject(projectId)
        )
    }

    private static func allowGooglePlayPublisher(projectId: String) -> PermissionRequestMessage {
        compose(
            greeting: String(localized: "Hi, could you allow Google Play in our Google Cloud organization policy? Domain restricted sharing blocks Google Play from publishing to the Pub/Sub topic of Google Play revenue alerts in StackConnect.",
                             comment: "First line of the Ask an Admin message: an organization policy blocks Google Play's publisher grant. 'Domain restricted sharing' and 'Pub/Sub' are Google's names: keep them."),
            values: [
                projectLine(projectId),
                String(localized: "Principal to allow: \(googlePlayPublisherEmail)",
                       comment: "Ask an Admin message line (Google Cloud). Argument: Google Play's service account email."),
                String(localized: "Policy: Domain restricted sharing (\(domainRestrictedSharingConstraint))",
                       comment: "Ask an Admin message line (Google Cloud). Argument: the constraint id. 'Domain restricted sharing' is Google's policy name: keep it.")
            ],
            steps: [
                String(localized: "Open the policy for the project: \(organizationPolicyLink(projectId))",
                       comment: "Ask an Admin message step (Google Cloud). Argument: the organization policy page link."),
                String(localized: "Click Manage policy, choose Override parent's policy, and add a rule that allows the principal above for this project (for example, Allow all).",
                       comment: "Ask an Admin message step (Google Cloud). 'Manage policy', 'Override parent's policy' and 'Allow all' are Google Cloud's names: keep them."),
                String(localized: "Click Set policy.",
                       comment: "Ask an Admin message step (Google Cloud). 'Set policy' is Google Cloud's button name: keep it.")
            ],
            closing: [
                String(localized: "Once it works, you can restore the policy: the access already granted stays.",
                       comment: "Ask an Admin message line (Google Cloud): Domain restricted sharing isn't retroactive, so the admin may restore the stricter policy afterwards."),
                retryClosing
            ],
            subject: String(localized: "Google Cloud organization policy request: \(projectId)",
                            comment: "Subject line (e.g. for Mail) of the Ask an Admin message about an organization policy. Argument: the Google Cloud project id.")
        )
    }

    // MARK: - Play Console

    private static func playConsoleNotifications(topicName: String, appNames: [String]) -> PermissionRequestMessage {
        let apps = appNames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var values = [String(localized: "Topic name: \(topicName)",
                             comment: "Ask an Admin message line (Play Console). Argument: the Pub/Sub topic name to paste.")]
        if !apps.isEmpty {
            let list = apps.formatted(.list(type: .and))
            values.append(String(localized: "Apps: \(list)",
                                 comment: "Ask an Admin message line (Play Console). Argument: the apps' names, as a list."))
        }
        var closing: [String] = []
        if apps.count > 1 {
            closing.append(String(localized: "Repeat these steps for each app above.",
                                  comment: "Ask an Admin message line (Play Console): the topic is set app by app."))
        }
        closing.append(String(localized: "Let me know when it's done.",
                              comment: "Closing line of the message asking someone to finish a Play Console step."))
        closing.append(String(localized: "Thanks!", comment: "Last line of the message asking a manager or admin to grant a permission."))
        return compose(
            greeting: String(localized: "Hi, could you finish a setting in Google Play Console? It sends the app's purchase and subscription notifications to StackConnect.",
                             comment: "First line of the message asking someone with Play Console access to set up Real-time developer notifications."),
            values: values,
            steps: [
                String(localized: "Open Google Play Console and select the app: \(playConsoleLink)",
                       comment: "Play Console step message. Argument: the Google Play Console link."),
                String(localized: "Go to Monetize with Play › Monetization setup.",
                       comment: "Play Console step message. 'Monetize with Play' and 'Monetization setup' are Play Console's menu names: keep them."),
                String(localized: "Turn on Real-time developer notifications.",
                       comment: "Play Console step message. 'Real-time developer notifications' is Google's feature name: keep it."),
                String(localized: "In Topic name, paste: \(topicName)",
                       comment: "Play Console step message. Argument: the Pub/Sub topic name. 'Topic name' is Play Console's field name: keep it."),
                String(localized: "Turn on notifications for one-time products too.",
                       comment: "Play Console step message: also get notifications for one-time products."),
                String(localized: "Click Save changes.",
                       comment: "Play Console step message. 'Save changes' is Play Console's button name: keep it."),
                String(localized: "Click Send test notification.",
                       comment: "Play Console step message. 'Send test notification' is Play Console's button name: keep it.")
            ],
            closing: closing,
            subject: String(localized: "Google Play Console setup request",
                            comment: "Subject line (e.g. for Mail) of the message asking someone to set up Real-time developer notifications in Play Console.")
        )
    }

    // MARK: - App Store Connect

    private static func appStoreConnectKey(_ purpose: StoreAccountPermissionRequest.AppStoreConnectKeyPurpose) -> PermissionRequestMessage {
        let greeting: String
        switch purpose {
        case .webhooks:
            greeting = String(localized: "Hi, could you create an App Store Connect API key for me? My key can't manage webhooks, which StackConnect needs for App Store alerts. Only the Account Holder or an Admin can create one.",
                              comment: "First line of the Ask an Admin message: the App Store Connect key's role can't manage webhooks. 'Account Holder' and 'Admin' are App Store Connect role names.")
        case .serverNotifications:
            greeting = String(localized: "Hi, could you create an App Store Connect API key for me? My key can't change the apps' App Store Server Notifications URL, which StackConnect needs for revenue alerts. Only the Account Holder or an Admin can create one.",
                              comment: "First line of the Ask an Admin message: the App Store Connect key's role can't set the App Store Server Notifications URL. 'App Store Server Notifications', 'Account Holder' and 'Admin' are Apple's names.")
        }
        return compose(
            greeting: greeting,
            values: [],
            steps: [
                String(localized: "In App Store Connect, go to Users and Access › Integrations › App Store Connect API › Team Keys: \(appStoreConnectAPIKeysLink)",
                       comment: "Ask an Admin message step (App Store Connect). Argument: the page link. 'Users and Access', 'Integrations', 'App Store Connect API' and 'Team Keys' are App Store Connect's menu names: keep them."),
                String(localized: "Click Generate API Key (or the + button).",
                       comment: "Ask an Admin message step (App Store Connect). 'Generate API Key' is App Store Connect's button name: keep it."),
                String(localized: "Name it, for example StackConnect, and choose the App Manager role (or Admin).",
                       comment: "Ask an Admin message step (App Store Connect). 'App Manager' and 'Admin' are App Store Connect role names: keep them."),
                String(localized: "Click Generate, then Download API Key to get the .p8 file. It can be downloaded only once.",
                       comment: "Ask an Admin message step (App Store Connect). 'Generate' and 'Download API Key' are App Store Connect's button names: keep them."),
                String(localized: "Send me the Issuer ID (shown above the keys), the Key ID and the .p8 file through a secure channel, like a password manager share, not a plain chat or email.",
                       comment: "Ask an Admin message step (App Store Connect). 'Issuer ID' and 'Key ID' are App Store Connect's names: keep them.")
            ],
            closing: [
                String(localized: "I'll reconnect the account in StackConnect with the new key.",
                       comment: "Closing line of the Ask an Admin message for a new App Store Connect API key."),
                String(localized: "Thanks!", comment: "Last line of the message asking a manager or admin to grant a permission.")
            ],
            subject: String(localized: "App Store Connect API key request",
                            comment: "Subject line (e.g. for Mail) of the Ask an Admin message for a new App Store Connect API key.")
        )
    }

    // MARK: - Composition

    /// Greeting, values, numbered steps, closing lines, then the App Store
    /// link: paragraphs apart.
    static func compose(greeting: String, values: [String], steps: [String], closing: [String],
                                subject: String) -> PermissionRequestMessage {
        var sections = [greeting]
        if !values.isEmpty {
            sections.append(values.joined(separator: "\n"))
        }
        sections.append(steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        sections.append(closing.joined(separator: "\n"))
        sections.append(String(localized: "Download StackConnect: \(appStoreLink)",
                               comment: "Permission request message line. Argument: StackConnect's App Store link."))
        return PermissionRequestMessage(text: sections.joined(separator: "\n\n"), subject: subject)
    }

    static func projectLine(_ projectId: String) -> String {
        String(localized: "Project: \(projectId)", comment: "Permission request message line. Argument: the Azure DevOps project.")
    }

    /// "Let me know …" and "Thanks!" for the errors the person retries.
    static var retryClosing: String {
        [
            String(localized: "Let me know when it's done and I'll try again in StackConnect.",
                   comment: "Closing line of the Ask an Admin message for a Google Cloud fix."),
            String(localized: "Thanks!", comment: "Last line of the message asking a manager or admin to grant a permission.")
        ].joined(separator: "\n")
    }

    static func googleCloudSubject(_ projectId: String) -> String {
        String(localized: "Google Cloud access request: \(projectId)",
               comment: "Subject line (e.g. for Mail) of the Ask an Admin message for a Google Cloud project. Argument: the project id.")
    }

    // MARK: - Links

    static func iamLink(_ projectId: String) -> String {
        "https://console.cloud.google.com/iam-admin/iam?project=\(queryValue(projectId))"
    }

    static func pubSubAPILink(_ projectId: String) -> String {
        "https://console.cloud.google.com/apis/library/pubsub.googleapis.com?project=\(queryValue(projectId))"
    }

    static func organizationPolicyLink(_ projectId: String) -> String {
        "https://console.cloud.google.com/iam-admin/orgpolicies/iam-allowedPolicyMemberDomains?project=\(queryValue(projectId))"
    }

    /// Project ids are `[a-z0-9-]`; anything else is escaped all the same.
    private static func queryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))) ?? value
    }
}
