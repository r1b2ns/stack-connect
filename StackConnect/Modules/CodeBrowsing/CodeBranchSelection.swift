import Foundation

/// The branch a repository home shows (plan `code-navigation.md`, phase 2),
/// shared with the Branches screen it pushes: picking a branch there sets it
/// here, the home reloads its run and commits, and Branches pops back.
///
/// A reference carried by `HomeRoute.codeBranches`, hashed by identity, so
/// the pushed screen answers the home that opened it without a global store
/// (two homes of the same repository each keep their own branch).
@MainActor
final class CodeBranchSelection: Hashable {

    /// Without `refs/heads/`; `nil` for an empty repository.
    private(set) var branch: String?
    private var observer: (@MainActor (String) -> Void)?

    init(branch: String?) {
        self.branch = branch
    }

    /// `handler` is called with every newly picked branch (not with the
    /// current one). One observer: the home's view model.
    func observe(_ handler: @escaping @MainActor (String) -> Void) {
        observer = handler
    }

    /// Picks `name`; picking the current branch changes nothing.
    func select(_ name: String) {
        guard name != branch else { return }
        branch = name
        observer?(name)
    }

    nonisolated static func == (lhs: CodeBranchSelection, rhs: CodeBranchSelection) -> Bool {
        lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}
