import Foundation

/// The user-facing strings of the account repository list's discovery
/// (plan `code-repositories-and-feed.md`, phase 3): the Mine / Watching /
/// Starred chips, their footers, the favorites footer, the global search
/// section and its sort. Keyed (`code.repositories.*`) like
/// `CodeDiscoveryCopy`.
enum CodeRepositoryListCopy {

    // MARK: Scopes

    /// The chip's name, without its count.
    static func scopeName(_ scope: CodeRepositoryScope) -> String {
        switch scope {
        case .mine:
            return String(localized: "code.repositories.scope.mine", defaultValue: "Mine",
                          comment: "Code host account, repository list: chip of the repositories the token can access.")
        case .watching:
            return String(localized: "code.repositories.scope.watching", defaultValue: "Watching",
                          comment: "Code host account, repository list: chip and section of the repositories the user watches on GitHub / GitLab (any owner).")
        case .starred:
            return String(localized: "code.repositories.scope.starred", defaultValue: "Starred",
                          comment: "Code host account, repository list: chip and section of the repositories the user starred on GitHub / GitLab.")
        }
    }

    /// "Watching · 4"; the name alone while the count is unknown.
    static func chipTitle(_ scope: CodeRepositoryScope, count: Int?) -> String {
        guard let count else { return scopeName(scope) }
        return "\(scopeName(scope)) · \(count)"
    }

    /// The list section's title: "Repositories", "Watching", "Starred".
    static func sectionTitle(_ scope: CodeRepositoryScope) -> String {
        switch scope {
        case .mine:     return AccountWizardCopy.shortTitle(of: .items, kind: .repositories)
        case .watching, .starred: return scopeName(scope)
        }
    }

    /// "In this account · Watching": the list section while searching.
    static func inThisAccount(_ scope: CodeRepositoryScope) -> String {
        String(localized: "code.repositories.inThisAccount", defaultValue: "In this account · \(sectionTitle(scope))",
               comment: "Code host account, repository list: section header of the account's repositories that match the search. The placeholder is the selected list, e.g. Repositories, Watching or Starred.")
    }

    /// What the selected scope lists, per host.
    static func scopeFooter(_ scope: CodeRepositoryScope, host: CodeHostKind) -> String {
        switch (scope, host) {
        case (.mine, .azureDevOps):
            return String(localized: "code.repositories.footer.mine.azure",
                          defaultValue: "Repositories of the organization's projects. Search covers only this organization: Azure DevOps has no stars, watching or public search.",
                          comment: "Code host account, repository list, Azure DevOps: footer of the repository list.")
        case (.mine, .gitlab):
            return String(localized: "code.repositories.footer.mine.gitlab", defaultValue: "Projects you're a member of.",
                          comment: "Code host account, repository list, GitLab: footer of the Mine list.")
        case (.mine, .github):
            return String(localized: "code.repositories.footer.mine.github", defaultValue: "Repositories this token can access.",
                          comment: "Code host account, repository list, GitHub: footer of the Mine list.")
        case (.watching, .gitlab):
            return String(localized: "code.repositories.footer.watching.gitlab",
                          defaultValue: "Projects with the Watch notification level. GitLab has no list of them: the app checks the projects it already knows (member, starred).",
                          comment: "Code host account, repository list, GitLab: footer of the Watching list, which is partial.")
        case (.watching, _):
            return String(localized: "code.repositories.footer.watching.github",
                          defaultValue: "Repositories you watch on GitHub, including other owners'. GitHub sends you their notifications.",
                          comment: "Code host account, repository list, GitHub: footer of the Watching list.")
        case (.starred, .gitlab):
            return String(localized: "code.repositories.footer.starred.gitlab", defaultValue: "Projects you starred on GitLab.",
                          comment: "Code host account, repository list, GitLab: footer of the Starred list.")
        case (.starred, _):
            return String(localized: "code.repositories.footer.starred.github", defaultValue: "Repositories you starred on GitHub.",
                          comment: "Code host account, repository list, GitHub: footer of the Starred list.")
        }
    }

    /// The Pinned section's footer: pins are local, the host's star is elsewhere.
    static func favoritesFooter(host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.repositories.favoritesFooter.github",
                          defaultValue: "Pinned repositories live only in StackConnect, at the top of the list. GitHub's star is under “Starred”.",
                          comment: "Code host account, repository list, GitHub: footer of the Pinned section. “Starred” is the chip of starred repositories.")
        case .gitlab:
            return String(localized: "code.repositories.favoritesFooter.gitlab",
                          defaultValue: "Pinned repositories live only in StackConnect, at the top of the list. GitLab's star is under “Starred”.",
                          comment: "Code host account, repository list, GitLab: footer of the Pinned section. “Starred” is the chip of starred projects.")
        case .azureDevOps:
            return String(localized: "code.repositories.favoritesFooter.azure",
                          defaultValue: "Pinned repositories live only in StackConnect, at the top of the list.",
                          comment: "Code host account, repository list, Azure DevOps: footer of the Pinned section.")
        }
    }

    // MARK: Empty rows

    static let noMatch = String(localized: "code.repositories.noMatch", defaultValue: "No repository of this account matches.",
                                comment: "Code host account, repository list: the search matches none of the account's repositories (global results may follow).")

    static func emptyScope(_ scope: CodeRepositoryScope) -> String {
        switch scope {
        case .mine:
            return String(localized: "This token doesn't reach any repository yet.", comment: "Code host account: empty repository list.")
        case .watching:
            return String(localized: "code.repositories.empty.watching", defaultValue: "You don't watch any repository yet.",
                          comment: "Code host account, repository list: the Watching list is empty.")
        case .starred:
            return String(localized: "code.repositories.empty.starred", defaultValue: "You haven't starred any repository yet.",
                          comment: "Code host account, repository list: the Starred list is empty.")
        }
    }

    // MARK: Watching

    static let watching = String(localized: "code.repositories.watchingBadge", defaultValue: "Watching",
                                 comment: "Code host account, repository list, VoiceOver: the eye icon of a repository the user watches on the host.")

    // MARK: Global search

    /// "On GitHub", "On GitLab.com", "On gitlab.example.com".
    static func globalTitle(host: CodeHostKind, location: String?) -> String {
        let place: String
        switch host {
        case .github:      place = "GitHub"
        case .gitlab:      place = location ?? "GitLab.com"
        case .azureDevOps: place = location ?? "Azure DevOps"
        }
        return String(localized: "code.repositories.global.title", defaultValue: "On \(place)",
                      comment: "Code host account, repository list: section header of the search results on the whole host. The placeholder is the host, e.g. GitHub, GitLab.com or a self-managed GitLab's address.")
    }

    static func globalFooter(host: CodeHostKind) -> String {
        switch host {
        case .gitlab:
            return String(localized: "code.repositories.global.footer.gitlab",
                          defaultValue: "Public projects and the private ones this token can see. On a self-managed GitLab, the whole instance.",
                          comment: "Code host account, repository list, GitLab: footer of the search results on the whole host.")
        case .github, .azureDevOps:
            return String(localized: "code.repositories.global.footer.github",
                          defaultValue: "Public GitHub repositories and the private ones this token can see. Tap one to open it.",
                          comment: "Code host account, repository list, GitHub: footer of the search results on the whole host.")
        }
    }

    static let noResults = String(localized: "code.repositories.global.empty", defaultValue: "No repositories found.",
                                  comment: "Code host account, repository list: the search on the whole host found nothing.")

    static func sortTitle(_ sort: CodeRepositorySearchSort) -> String {
        switch sort {
        case .bestMatch:
            return String(localized: "code.repositories.sort.bestMatch", defaultValue: "Best Match",
                          comment: "Code host account, repository search: sort option, the host's relevance order.")
        case .mostStars:
            return String(localized: "code.repositories.sort.mostStars", defaultValue: "Most Stars",
                          comment: "Code host account, repository search: sort option, most starred first.")
        case .recentlyUpdated:
            return String(localized: "code.repositories.sort.recentlyUpdated", defaultValue: "Recently Updated",
                          comment: "Code host account, repository search: sort option, most recently updated first.")
        }
    }

    static let sortLabel = String(localized: "code.repositories.sort.label", defaultValue: "Sort",
                                  comment: "Code host account, repository search, VoiceOver: the menu that orders the results on the whole host.")

    /// VoiceOver of a result: "1.2K stars".
    static func stars(_ count: String) -> String {
        CodeDiscoveryCopy.stars(count)
    }
}
