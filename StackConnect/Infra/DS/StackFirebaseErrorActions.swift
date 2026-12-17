import SwiftUI

/// The ways out of a Firebase screen's full-screen error, as
/// `StackErrorContentView` actions:
/// - a disabled API: "Enable API" (Google's activation link) and its Share
///   Link;
/// - Google's 403 `PERMISSION_DENIED`: the page where access is granted
///   (Google Cloud IAM or Google Analytics) with its Share Link, and "Ask an
///   Admin" (a ready-to-send request, `PermissionRequestMessage`).
///
/// Shows nothing when neither is set (Retry and Share Error come from
/// `StackErrorContentView`).
struct StackFirebaseErrorActions: View {

    /// Google's activation URL of a disabled API.
    let activationURL: String?
    let accessRequest: FirebaseAccessRequest?
    let screen: AnalyticsScreen

    var body: some View {
        if let link = ConsoleLink.enableAPI(activationURL) {
            StackConsoleLinkActions(link: link, screen: screen)
        }
        if let accessRequest {
            StackConsoleLinkActions(link: accessRequest.consoleLink, screen: screen)
            StackPermissionRequestShareLink(request: .firebaseAccess(accessRequest))
                .fixedSize()
        }
    }
}
