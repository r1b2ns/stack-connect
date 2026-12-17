import Foundation

/// The user-facing strings of the repository home's extras (plan
/// `code-repositories-and-feed.md`, phase 2): header stats, the Releases and
/// Contributors rows, the README preview, Releases, the release detail,
/// Contributors and the README screen. Keyed (`code.*`) like
/// `CodeBrowsingCopy`.
enum CodeDiscoveryCopy {

    // MARK: Header

    /// "**31** stars": the header's star count, the number in bold (swapped
    /// for the compact count by `CodeRepositoryCountLabel`). Plural-aware.
    static func starCount(_ count: Int, locale: Locale = .app) -> AttributedString {
        AttributedString(localized: "code.home.starCount", defaultValue: "**\(count)** stars", locale: locale,
                         comment: "Repository home header: how many people starred the repository. Keep the number in **bold** (Markdown); the app draws it bold and the word in grey.")
    }

    /// "**16** forks": the header's fork count, the number in bold.
    static func forkCount(_ count: Int, locale: Locale = .app) -> AttributedString {
        AttributedString(localized: "code.home.forkCount", defaultValue: "**\(count)** forks", locale: locale,
                         comment: "Repository home header: how many forks the repository has. Keep the number in **bold** (Markdown); the app draws it bold and the word in grey.")
    }

    /// "Fork of octocat/hello-world".
    static func forkedFrom(_ parent: String) -> String {
        String(localized: "code.home.forkedFrom", defaultValue: "Fork of \(parent)",
               comment: "Repository home header: the repository is a fork; the placeholder is the original repository's path, e.g. octocat/hello-world.")
    }

    /// The fork's parent couldn't be opened (private, gone, or the token
    /// can't see it).
    static func parentUnavailable(_ parent: String) -> String {
        String(localized: "code.home.forkedFrom.unavailable", defaultValue: "Couldn't open \(parent). It may be private or this account may not have access.",
               comment: "Toast on the repository home when tapping the original repository of a fork fails; the placeholder is its path, e.g. octocat/hello-world.")
    }

    /// VoiceOver hint of "Fork of …": it opens the original repository.
    static let openParentHint = String(localized: "code.home.forkedFrom.hint", defaultValue: "Opens the original repository",
                                       comment: "VoiceOver hint of the repository home's \"Fork of owner/name\" button.")

    /// VoiceOver: "128 stars".
    static func stars(_ count: String) -> String {
        String(localized: "code.home.stars", defaultValue: "\(count) stars",
               comment: "Repository home header, VoiceOver: how many people starred the repository. The placeholder is a number, e.g. 128 or 1.2K.")
    }

    /// VoiceOver: "14 forks".
    static func forks(_ count: String) -> String {
        String(localized: "code.home.forks", defaultValue: "\(count) forks",
               comment: "Repository home header, VoiceOver: how many forks the repository has. The placeholder is a number, e.g. 14 or 1.2K.")
    }

    /// VoiceOver: "License: MIT".
    static func license(_ name: String) -> String {
        String(localized: "code.home.license", defaultValue: "License: \(name)",
               comment: "Repository home header, VoiceOver: the repository's license. The placeholder is a license name, e.g. MIT.")
    }

    /// VoiceOver: "Website: example.com".
    static func website(_ host: String) -> String {
        String(localized: "code.home.website", defaultValue: "Website: \(host)",
               comment: "Repository home header, VoiceOver: the project's own website, which opens in the browser. The placeholder is a domain, e.g. example.com.")
    }

    // MARK: Menu

    static let releases = String(localized: "code.menu.releases", defaultValue: "Releases",
                                 comment: "Repository home: menu row that opens the repository's releases (GitHub, GitLab); also the Releases screen's title.")
    static let contributors = String(localized: "code.menu.contributors", defaultValue: "Contributors",
                                     comment: "Repository home: menu row that opens the people who committed to the repository; also the Contributors screen's title.")

    // MARK: README

    static let readFullReadme = String(localized: "code.readme.readFull", defaultValue: "Read Full README",
                                       comment: "Repository home: below the README's first paragraphs, opens the whole README.")

    // MARK: Releases

    static let noReleases = String(localized: "code.releases.empty", defaultValue: "No releases yet.",
                                   comment: "Releases: the repository has published no release.")
    static let latestBadge = String(localized: "code.releases.latest", defaultValue: "Latest",
                                    comment: "Releases and release detail: badge of the newest published, non pre-release release.")
    static let prereleaseBadge = String(localized: "code.releases.prerelease", defaultValue: "Pre-release",
                                        comment: "Releases and release detail: badge of a release marked as a pre-release (beta).")
    static let draftBadge = String(localized: "code.releases.draft", defaultValue: "Draft",
                                   comment: "Releases and release detail: badge of a draft release, not published yet.")

    // MARK: Release detail

    static let releaseTitle = String(localized: "code.release.title", defaultValue: "Release",
                                     comment: "Release detail: navigation title of one release (notes, files, tag).")

    /// "Published by mateus-r".
    static func publishedBy(_ author: String) -> String {
        String(localized: "code.release.publishedBy", defaultValue: "Published by \(author)",
               comment: "Release detail: who published the release. The placeholder is a user name.")
    }

    static let notes = String(localized: "code.release.notes", defaultValue: "Notes",
                              comment: "Release detail: section header of the release notes.")
    static let noNotes = String(localized: "code.release.noNotes", defaultValue: "No release notes.",
                                comment: "Release detail: the release has no notes.")
    static let readAll = String(localized: "code.release.readAll", defaultValue: "Read All",
                                comment: "Release detail: shows the rest of long release notes.")
    static let showLess = String(localized: "code.release.showLess", defaultValue: "Show Less",
                                 comment: "Release detail: collapses release notes shown in full.")
    static let files = String(localized: "code.release.files", defaultValue: "Files",
                              comment: "Release detail: section header of the files attached to the release (binaries, source code).")
    static let filesFooter = String(localized: "code.release.filesFooter", defaultValue: "A file opens its download in the browser.",
                                    comment: "Release detail: footer of the release's files.")

    /// "Source code (zip)".
    static func sourceCode(_ format: String) -> String {
        String(localized: "code.release.sourceCode", defaultValue: "Source code (\(format))",
               comment: "Release detail: the source archive the host generates for the release. The placeholder is an archive format, e.g. zip or tar.gz.")
    }

    // MARK: Contributors

    static let noContributors = String(localized: "code.contributors.empty", defaultValue: "No contributors yet.",
                                       comment: "Contributors: nobody committed to the repository yet.")
    static let contributorsFooter = String(localized: "code.contributors.footer", defaultValue: "By commits. A row opens the profile in the browser.",
                                           comment: "Contributors: footer of the list, ordered by commit count.")

    /// "412 commits".
    static func commitCount(_ count: Int) -> String {
        String(localized: "code.contributors.commits", defaultValue: "\(count) commits",
               comment: "Contributors: how many commits a person made to the repository.")
    }
}
