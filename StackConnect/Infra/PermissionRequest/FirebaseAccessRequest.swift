import Foundation
import APIProviderFirebase

// MARK: - Request

/// Google's 403 `PERMISSION_DENIED` on a Firebase screen: the account the
/// StackConnect account uses has no role on the Firebase project (or no
/// access to its linked Google Analytics property). Only an owner or admin of
/// the project / property can fix it, so the screen offers the page where
/// access is granted and a ready-to-send request (`PermissionRequestMessage`).
///
/// Display values only — never a token, a key, an account id or a
/// StackConnect URL.
struct FirebaseAccessRequest: Hashable, Sendable {

    /// What the screen reads.
    enum Feature: String, Hashable, Sendable {
        /// The Analytics dashboard and Growth metrics.
        case analytics
        /// Messaging › Reports (Cloud Messaging delivery data).
        case messaging
        /// Remote Config and its version history.
        case remoteConfig
    }

    /// Where the access is missing.
    enum Resource: Hashable, Sendable {
        /// A Google Cloud IAM role on the Firebase project.
        case firebaseProject
        /// A user on the Google Analytics property (Analytics Data API).
        /// `propertyId`: the numeric id, when the request URL names it.
        case analyticsProperty(propertyId: String?)
    }

    let projectId: String
    let feature: Feature
    let resource: Resource
    /// The email that needs access (the service account's `client_email` or
    /// the Google account's email); `nil` when unknown.
    let member: String?

    init(projectId: String, feature: Feature, resource: Resource = .firebaseProject, member: String? = nil) {
        self.projectId = projectId
        self.feature = feature
        self.resource = resource
        self.member = member.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    // MARK: - Detection

    /// Google ErrorInfo / legacy reasons that still mean "this identity has no
    /// role here". Any other reason (`SERVICE_DISABLED`, `BILLING_DISABLED`,
    /// quota, scope, …) has its own way out, so it is not a denial.
    private static let denialReasons: Set<String> = ["IAM_PERMISSION_DENIED", "forbidden"]

    /// The request for `error` when it is Google's 403 `PERMISSION_DENIED`
    /// for lack of a role; `nil` for anything else (a disabled API, a token
    /// without the scope, quota, other statuses).
    static func denied(_ error: Error, projectId: String, feature: Feature, member: String?) -> FirebaseAccessRequest? {
        guard case .requestFailure(let status, let response, let url)? = error as? APIProviderFirebase.Error,
              status == 403 else { return nil }
        if let response {
            guard !response.isServiceDisabled, !response.isScopeInsufficient else { return nil }
            if let googleStatus = response.error?.status, googleStatus != "PERMISSION_DENIED" { return nil }
            let reasons = (response.error?.details?.compactMap(\.reason) ?? []) + (response.error?.errors?.compactMap(\.reason) ?? [])
            guard reasons.allSatisfy(denialReasons.contains) else { return nil }
        }
        return FirebaseAccessRequest(projectId: projectId, feature: feature, resource: resource(for: url), member: member)
    }

    /// The Analytics Data / Admin APIs answer for the property; every other
    /// Firebase host for the project.
    static func resource(for url: URL?) -> Resource {
        guard let url, let host = url.host?.lowercased(),
              host == "analyticsdata.googleapis.com" || host == "analyticsadmin.googleapis.com" else {
            return .firebaseProject
        }
        // …/properties/123:runReport, …/properties/123/…
        let components = url.path.split(separator: "/").map(String.init)
        guard let index = components.firstIndex(of: "properties"), components.indices.contains(index + 1) else {
            return .analyticsProperty(propertyId: nil)
        }
        let id = components[index + 1].split(separator: ":").first.map(String.init) ?? ""
        return .analyticsProperty(propertyId: id.isEmpty || !id.allSatisfy(\.isNumber) ? nil : id)
    }

    // MARK: - Identity

    /// The email that needs access on `account`: the service account's
    /// `client_email`, or the Google login's email. `nil` when unknown.
    @MainActor
    static func member(of account: AccountModel, keychain: KeyStorable, auth: any GoogleAuthServicing) -> String? {
        guard let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(account.id)") else { return nil }
        if let loginId = credentials.googleLoginId {
            return auth.login(id: loginId)?.email
        }
        return (try? GoogleServiceAccountKeyFile.decode(credentials.serviceAccountJSON))?.clientEmail
    }

    // MARK: - Analytics

    /// Fixed, non-identifying value for analytics (`permission`).
    var permissionKind: String {
        switch (resource, feature) {
        case (.analyticsProperty, _):            return "analytics_property_viewer"
        case (.firebaseProject, .analytics):     return "firebase_analytics_viewer"
        case (.firebaseProject, .messaging):     return "firebase_messaging_access"
        case (.firebaseProject, .remoteConfig):  return "firebase_remote_config_viewer"
        }
    }

    // MARK: - Screen copy

    /// What the screen says instead of Google's raw text, plus the account
    /// that needs access when it is known.
    var screenMessage: String {
        let explanation: String
        switch (resource, feature) {
        case (.analyticsProperty, _):
            explanation = String(localized: "This account doesn't have access to the Google Analytics property linked to this project. An administrator of the property can add it as a Viewer.",
                                 comment: "Firebase Analytics error: Google refused access to the Google Analytics property (403 PERMISSION_DENIED).")
        case (.firebaseProject, .analytics):
            explanation = String(localized: "This account doesn't have access to Google Analytics in this Firebase project. An owner of the project can grant it the Firebase Analytics Viewer role.",
                                 comment: "Firebase Analytics error: Google refused access to the Firebase project (403 PERMISSION_DENIED). 'Firebase Analytics Viewer' is Google's role name: keep it.")
        case (.firebaseProject, .messaging):
            explanation = String(localized: "This account doesn't have access to Cloud Messaging reports in this Firebase project. An owner of the project can grant it access.",
                                 comment: "Messaging › Reports error: Google refused access to the Firebase project (403 PERMISSION_DENIED).")
        case (.firebaseProject, .remoteConfig):
            explanation = String(localized: "firebaseAccess.remoteConfig.message",
                                 defaultValue: "This account doesn't have access to Remote Config in this Firebase project. An owner of the project can grant it the Firebase Remote Config Viewer role.",
                                 comment: "Remote Config error: Google refused access to the Firebase project (403 PERMISSION_DENIED). 'Firebase Remote Config Viewer' is Google's role name: keep it.")
        }
        guard let member else { return explanation }
        let line = String(localized: "Account that needs access: \(member)",
                          comment: "Line under a Firebase permission error. Argument: the email of the account that needs access.")
        return "\(explanation)\n\n\(line)"
    }

    // MARK: - Links

    /// Where access is granted: Google Cloud IAM for the project (any
    /// principal, user or service account, gets its role there), or Google
    /// Analytics for the property.
    var consoleLink: ConsoleLink {
        switch resource {
        case .firebaseProject:   return .iam(projectId: projectId)
        case .analyticsProperty: return .googleAnalytics
        }
    }
}
