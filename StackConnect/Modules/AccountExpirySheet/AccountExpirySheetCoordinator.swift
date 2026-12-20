import Foundation

/// Where the account expiry sheet's step 2 primary goes.
enum AccountExpirySheetRoute: Equatable {
    /// The account's re-import, on the accounts list
    /// (`stackconnect://reimport/{accountId}`, handled by the Home deep link
    /// handler through the root navigation).
    case reimport(accountId: String)
}

/// Opens a route for the ViewModel.
@MainActor
protocol AccountExpirySheetRouting: AnyObject {
    func open(_ route: AccountExpirySheetRoute) async
}

/// The account expiry sheet's way out. It doesn't push anything itself: the
/// re-import goes through the app's deep link router, like the Home alerts
/// it replaced, once the sheet had time to leave (the accounts list presents
/// the re-import, which can't show over this sheet).
@MainActor
final class AccountExpirySheetCoordinator: ObservableObject, AccountExpirySheetRouting {

    /// About a sheet's dismissal.
    static let defaultDismissDelay: Duration = .milliseconds(500)

    private let openDeepLink: @MainActor (URL) -> Void
    private let dismissDelay: Duration
    private let sleep: (Duration) async -> Void

    init(
        openDeepLink: @escaping @MainActor (URL) -> Void = { DeepLinkRouter.shared.open($0) },
        dismissDelay: Duration = AccountExpirySheetCoordinator.defaultDismissDelay,
        sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.openDeepLink = openDeepLink
        self.dismissDelay = dismissDelay
        self.sleep = sleep
    }

    func open(_ route: AccountExpirySheetRoute) async {
        switch route {
        case .reimport(let accountId):
            await sleep(dismissDelay)
            Log.print.info("[AccountExpiry] Opening the account's re-import")
            openDeepLink(DeepLink.reimport(accountId: accountId).url)
        }
    }
}
