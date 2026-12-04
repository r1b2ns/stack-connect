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
/// linked account capsule, the code and its countdown ring. Observes the
/// shared ticker, so only these cells redraw every second.
struct AuthenticatorCodeRow: View {

    let account: AuthenticatorAccount
    let linkedAccountName: String?
    @ObservedObject var ticker: AuthenticatorTicker
    let isMasked: (Date) -> Bool

    var body: some View {
        let state = account.codeState(at: ticker.now)
        let masked = isMasked(ticker.now)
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
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("authenticator.row.\(account.displayTitle)")
        .accessibilityHint(String(localized: "Double-tap to copy the code.", comment: "Accessibility hint of an Authenticator code row."))
    }
}
