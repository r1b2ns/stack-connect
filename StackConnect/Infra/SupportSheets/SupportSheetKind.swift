import Foundation

/// The support sheets (plan `support-sheets.md` §2), in their initial order:
/// free asks first, paid asks later. The raw value is the id persisted in
/// the queue (`SupportSheetStore`): never rename one.
enum SupportSheetKind: String, CaseIterable, Sendable {
    /// Contribute on GitHub. Always eligible.
    case openSource
    /// Star the repository. Always eligible.
    case gitHubStar
    /// Rate on the App Store (StoreKit `requestReview()`). Always eligible.
    case appStoreRating
    /// StackConnect Push plans. iOS 17.2+, no Push subscription, the push
    /// prompt after an update already shown.
    case pushPlan
    /// The tip jar. Never tipped, no subscription.
    case tipJar

    /// The catalog order, used to seed the queue; kinds added in later
    /// versions are appended to an existing queue (`SupportSheetScheduler`).
    static let catalog: [SupportSheetKind] = [.openSource, .gitHubStar, .appStoreRating, .pushPlan, .tipJar]

    /// Eligible whatever the device and the purchases say.
    var isAlwaysEligible: Bool {
        switch self {
        case .openSource, .gitHubStar, .appStoreRating: return true
        case .pushPlan, .tipJar: return false
        }
    }
}
