import SwiftUI

/// "Allow notifications", before the plans: the button shows the iOS
/// prompt; after a refusal (now or before) a banner says how to turn them
/// on later, and the button goes on to the plans anyway.
struct PushOnboardingPermissionView: View {

    let isDenied: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StackStepHeader(title: PushOnboardingCopy.permissionTitle, message: PushOnboardingCopy.permissionMessage,
                            isProminent: true)
                .accessibilityIdentifier("pushOnboarding.permission.header")
            if isDenied {
                StackNoteBox(text: PushOnboardingCopy.permissionDenied, systemImage: "bell.slash.fill")
                    .accessibilityIdentifier("pushOnboarding.permission.denied")
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.default, value: isDenied)
    }
}
