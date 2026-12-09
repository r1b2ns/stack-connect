import SwiftUI

// MARK: - Lock overlay

/// Covers the codes while the Authenticator is locked ("Require Face ID").
struct AuthenticatorLockOverlay: View {

    let onUnlock: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text(String(localized: "Codes Locked", comment: "Authenticator lock overlay title."))
                    .font(.title3.weight(.semibold))
                Text(String(localized: "Unlock to see your two-factor codes.", comment: "Authenticator lock overlay message."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(action: onUnlock) {
                    Label(String(localized: "Unlock with Face ID", comment: "Authenticator lock overlay button."), systemImage: "faceid")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("authenticator.unlock")
                Text(String(localized: "To stop locking your codes, turn off Require Face ID in Settings › Authenticator Settings.", comment: "Authenticator lock overlay: where the Face ID lock is turned off."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(32)
        }
    }
}

// MARK: - Code row

/// A row of the codes list: issuer icon, issuer and account, the optional
/// linked account capsule, the code, its countdown ring and a copy button.
/// Tapping the row outside the copy button calls `onOpen` (the detail); the
/// copy button has its own hit area and never opens the row. Observes the
/// shared ticker, so only these cells redraw every second.
struct AuthenticatorCodeRow: View {

    let account: AuthenticatorAccount
    let linkedAccountName: String?
    @ObservedObject var ticker: AuthenticatorTicker
    let isMasked: (Date) -> Bool
    /// `false` in Edit mode: the row doesn't open the detail.
    var opensOnTap = true
    let onOpen: () -> Void
    let onCopy: () -> Void

    var body: some View {
        let state = account.codeState(at: ticker.now)
        let masked = isMasked(ticker.now)
        HStack(spacing: 8) {
            HStack(spacing: 12) {
                StackIssuerIcon(name: account.displayTitle, size: 40)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.displayTitle)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let linkedAccountName {
                            StackCapsuleBadge(title: linkedAccountName, color: .blue)
                                .lineLimit(1)
                        }
                    }
                    if !account.issuer.isEmpty, !account.accountName.isEmpty {
                        Text(account.accountName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    StackOTPCodeText(code: state.formattedCode, isWarning: state.isExpiring, isMasked: masked)
                }

                Spacer(minLength: 8)

                StackCountdownRing(
                    progress: state.progress,
                    secondsRemaining: state.secondsRemaining,
                    isWarning: state.isExpiring
                )
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("authenticator.row.\(account.displayTitle)")
            .accessibilityAddTraits(opensOnTap ? .isButton : [])
            .accessibilityHint(opensOnTap ? String(localized: "Double-tap to open the code's details.", comment: "Accessibility hint of an Authenticator code row.") : "")

            buildCopyButton()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if opensOnTap { onOpen() }
        }
    }

    private func buildCopyButton() -> some View {
        Button(action: onCopy) {
            Image(systemName: "doc.on.doc")
                .font(.body)
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        // Borderless: in a List, only this button reacts to its taps (the row
        // keeps its own tap for the detail).
        .buttonStyle(.borderless)
        .accessibilityLabel(String(localized: "Copy Code for \(account.displayTitle)", comment: "Accessibility label of the copy button of an Authenticator code row. The parameter is the service name."))
        .accessibilityIdentifier("authenticator.row.copy.\(account.displayTitle)")
    }
}

// MARK: - Delete confirmation

/// The "Delete this code?" confirmation, shared by the list (anchored to
/// the row) and the detail (anchored to Delete Code).
enum AuthenticatorDeleteCopy {
    static let confirm = String(localized: "Delete Code", comment: "Authenticator: destructive button that deletes a code.")

    static func message(_ title: String) -> String {
        String(localized: "You won't be able to sign in to \(title) with this code anymore. Make sure two-factor authentication is turned off there or set up elsewhere.", comment: "Authenticator: delete confirmation message.")
    }

    /// The confirmation of deleting the code titled `title`.
    static func confirmation(_ title: String) -> StackConfirmation {
        StackConfirmation(
            title: String(localized: "Delete this code?", comment: "Authenticator: delete confirmation title."),
            message: message(title),
            confirmTitle: confirm,
            isDestructive: true,
            confirmIdentifier: "authenticator.confirmDelete"
        )
    }
}
