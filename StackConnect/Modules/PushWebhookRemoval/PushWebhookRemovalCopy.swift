import Foundation

/// The webhook removal screen's words (after the push subscription lapsed).
/// Never names the push relay's host: it is "StackConnect's push service".
/// Shared words (step states, Try Again, Close, Done, the leftover
/// messages) come from `AccountDeletionCopy`.
enum PushWebhookRemovalCopy {

    // MARK: - Running

    static var title: String {
        String(localized: "Removing Webhooks",
               comment: "Push webhook removal screen (after the push subscription ended): title while the webhooks are being removed.")
    }

    static var subtitle: String {
        String(localized: "The webhooks StackConnect added to your repositories and apps, account by account.",
               comment: "Push webhook removal screen: subtitle while the webhooks are being removed.")
    }

    static func accountCounter(_ current: Int, of total: Int) -> String {
        String(localized: "Account \(current) of \(total)",
               comment: "Push webhook removal screen: which account of how many is being gone through.")
    }

    static var preparing: String {
        String(localized: "Reading your accounts…",
               comment: "Push webhook removal screen: shown under the progress bar before the accounts are known.")
    }

    // MARK: - Result

    static var removedTitle: String {
        String(localized: "Webhooks removed",
               comment: "Push webhook removal screen: title once every webhook was removed.")
    }

    static var removedBody: String {
        String(localized: "Your repositories and apps no longer send anything to StackConnect.",
               comment: "Push webhook removal screen: text once every webhook was removed.")
    }

    static var someLeftTitle: String {
        String(localized: "Some webhooks are still there",
               comment: "Push webhook removal screen: title when some webhooks couldn't be removed.")
    }

    static var someLeftBody: String {
        String(localized: "The ones below couldn't be removed. Try again, or remove them yourself. StackConnect's push service stops them 30 days after your subscription ended.",
               comment: "Push webhook removal screen: text when some webhooks couldn't be removed; the list of what is left follows.")
    }

    static var failedTitle: String {
        String(localized: "Couldn't remove the webhooks",
               comment: "Push webhook removal screen: title when nothing could be removed.")
    }

    static var failedBody: String {
        String(localized: "Your accounts couldn't be read, so nothing was removed. Try again, or close and try later.",
               comment: "Push webhook removal screen: text when the accounts couldn't be read.")
    }
}
