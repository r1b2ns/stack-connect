import SwiftUI

/// The screens of the Backup module, pushed on the enclosing Home stack
/// (`HomeRoute.backup`). P3 ships the export; the import screens join later.
enum BackupRoute: Hashable {
    /// Settings › Backup › Export backup: contents and password, then the
    /// file created and shared.
    case export
}

/// Navigation out of the Backup screens. The module never navigates to
/// another module itself: it asks the enclosing `HomeCoordinator` (the main
/// coordinator of the stack it is pushed on) through `onOpenAccount`.
@MainActor
final class BackupCoordinator: ObservableObject {

    private let onOpenAccount: (AccountModel) -> Void

    init(onOpenAccount: @escaping (AccountModel) -> Void) {
        self.onOpenAccount = onOpenAccount
    }

    /// "Reconnect account" of the missing credentials alert: the account's
    /// settings, where it can be connected again.
    func openAccountToReconnect(_ account: AccountModel) {
        onOpenAccount(account)
    }
}
