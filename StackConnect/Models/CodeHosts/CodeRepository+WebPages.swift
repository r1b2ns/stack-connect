import Foundation

/// The host pages of a repository that code navigation opens in the browser
/// when the app has no screen of its own for them (tags, the full pull
/// request list). Built from `webURL` (already a sanitized http(s) page) and
/// each host's path:
///
/// | | GitHub | GitLab | Azure DevOps |
/// |---|---|---|---|
/// | Tags | `/tags` | `/-/tags` | `/tags` |
/// | Pull / merge requests | `/pulls` | `/-/merge_requests` | `/pullrequests` |
extension CodeRepository {

    /// The repository's tags page, or `nil` without a web page.
    var tagsWebURL: URL? {
        page(host == .gitlab ? "-/tags" : "tags")
    }

    /// The repository's open pull / merge requests page, or `nil` without a
    /// web page.
    var pullRequestsWebURL: URL? {
        switch host {
        case .github:      return page("pulls")
        case .gitlab:      return page("-/merge_requests")
        case .azureDevOps: return page("pullrequests")
        }
    }

    private func page(_ path: String) -> URL? {
        guard let base = CodeHostWebURL.sanitized(webURL) else { return nil }
        return base.appendingPathComponent(path, isDirectory: false)
    }
}
