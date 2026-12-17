import SwiftUI

// MARK: - Code row

/// A row of the codes list: issuer icon, issuer and account, the optional
/// linked account capsule, the code, its countdown ring (left out when the
/// list's shared countdown already shows it) and a copy button.
/// Tapping the row outside the copy button calls `onOpen` (the detail); the
/// copy button has its own hit area and never opens the row. Observes the
/// shared ticker, so only these cells redraw every second.
struct AuthenticatorCodeRow: View {

    let account: AuthenticatorAccount
    let linkedAccountName: String?
    @ObservedObject var ticker: AuthenticatorTicker
    let isMasked: (Date) -> Bool
    /// `false` when the list's shared countdown has the same period: the
    /// ring would show the same seconds as it.
    var showsCountdown = true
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

                if showsCountdown {
                    StackCountdownRing(
                        progress: state.progress,
                        secondsRemaining: state.secondsRemaining,
                        isWarning: state.isExpiring
                    )
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            // Without its ring, VoiceOver still reads the seconds left on the
            // row itself (the shared countdown may be scrolled away).
            .accessibilityValue(showsCountdown ? "" : String(localized: "\(state.secondsRemaining) seconds left", comment: "Accessibility: seconds before a two-factor code changes."))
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

// MARK: - Shared countdown

/// The list's single countdown for every code of `period` ("New codes in
/// 12 s"): those codes all change at the same instant, so their rows leave
/// their own ring out. Observes the shared ticker, like the rows.
struct AuthenticatorSharedCountdown: View {

    let period: TimeInterval
    @ObservedObject var ticker: AuthenticatorTicker

    var body: some View {
        let seconds = TOTPGenerator.secondsRemaining(at: ticker.now, period: period)
        let isWarning = seconds <= AuthenticatorCodeState.expiringThreshold
        HStack(spacing: 8) {
            StackCountdownRing(
                progress: TOTPGenerator.progressRemaining(at: ticker.now, period: period),
                secondsRemaining: seconds,
                isWarning: isWarning,
                size: 22
            )
            Text(String(localized: "New codes in \(seconds) s", comment: "Authenticator list: shared countdown above the codes. The parameter is the seconds before the codes change."))
                .font(.footnote.weight(.medium).monospacedDigit())
                .foregroundStyle(isWarning ? Color.red : Color.secondary)
                .contentTransition(.numericText())
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "New codes in \(seconds) seconds", comment: "Accessibility: shared countdown of the Authenticator list. The parameter is the seconds before the codes change."))
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("authenticator.sharedCountdown")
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
