import StackProtocols
import SwiftUI

/// "Ask an Admin": shares a ready-to-send message (`PermissionRequestMessage`)
/// asking the person's manager or admin to grant a code host permission, or
/// someone else to do a store account step (Google Cloud, Play Console, App
/// Store Connect), through the system share sheet (Mail, Messages, Slack,
/// Teams, …). The sibling of `StackErrorShareLink` for permission errors.
///
/// The tap is tracked as `button_tap share_permission_request` (with the
/// host or store `kind` and the `permission`) on the tracked screen around it
/// (`\.analyticsScreen`); the message itself is never sent to analytics.
struct StackPermissionRequestShareLink: View {

    enum Style {
        /// "Ask an Admin" as a full-width bordered button, among a sheet's
        /// actions.
        case button
        /// Compact icon that can sit in a List row without taking over the
        /// row's tap. VoiceOver still reads "Ask an Admin".
        case icon
    }

    let request: PermissionRequest
    var style: Style = .button

    init(request: PermissionRequest, style: Style = .button) {
        self.request = request
        self.style = style
    }

    init(request: CodeHostPermissionRequest, style: Style = .button) {
        self.init(request: .codeHost(request), style: style)
    }

    init(request: StoreAccountPermissionRequest, style: Style = .button) {
        self.init(request: .storeAccount(request), style: style)
    }

    init(request: FirebaseAccessRequest, style: Style = .button) {
        self.init(request: .firebaseAccess(request), style: style)
    }

    var body: some View {
        let message = PermissionRequestMessage.make(request)
        let title = Self.title(for: request)
        let hint = Self.accessibilityHint(for: request)
        let parameters = Self.analyticsParameters(request)
        switch style {
        case .button:
            ShareLink(item: message.text, subject: Text(message.subject)) {
                Label(title, systemImage: "person.badge.key")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityHint(hint)
            .accessibilityIdentifier("permissionRequest.share")
            .modifier(StackTrackShareTapModifier(button: .sharePermissionRequest, parameters: parameters))
        case .icon:
            ShareLink(item: message.text, subject: Text(message.subject)) {
                Image(systemName: "person.badge.key")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(title)
            .accessibilityHint(hint)
            .accessibilityIdentifier("permissionRequest.share")
            .modifier(StackTrackShareTapModifier(button: .sharePermissionRequest, parameters: parameters))
        }
    }

    static var title: String {
        String(localized: "Ask an Admin",
               comment: "Button that shares a message asking the user's manager or admin to grant a code host permission (GitHub, GitLab, Azure DevOps). Also its accessibility label and a notification action.")
    }

    /// "Share Steps" for the Play Console step (not an error: whoever has
    /// Play Console access does it); "Ask an Admin" otherwise.
    static func title(for request: PermissionRequest) -> String {
        guard case .storeAccount(.playConsoleNotifications) = request else { return title }
        return String(localized: "Share Steps",
                      comment: "Button that shares step-by-step Play Console instructions with someone who has access to it. Also its accessibility label.")
    }

    private static func accessibilityHint(for request: PermissionRequest) -> String {
        switch request {
        case .codeHost:
            return String(localized: "Shares a message asking your manager or admin to grant this permission.",
                          comment: "Accessibility hint of the Ask an Admin button on a code host permission error.")
        case .storeAccount, .firebaseAccess:
            return String(localized: "Shares step-by-step instructions for the person who can do this.",
                          comment: "Accessibility hint of the Ask an Admin / Share Steps button on a Google Cloud, Play Console or App Store Connect step someone else must do.")
        }
    }

    /// The host and the permission: never the message, the repository or
    /// the account.
    static func analyticsParameters(_ request: CodeHostPermissionRequest) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(request.host.providerType.rawValue),
            AnalyticsParameterKey.permission: .string(request.kind.rawValue)
        ]
    }

    /// The store and the step: never the message, the project, the email,
    /// the topic, the apps or the account.
    static func analyticsParameters(_ request: StoreAccountPermissionRequest) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(request.providerType.rawValue),
            AnalyticsParameterKey.permission: .string(request.kind.rawValue)
        ]
    }

    /// Firebase and the access asked for: never the message, the project or
    /// the email.
    static func analyticsParameters(_ request: FirebaseAccessRequest) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(ProviderType.firebase.rawValue),
            AnalyticsParameterKey.permission: .string(request.permissionKind)
        ]
    }

    static func analyticsParameters(_ request: PermissionRequest) -> [String: AnalyticsValue] {
        switch request {
        case .codeHost(let request):       return analyticsParameters(request)
        case .storeAccount(let request):   return analyticsParameters(request)
        case .firebaseAccess(let request): return analyticsParameters(request)
        }
    }
}
