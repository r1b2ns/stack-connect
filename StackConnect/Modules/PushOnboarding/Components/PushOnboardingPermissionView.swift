import SwiftUI

/// "One last thing: allow notifications": the button shows the iOS prompt;
/// after a refusal a banner says how to turn them on later.
struct PushOnboardingPermissionView: View {

    /// SUBSCRIBED, CODE REDEEMED · 3 MONTHS FREE or ALREADY SUBSCRIBED.
    let eyebrow: String?
    let isDenied: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StackStepHeader(eyebrow: eyebrow, eyebrowColor: .pushOnboardingGreen,
                            title: PushOnboardingCopy.permissionTitle, message: PushOnboardingCopy.permissionMessage,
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
