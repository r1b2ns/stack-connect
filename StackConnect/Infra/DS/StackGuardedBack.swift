import SwiftUI

extension View {
    /// Asks before leaving a pushed screen: while `isGuarded`, the system Back
    /// gives way to one that only calls `onBack` (which asks, then dismisses).
    /// Hiding the system one also turns off the swipe back from the edge, so
    /// the gesture can't skip the question. Not guarded, nothing changes.
    func stackGuardedBack(_ isGuarded: Bool, identifier: String, onBack: @escaping () -> Void) -> some View {
        navigationBarBackButtonHidden(isGuarded)
            .toolbar {
                if isGuarded {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(action: onBack) {
                            StackBackLabel()
                        }
                        .accessibilityLabel(String(localized: "Back"))
                        .accessibilityIdentifier(identifier)
                    }
                }
            }
    }
}

/// The system Back's look: a chevron on iOS 26, chevron and title before.
private struct StackBackLabel: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Image(systemName: "chevron.backward")
        } else {
            HStack(spacing: 4) {
                Image(systemName: "chevron.backward")
                    .fontWeight(.semibold)
                Text("Back")
            }
        }
    }
}
