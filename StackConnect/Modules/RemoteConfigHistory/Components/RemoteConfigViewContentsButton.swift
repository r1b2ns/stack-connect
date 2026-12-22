import SwiftUI

/// "View Contents" in a `StackMessageCard`.
struct RemoteConfigViewContentsButton: View {
    let role: StackMessageCardButtonRole
    let screen: AnalyticsScreen
    let action: () -> Void

    var body: some View {
        StackTrackedButton(RemoteConfigHistoryCopy.viewContents, button: .viewContents, on: screen, action: action)
            .stackMessageCardButton(role)
            .accessibilityIdentifier("remoteConfigHistory.viewContents")
    }
}
