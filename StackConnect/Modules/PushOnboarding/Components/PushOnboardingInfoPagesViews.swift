import SwiftUI

// MARK: - Alerts

/// Page 2 of 3: example alerts, ordered by the profile.
struct PushOnboardingAlertsPageView: View {

    let alerts: [PushAlertExample]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StackStepHeader(eyebrow: PushOnboardingCopy.introEyebrow(page: 2), eyebrowColor: .pushOnboardingPurple,
                            title: PushOnboardingCopy.alertsTitle, message: PushOnboardingCopy.alertsMessage, isProminent: true)
            VStack(spacing: 8) {
                ForEach(alerts) { alert in
                    StackNotificationBannerRow(monogram: alert.monogram, color: alert.color, title: alert.title,
                                               message: alert.body, when: alert.when)
                        .accessibilityIdentifier("pushOnboarding.alert.\(alert.kind.rawValue)")
                }
            }
            Text(PushOnboardingCopy.alertsFoot)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Privacy

/// Page 3 of 3: what the push service does and never gets.
struct PushOnboardingPrivacyPageView: View {

    let facts: [PushPrivacyFact]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StackStepHeader(eyebrow: PushOnboardingCopy.introEyebrow(page: 3), eyebrowColor: .pushOnboardingPurple,
                            title: PushOnboardingCopy.privacyTitle, message: PushOnboardingCopy.privacyMessage, isProminent: true)
            StackCardSection {
                ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
                    if index > 0 { StackCardDivider() }
                    buildFact(fact)
                }
            }
            Text(PushOnboardingCopy.privacyFoot)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildFact(_ fact: PushPrivacyFact) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: fact.isCheck ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.title3)
                .foregroundStyle(fact.isCheck ? Color.green : Color(.systemGray))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(fact.title)
                    .font(.subheadline.weight(.semibold))
                Text(fact.body)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pushOnboarding.privacy.\(fact.id)")
    }
}
