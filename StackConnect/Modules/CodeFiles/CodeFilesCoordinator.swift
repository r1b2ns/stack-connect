import SwiftUI

// MARK: - Navigation

/// The code browser pushes on the first tab's `HomeCoordinator`, like the
/// repository home it starts from (its branch card's Code row).
extension HomeCoordinator {

    /// The directory at `path` ("" for the root) of `ref`.
    func navigateToCodeFiles(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String = "") {
        push(HomeRoute.codeFiles(repository: repository, account: account, ref: ref, path: CodeTreeEntry.normalized(path)))
    }

    /// The file at `path` of `ref`.
    func navigateToCodeFile(repository: CodeRepository, account: AccountModel, ref: CodeRef, path: String) {
        push(HomeRoute.codeFile(repository: repository, account: account, ref: ref, path: CodeTreeEntry.normalized(path)))
    }
}
