import SwiftUI

/// The Credentials screen pushes nothing: it is a leaf of Settings ›
/// Accounts › an account (pushed through `HomeCoordinator`).
enum AccountCredentialsRoute: Hashable {}

final class AccountCredentialsCoordinator: MainCoordinatorProtocol {
    @Published var path = NavigationPath()
}
