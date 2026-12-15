import SwiftUI

// MARK: - Offer

/// The subscription offer (App Review 3.1.2: price, period and renewal
/// stated, Restore Purchases, Terms and Privacy below the buttons).
struct PushOnboardingPaywallView: View {

    let plans: [PushPlanOption]
    let selectedPlan: PushSubscriptionPlan
    let renewalText: String
    let message: String?
    let isEnabled: Bool
    let onSelect: (PushSubscriptionPlan) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PushOnboardingBellTile()
            Text(PushOnboardingCopy.paywallTitle)
                .font(.title.weight(.bold))
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(PushOnboardingCopy.perks, id: \.self) { perk in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(Color.pushOnboardingPurple)
                            .accessibilityHidden(true)
                        Text(perk)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            VStack(spacing: 8) {
                ForEach(plans) { option in
                    PushOnboardingPlanCard(option: option, isSelected: option.plan == selectedPlan) {
                        onSelect(option.plan)
                    }
                    .disabled(!isEnabled)
                }
            }
            .padding(.top, 4)
            if let message {
                StackNoteBox(text: message)
                    .accessibilityIdentifier("pushOnboarding.paywall.message")
            }
            Text(renewalText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("pushOnboarding.paywall.renewal")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A plan: radio, name and detail, the savings badge, the price.
struct PushOnboardingPlanCard: View {

    let option: PushPlanOption
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(isSelected ? Color.pushOnboardingPurple : Color(.systemGray4), lineWidth: 2)
                    if isSelected {
                        Circle().fill(Color.pushOnboardingPurple).frame(width: 10, height: 10)
                    }
                }
                .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name)
                        .font(.body.weight(.semibold))
                    Text(option.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if let badge = option.badge {
                    Text(badge)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.pushOnboardingPurple, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Text(option.price)
                    .font(.body.weight(.semibold))
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? Color.pushOnboardingPurple : Color(.systemGray5), lineWidth: 2)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("pushOnboarding.plan.\(option.plan.rawValue)")
    }
}

/// Redeem Code (the App Store's sheet), Restore Purchases, Terms of Use and
/// Privacy Policy, under the paywall's buttons.
struct PushOnboardingPaywallLinks: View {

    let isEnabled: Bool
    let onRedeem: () -> Void
    let onRestore: () -> Void

    /// Apple's standard license agreement.
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")
    static let privacyURL = URL(string: "https://github.com/r1b2ns/stack-connect/blob/master/PRIVACY.md")

    var body: some View {
        StackFlowLayout(spacing: 16, lineSpacing: 4) {
            Button(PushOnboardingCopy.redeemCode, action: onRedeem)
                .disabled(!isEnabled)
                .accessibilityIdentifier("pushOnboarding.paywall.redeem")
            Button(PushOnboardingCopy.restorePurchases, action: onRestore)
                .disabled(!isEnabled)
                .accessibilityIdentifier("pushOnboarding.paywall.restore")
            if let termsURL = Self.termsURL {
                Link(PushOnboardingCopy.termsOfUse, destination: termsURL)
                    .accessibilityIdentifier("pushOnboarding.paywall.terms")
            }
            if let privacyURL = Self.privacyURL {
                Link(PushOnboardingCopy.privacyPolicy, destination: privacyURL)
                    .accessibilityIdentifier("pushOnboarding.paywall.privacy")
            }
        }
        .font(.footnote)
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
    }
}

// MARK: - Already subscribed

/// In place of the offer when a subscription is already active (a code
/// redeemed in the App Store, a link, or on another device).
struct PushOnboardingOwnedView: View {

    let message: String
    let rows: [PushOwnedRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PushOnboardingBellTile()
            StackStepHeader(eyebrow: PushOnboardingCopy.alreadySubscribed, eyebrowColor: .pushOnboardingGreen,
                            title: PushOnboardingCopy.ownedTitle, message: message)
            StackCardSection {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { StackCardDivider() }
                    HStack {
                        Text(row.title)
                        Spacer(minLength: 8)
                        Text(row.value)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    .font(.body)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                }
            }
            .accessibilityIdentifier("pushOnboarding.owned.rows")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The purple bell of StackConnect Push.
struct PushOnboardingBellTile: View {
    var body: some View {
        StackIconTile(systemName: "bell.fill", color: .pushOnboardingPurple, size: 56, font: .system(size: 26, weight: .semibold))
            .accessibilityHidden(true)
    }
}
