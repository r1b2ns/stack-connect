import Foundation

/// The relay's billing alert pushes about StackConnect Push's own
/// subscription (`sc.kind = "billing"`): their text is sent as
/// `title-loc-key` / `loc-key`, which iOS looks up in the app's
/// `Localizable` table when the alert shows. The keys are the English text,
/// verbatim (the relay sends exactly these strings, curly apostrophe
/// included); declared here so the string catalog keeps them. The tap opens
/// `sc.deepLink` (`DeepLink.pushSubscriptionManage` /
/// `.pushSubscriptionSubscribe`).
enum PushBillingAlertCopy {

    /// `sc.kind` of the billing pushes.
    static let kind = "billing"

    /// `DID_FAIL_TO_RENEW`: Apple couldn't charge the renewal (billing
    /// retry); the tap opens Settings › Push with the manage subscriptions
    /// sheet.
    static var renewalFailedTitle: String {
        String(localized: "StackConnect Push renewal failed",
               comment: "Push notification title (the relay sends it as title-loc-key): Apple couldn't renew the user's StackConnect Push subscription (payment failed). \"StackConnect Push\" is the product name, keep it.")
    }

    static var renewalFailedBody: String {
        String(localized: "Apple couldn’t renew your subscription. Check your payment method to keep push alerts and Live Activities.",
               comment: "Push notification body (the relay sends it as loc-key): the StackConnect Push subscription renewal payment failed; tapping opens Settings › Push and the App Store's manage subscriptions sheet.")
    }

    /// `GRACE_PERIOD_EXPIRED`: the grace period ended unpaid, push stopped;
    /// the tap opens the subscription flow.
    static var subscriptionEndedTitle: String {
        String(localized: "Your StackConnect Push subscription ended",
               comment: "Push notification title (the relay sends it as title-loc-key): the StackConnect Push subscription ended after its billing grace period. \"StackConnect Push\" is the product name, keep it.")
    }

    static var subscriptionEndedBody: String {
        String(localized: "Push alerts and Live Activities stopped. Subscribe again to turn them back on.",
               comment: "Push notification body (the relay sends it as loc-key): the StackConnect Push subscription ended, so push alerts and Live Activities stopped; tapping opens the subscription flow.")
    }
}
