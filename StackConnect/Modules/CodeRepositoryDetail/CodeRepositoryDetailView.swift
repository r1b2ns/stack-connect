import SwiftUI

// MARK: - Factory

/// Every way into a repository (the account's list, archived repositories,
/// Now, a project's CI widget) comes through here: the repository home
/// (`CodeRepositoryHomeViewFactory`).
@MainActor
struct CodeRepositoryDetailViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodeRepositoryHomeViewFactory.build(repository: repository, account: account)
    }
}
