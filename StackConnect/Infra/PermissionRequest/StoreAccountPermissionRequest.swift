import Foundation

// MARK: - Kind

/// A store account setup step only someone else can do: an admin of the
/// account's Google Cloud project or organization, someone with Play Console
/// access, or the App Store Connect Account Holder / an Admin. Fixed,
/// non-identifying values for analytics (`permission`).
enum StoreAccountPermissionKind: String, CaseIterable, Sendable {
    /// The service account lacks Pub/Sub Admin on the project (Google Play
    /// revenue alerts).
    case pubSubAdmin = "pubsub_admin"
    /// The Cloud Pub/Sub API is off in the project.
    case enablePubSubAPI = "enable_pubsub_api"
    /// Domain restricted sharing blocks Google Play's publisher grant.
    case allowGooglePlayPublisher = "allow_google_play_publisher"
    /// The Play Console step of Google Play revenue alerts (Real-time
    /// developer notifications).
    case playConsoleNotifications = "play_console_notifications"
    /// The App Store Connect key's role can't manage webhooks.
    case appStoreConnectWebhooksKey = "asc_webhooks_key"
    /// The App Store Connect key's role can't set the App Store Server
    /// Notifications URL.
    case appStoreConnectServerNotificationsKey = "asc_server_notifications_key"
}

// MARK: - Request

/// What to ask for, with the exact values the other person types or pastes.
/// Display values only — never a token, a key, an account id, a StackConnect
/// relay URL or a hook URL.
enum StoreAccountPermissionRequest: Hashable, Sendable {
    /// Grant Pub/Sub Admin to `serviceAccountEmail` (the key's
    /// `client_email`; `nil` when it can't be read) on `projectId`.
    case pubSubAdmin(projectId: String, serviceAccountEmail: String?)
    /// Enable the Cloud Pub/Sub API in `projectId`.
    case enablePubSubAPI(projectId: String)
    /// Let Google Play's publisher account through Domain restricted sharing
    /// for `projectId`.
    case allowGooglePlayPublisher(projectId: String)
    /// Paste `topicName` in Play Console's Real-time developer notifications
    /// of every app in `appNames` (the topic is per account, set per app).
    case playConsoleNotifications(topicName: String, appNames: [String])
    /// A new App Store Connect API key with the App Manager (or Admin) role.
    case appStoreConnectKey(AppStoreConnectKeyPurpose)

    /// What the App Store Connect key is refused for.
    enum AppStoreConnectKeyPurpose: Hashable, Sendable {
        /// App Store Connect webhooks (App Store alerts).
        case webhooks
        /// The apps' App Store Server Notifications URL (revenue alerts).
        case serverNotifications
    }

    var kind: StoreAccountPermissionKind {
        switch self {
        case .pubSubAdmin:                             return .pubSubAdmin
        case .enablePubSubAPI:                         return .enablePubSubAPI
        case .allowGooglePlayPublisher:                return .allowGooglePlayPublisher
        case .playConsoleNotifications:                return .playConsoleNotifications
        case .appStoreConnectKey(.webhooks):            return .appStoreConnectWebhooksKey
        case .appStoreConnectKey(.serverNotifications): return .appStoreConnectServerNotificationsKey
        }
    }

    /// The store, for analytics (`kind`).
    var providerType: ProviderType {
        switch self {
        case .pubSubAdmin, .enablePubSubAPI, .allowGooglePlayPublisher, .playConsoleNotifications: return .googlePlay
        case .appStoreConnectKey:                                                                  return .apple
        }
    }

    // MARK: - From errors

    /// The request a Google Play revenue alerts error asks someone else for;
    /// `nil` for errors the person fixes alone (offline, reconnect, retry
    /// later). `projectId` and `serviceAccountEmail` come from the account's
    /// key, when it can be read.
    static func googlePlay(_ error: GooglePlayRevenueAlertError, projectId: String?,
                           serviceAccountEmail: String?) -> StoreAccountPermissionRequest? {
        guard case .pubSub(let pubSubError) = error else { return nil }
        switch pubSubError {
        case .permissionDenied(let project):
            return .pubSubAdmin(projectId: project, serviceAccountEmail: serviceAccountEmail)
        case .apiDisabled(let project):
            return .enablePubSubAPI(projectId: project)
        case .organizationPolicy:
            guard let projectId = projectId?.trimmingCharacters(in: .whitespacesAndNewlines), !projectId.isEmpty else { return nil }
            return .allowGooglePlayPublisher(projectId: projectId)
        default:
            return nil
        }
    }

    /// The request an App Store Connect alerts error asks the Account Holder
    /// or an Admin for: only a key whose role is refused.
    static func appStore(_ error: AppStorePushError, purpose: AppStoreConnectKeyPurpose) -> StoreAccountPermissionRequest? {
        guard error == .missingRole else { return nil }
        return .appStoreConnectKey(purpose)
    }
}

// MARK: - Any request

/// Every request "Ask an Admin" shares: a code host permission, a store
/// account step, or access to a Firebase project / Google Analytics property.
enum PermissionRequest: Hashable, Sendable {
    case codeHost(CodeHostPermissionRequest)
    case storeAccount(StoreAccountPermissionRequest)
    case firebaseAccess(FirebaseAccessRequest)
}
