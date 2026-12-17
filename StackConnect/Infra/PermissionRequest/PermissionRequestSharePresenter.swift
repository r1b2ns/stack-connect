import StackProtocols
import SwiftUI

/// A permission request waiting to be shared from the app's root (the
/// "Ask an Admin" action of a notification).
struct PermissionRequestShareItem: Identifiable, Equatable {
    let id = UUID()
    let request: CodeHostPermissionRequest
    var message: PermissionRequestMessage { PermissionRequestMessage.make(request) }
}

/// Shares a permission request from outside any screen: the "Ask an Admin"
/// action of the notice that a deployment review was refused (push action or
/// Live Activity). The app's root presents the system share sheet
/// (`View.permissionRequestSharePrompt()`) while `pending` is set.
@MainActor
final class PermissionRequestSharePresenter: ObservableObject {

    static let shared = PermissionRequestSharePresenter()

    @Published var pending: PermissionRequestShareItem?

    private let analytics: AnalyticsTracking

    init(analytics: AnalyticsTracking = AnalyticsService.shared) {
        self.analytics = analytics
    }

    /// The share sheet with `request`'s message. The tap is tracked as
    /// `button_tap share_permission_request` on the deployment review's
    /// notice (`screen`); the message itself is never sent.
    func share(_ request: CodeHostPermissionRequest, on screen: AnalyticsScreen? = .deploymentReviewNotice) {
        Log.print.info("[PermissionRequest] Ask an Admin from a notification (\(request.host.rawValue, privacy: .public), \(request.kind.rawValue, privacy: .public))")
        StackTrackShareTapModifier.trackTap(.sharePermissionRequest, parameters: StackPermissionRequestShareLink.analyticsParameters(request),
                                            on: screen, with: analytics)
        pending = PermissionRequestShareItem(request: request)
    }
}

extension View {

    /// Presents the share sheet of `PermissionRequestSharePresenter.shared`.
    /// Attach once, at the root.
    func permissionRequestSharePrompt() -> some View {
        modifier(PermissionRequestSharePromptModifier())
    }
}

private struct PermissionRequestSharePromptModifier: ViewModifier {

    @ObservedObject private var presenter = PermissionRequestSharePresenter.shared

    func body(content: Content) -> some View {
        content
            .stackShareSheet(item: $presenter.pending) { item in
                let message = item.message
                return [StackShareTextItemSource(text: message.text, subject: message.subject,
                                                 previewTitle: StackPermissionRequestShareLink.title)]
            }
    }
}
