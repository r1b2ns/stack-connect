import SwiftUI

extension View {
    /// An alert with `title` and the message in `error`, shown while `error`
    /// is set; OK (tracked on `screen`) clears it. For a failed action whose
    /// screen stays as it was (a deactivation, a share).
    func stackErrorAlert(
        _ title: String,
        error: Binding<String?>,
        isEnabled: Bool = true,
        on screen: AnalyticsScreen
    ) -> some View {
        alert(
            title,
            isPresented: Binding(
                get: { isEnabled && error.wrappedValue != nil },
                set: { if !$0 { error.wrappedValue = nil } }
            )
        ) {
            StackTrackedButton(String(localized: "OK"), button: .ok, on: screen, role: .cancel) {}
        } message: {
            if let message = error.wrappedValue {
                Text(message)
            }
        }
    }
}
