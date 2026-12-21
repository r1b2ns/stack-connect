import SwiftUI

/// A password's strength under its field: `[bar] {Weak | Fair | Strong}`,
/// red, orange or green. Shows nothing while the password is empty.
struct StackPasswordStrengthMeter: View {

    let strength: PasswordStrength

    var body: some View {
        if strength != .empty {
            HStack(spacing: 10) {
                StackProgressBar(value: strength.fraction, tint: tint, height: 4)
                Text(strength.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "passwordStrength.accessibility", defaultValue: "Password strength: \(strength.title)",
                                       comment: "Accessibility label of the password strength meter; the argument is Weak, Fair or Strong."))
            .accessibilityIdentifier("passwordStrength")
        }
    }

    private var tint: Color {
        switch strength {
        case .empty, .weak: return .red
        case .fair:         return .orange
        case .strong:       return .green
        }
    }
}

#Preview {
    List {
        StackPasswordStrengthMeter(strength: .weak)
        StackPasswordStrengthMeter(strength: .fair)
        StackPasswordStrengthMeter(strength: .strong)
    }
}
