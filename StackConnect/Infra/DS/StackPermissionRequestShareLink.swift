import StackProtocols
import SwiftUI

/// "Ask an Admin": shares a ready-to-send message (`PermissionRequestMessage`)
/// asking the person's manager or admin to grant a code host permission,
/// through the system share sheet (Mail, Messages, Slack, Teams, …). The
/// sibling of `StackErrorShareLink` for permission errors.
///
/// The tap is tracked as `button_tap share_permission_request` (with the
/// host `kind` and the `permission`) on the tracked screen around it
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

    let request: CodeHostPermissionRequest
    var style: Style = .button

    var body: some View {
        let message = PermissionRequestMessage.make(request)
        switch style {
        case .button:
            ShareLink(item: message.text, subject: Text(message.subject)) {
                Label(Self.title, systemImage: "person.badge.key")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityHint(Self.accessibilityHint)
            .accessibilityIdentifier("permissionRequest.share")
            .modifier(StackTrackShareTapModifier(button: .sharePermissionRequest, parameters: Self.analyticsParameters(request)))
        case .icon:
            ShareLink(item: message.text, subject: Text(message.subject)) {
                Image(systemName: "person.badge.key")
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Self.title)
            .accessibilityHint(Self.accessibilityHint)
            .accessibilityIdentifier("permissionRequest.share")
            .modifier(StackTrackShareTapModifier(button: .sharePermissionRequest, parameters: Self.analyticsParameters(request)))
        }
    }

    static var title: String {
        String(localized: "Ask an Admin",
               comment: "Button that shares a message asking the user's manager or admin to grant a code host permission (GitHub, GitLab, Azure DevOps). Also its accessibility label and a notification action.")
    }

    private static var accessibilityHint: String {
        String(localized: "Shares a message asking your manager or admin to grant this permission.",
               comment: "Accessibility hint of the Ask an Admin button on a code host permission error.")
    }

    /// The host and the permission: never the message, the repository or
    /// the account.
    static func analyticsParameters(_ request: CodeHostPermissionRequest) -> [String: AnalyticsValue] {
        [
            AnalyticsParameterKey.kind: .string(request.host.providerType.rawValue),
            AnalyticsParameterKey.permission: .string(request.kind.rawValue)
        ]
    }
}
