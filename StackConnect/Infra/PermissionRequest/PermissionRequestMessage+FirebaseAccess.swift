import Foundation

// The "Ask an Admin" messages of a Firebase permission error
// (`FirebaseAccessRequest`): same shape as the store account requests
// (greeting, values, numbered steps, closing, App Store link). Role and menu
// names (IAM, Grant access, New principals, Firebase Analytics Viewer,
// Property access management, Viewer) stay as the consoles show them.

extension PermissionRequestMessage {

    static func make(_ request: FirebaseAccessRequest) -> PermissionRequestMessage {
        switch request.resource {
        case .firebaseProject:
            return firebaseProjectAccess(request)
        case .analyticsProperty(let propertyId):
            return analyticsPropertyAccess(request, propertyId: propertyId)
        }
    }

    // MARK: - Firebase project (Google Cloud IAM)

    private static func firebaseProjectAccess(_ request: FirebaseAccessRequest) -> PermissionRequestMessage {
        let greeting: String
        let roleStep: String
        switch request.feature {
        case .analytics:
            greeting = String(localized: "Hi, could you give an account access to Google Analytics in our Firebase project? I need it to see analytics in StackConnect.",
                              comment: "First line of the Ask an Admin message: an account has no access to Analytics in a Firebase project.")
            roleStep = String(localized: "In Select a role, choose Firebase Analytics Viewer.",
                              comment: "Ask an Admin message step (Google Cloud IAM). 'Select a role' and 'Firebase Analytics Viewer' are Google Cloud's names: keep them.")
        case .messaging:
            greeting = String(localized: "Hi, could you give an account access to Cloud Messaging in our Firebase project? I need it to see delivery reports in StackConnect.",
                              comment: "First line of the Ask an Admin message: an account has no access to Cloud Messaging in a Firebase project. 'Cloud Messaging' is Google's name: keep it.")
            roleStep = String(localized: "In Select a role, choose Firebase Cloud Messaging Admin (or Firebase Admin).",
                              comment: "Ask an Admin message step (Google Cloud IAM). 'Select a role', 'Firebase Cloud Messaging Admin' and 'Firebase Admin' are Google Cloud's names: keep them.")
        case .remoteConfig:
            greeting = String(localized: "firebaseAccess.remoteConfig.greeting",
                              defaultValue: "Hi, could you give an account access to Remote Config in our Firebase project? I need it to see its parameters and versions in StackConnect.",
                              comment: "First line of the Ask an Admin message: an account has no access to Remote Config in a Firebase project. 'Remote Config' is Google's name: keep it.")
            roleStep = String(localized: "firebaseAccess.remoteConfig.role",
                              defaultValue: "In Select a role, choose Firebase Remote Config Viewer (or Firebase Remote Config Admin to publish too).",
                              comment: "Ask an Admin message step (Google Cloud IAM). 'Select a role', 'Firebase Remote Config Viewer' and 'Firebase Remote Config Admin' are Google Cloud's names: keep them.")
        }
        var values = [projectLine(request.projectId)]
        if let member = request.member {
            values.append(accountLine(member))
        }
        let principalStep = request.member.map {
            String(localized: "In New principals, enter: \($0)",
                   comment: "Ask an Admin message step (Google Cloud IAM). Argument: the service account email. 'New principals' is Google Cloud's field name: keep it.")
        } ?? String(localized: "In New principals, enter the email of the account that needs access.",
                    comment: "Ask an Admin message step (Google Cloud IAM), when the account's email is unknown. 'New principals' is Google Cloud's field name: keep it.")
        return compose(
            greeting: greeting,
            values: values,
            steps: [
                String(localized: "Open IAM for the project: \(iamLink(request.projectId))",
                       comment: "Ask an Admin message step (Google Cloud). Argument: the IAM page link. 'IAM' is Google Cloud's name: keep it."),
                String(localized: "Click Grant access.",
                       comment: "Ask an Admin message step (Google Cloud IAM). 'Grant access' is Google Cloud's button name: keep it."),
                principalStep,
                roleStep,
                String(localized: "Click Save.",
                       comment: "Ask an Admin message step (Google Cloud). 'Save' is the console's button name.")
            ],
            closing: [retryClosing],
            subject: googleCloudSubject(request.projectId)
        )
    }

    // MARK: - Google Analytics property

    private static func analyticsPropertyAccess(_ request: FirebaseAccessRequest, propertyId: String?) -> PermissionRequestMessage {
        var values = [projectLine(request.projectId)]
        if let propertyId {
            values.append(String(localized: "Google Analytics property: \(propertyId)",
                                 comment: "Ask an Admin message line. Argument: the numeric Google Analytics property id."))
        }
        if let member = request.member {
            values.append(accountLine(member))
        }
        let emailStep = request.member.map {
            String(localized: "Enter the email: \($0)",
                   comment: "Ask an Admin message step (Google Analytics, Add users). Argument: the email of the account that needs access.")
        } ?? String(localized: "Enter the email of the account that needs access.",
                    comment: "Ask an Admin message step (Google Analytics, Add users), when the account's email is unknown.")
        return compose(
            greeting: String(localized: "Hi, could you give an account Viewer access to our Google Analytics property? I need it to see analytics in StackConnect.",
                             comment: "First line of the Ask an Admin message: an account has no access to the Google Analytics property linked to a Firebase project. 'Viewer' is Google Analytics' role name: keep it."),
            values: values,
            steps: [
                String(localized: "Open Google Analytics: \(ConsoleLink.googleAnalyticsHome.absoluteString)",
                       comment: "Ask an Admin message step. Argument: the Google Analytics link."),
                String(localized: "Go to Admin › Property access management.",
                       comment: "Ask an Admin message step (Google Analytics). 'Admin' and 'Property access management' are Google Analytics names: keep them."),
                String(localized: "Click +, then Add users.",
                       comment: "Ask an Admin message step (Google Analytics). 'Add users' is Google Analytics' menu name: keep it."),
                emailStep,
                String(localized: "Choose the Viewer role and click Add.",
                       comment: "Ask an Admin message step (Google Analytics). 'Viewer' and 'Add' are Google Analytics names: keep them.")
            ],
            closing: [retryClosing],
            subject: String(localized: "Google Analytics access request: \(request.projectId)",
                            comment: "Subject line (e.g. for Mail) of the Ask an Admin message for a Google Analytics property. Argument: the Firebase project id.")
        )
    }

    // MARK: - Lines

    private static func accountLine(_ email: String) -> String {
        String(localized: "Account: \(email)",
               comment: "Error report line. Argument: the account's display name.")
    }
}
