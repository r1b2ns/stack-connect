import SwiftUI

// MARK: - Section

/// Settings › Push's "Subscription" section: the plan of the StackConnect
/// Push subscription, where it stands (free trial, renews, expires, payment
/// issue) and "Manage Subscription" (Apple's sheet). Without a subscription
/// it offers "Restore Purchases". Not shown in the subscription flow's
/// "Choose what sends alerts" (`PushSettingsHubList.showsSubscription`).
struct PushSettingsSubscriptionSection: View {

    let summary: PushSettingsSubscriptionSummary
    let message: String?
    let isRestoring: Bool
    let onManage: () -> Void
    let onRestore: () -> Void

    var body: some View {
        Section {
            switch summary {
            case .loading:
                ProgressView()
                    .frame(maxWidth: .infinity)
            case .active(let status):
                buildStatusRows(status)
                buildManageRow()
            case .none:
                StackNoticeRow(text: PushOnboardingCopy.nothingToRestore)
                buildRestoreRow()
            case .unavailable:
                PushSettingsWarningLabel(message: PushSettingsSubscriptionCopy.unavailable)
                buildManageRow()
            }
            // "Nothing to restore" repeats the notice already shown.
            if let message, message != PushOnboardingCopy.nothingToRestore {
                PushSettingsWarningLabel(message: message)
            }
        } header: {
            Text(PushSettingsSubscriptionCopy.header)
        }
        .accessibilityIdentifier("pushSettings.subscription")
    }

    // MARK: - Rows

    @ViewBuilder
    private func buildStatusRows(_ status: PushSubscriptionStatus) -> some View {
        LabeledContent(PushOnboardingCopy.planRow, value: PushOnboardingCopy.planName(status.plan))
            .accessibilityIdentifier("pushSettings.subscription.plan")
        let line = PushSettingsSubscriptionCopy.statusLine(status.state)
        LabeledContent(line.label, value: line.value)
            .accessibilityIdentifier("pushSettings.subscription.status")
        if let warning = PushSettingsSubscriptionCopy.paymentWarning(status.state) {
            PushSettingsWarningLabel(message: warning)
        }
    }

    private func buildManageRow() -> some View {
        Button(action: onManage) {
            StackListRow(icon: "creditcard.fill", iconColor: .blue, title: PushSettingsSubscriptionCopy.manage, accessory: .presents)
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("pushSettings.subscription.manage")
    }

    private func buildRestoreRow() -> some View {
        Button(action: onRestore) {
            HStack {
                StackListRow(icon: "arrow.clockwise", iconColor: .blue, title: PushOnboardingCopy.restorePurchases, accessory: .none)
                if isRestoring {
                    ProgressView()
                }
            }
        }
        .foregroundStyle(.primary)
        .disabled(isRestoring)
        .accessibilityIdentifier("pushSettings.subscription.restore")
    }
}

// MARK: - Copy

/// The "Subscription" section's text. Dates use `Locale.app` (the app's
/// language with the user's region), never the device locale.
enum PushSettingsSubscriptionCopy {

    /// A row: what the date (or state) is, then its value.
    struct StatusLine: Equatable {
        let label: String
        let value: String
    }

    static var header: String {
        String(localized: "push.settings.sub.header", defaultValue: "Subscription",
               comment: "Settings › Push: header of the section with the StackConnect Push plan and Manage Subscription.")
    }

    static var manage: String {
        String(localized: "push.settings.sub.manage", defaultValue: "Manage Subscription",
               comment: "Settings › Push › Subscription: opens Apple's sheet to change or cancel the subscription.")
    }

    static var unavailable: String {
        String(localized: "push.settings.sub.unavailable", defaultValue: "Your subscription couldn’t be read from the App Store. Try again later.",
               comment: "Settings › Push › Subscription: StoreKit couldn't be reached.")
    }

    static var paymentIssue: String {
        String(localized: "push.settings.sub.paymentIssue", defaultValue: "Payment issue",
               comment: "Settings › Push › Subscription: status value when the App Store couldn't renew the subscription.")
    }

    /// The status row of `state`: "Renews on · 16 Dec 2027".
    static func statusLine(_ state: PushSubscriptionStatus.State, locale: Locale = .app) -> StatusLine {
        switch state {
        case .freeTrial(let date):
            return StatusLine(label: String(localized: "push.settings.sub.trialUntil", defaultValue: "Free trial until",
                                            comment: "Settings › Push › Subscription: row label of the free trial's end date."),
                              value: format(date, locale: locale))
        case .freePeriod(let date):
            return StatusLine(label: PushOnboardingCopy.freeUntilRow, value: format(date, locale: locale))
        case .renews(let date):
            return StatusLine(label: PushOnboardingCopy.renewsOnRow, value: format(date, locale: locale))
        case .expires(let date):
            return StatusLine(label: String(localized: "push.settings.sub.expiresOn", defaultValue: "Expires on",
                                            comment: "Settings › Push › Subscription: row label of the end date when auto-renew is off."),
                              value: format(date, locale: locale))
        case .gracePeriod, .billingRetry:
            return StatusLine(label: String(localized: "Status"), value: paymentIssue)
        case .active:
            return StatusLine(label: String(localized: "Status"), value: String(localized: "Active"))
        }
    }

    /// What to do about a failed renewal; `nil` otherwise.
    static func paymentWarning(_ state: PushSubscriptionStatus.State, locale: Locale = .app) -> String? {
        switch state {
        case .gracePeriod(let date):
            let date = format(date, locale: locale)
            return String(localized: "push.settings.sub.grace", defaultValue: "The App Store couldn’t renew your subscription. Update your payment method by \(date) to keep StackConnect Push.",
                          comment: "Settings › Push › Subscription: billing grace period. Argument: the date push stops without a new payment.")
        case .billingRetry:
            return String(localized: "push.settings.sub.billingRetry", defaultValue: "The App Store couldn’t renew your subscription. Update your payment method in Manage Subscription to keep StackConnect Push.",
                          comment: "Settings › Push › Subscription: the App Store is retrying a failed renewal.")
        default:
            return nil
        }
    }

    static func format(_ date: Date, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale))
    }
}
