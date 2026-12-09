import Foundation

/// The branch or tag a repository home shows (plan `code-navigation.md`,
/// phase 2; tags 2026-12-09), shared with the Branches and Tags screens it
/// pushes: picking a branch or a tag there sets it here, the home reloads its
/// run and commits, and the screen pops back.
///
/// A reference carried by `HomeRoute.codeBranches` / `.codeTags`, hashed by
/// identity, so the pushed screen answers the home that opened it without a
/// global store (two homes of the same repository each keep their own ref).
@MainActor
final class CodeRefSelection: Hashable {

    /// `nil` for an empty repository.
    private(set) var ref: CodeRef?
    private var observer: (@MainActor (CodeRef) -> Void)?

    init(ref: CodeRef?) {
        self.ref = ref
    }

    /// The selected branch's name; `nil` while a tag is selected.
    var branch: String? { ref?.branchName }

    /// The selected tag's name; `nil` while a branch is selected.
    var tag: String? {
        guard let ref, ref.isTag else { return nil }
        return ref.name
    }

    /// `handler` is called with every newly picked ref (not with the
    /// current one). One observer: the home's view model.
    func observe(_ handler: @escaping @MainActor (CodeRef) -> Void) {
        observer = handler
    }

    /// Picks `ref`; picking the current one changes nothing (a branch and a
    /// tag of the same name are different refs).
    func select(_ ref: CodeRef) {
        guard ref != self.ref else { return }
        self.ref = ref
        observer?(ref)
    }

    nonisolated static func == (lhs: CodeRefSelection, rhs: CodeRefSelection) -> Bool {
        lhs === rhs
    }

    nonisolated func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}
