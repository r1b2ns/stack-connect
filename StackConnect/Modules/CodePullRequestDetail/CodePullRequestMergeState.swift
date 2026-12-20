import Foundation

// Pull request reviews, phase 5 (plan `pull-request-reviews.md`, Merge
// board): what the merge sheet shows — the readiness list, the methods the
// repository allows, the commit title / message each host takes, "Delete
// branch", the reasons a merge is blocked — and what Merge sends.

// MARK: - Readiness

/// One line of the merge sheet's readiness list (Merge board: Checks,
/// Approvals, Conflicts, Up to date with the target, and any other reason
/// the host gave). The copy is `CodeMergeCopy`'s.
struct CodeMergeReadinessItem: Hashable, Identifiable {

    /// How the line is marked.
    enum Mark: Hashable {
        case ok
        /// Holds the merge back, but the branch only needs an update or a
        /// wait (behind the target, checks still running).
        case warning
        case blocking
        /// The host hasn't said yet.
        case unknown
        /// Nothing to check: neither done nor holding the merge.
        case neutral
    }

    enum Kind: Hashable {
        /// No required check holds the merge; the head's combined status
        /// when the detail read it (a failed one isn't required).
        case checks(CodePipelineStatus?)
        /// The host answered and the pull request has no check at all.
        case noChecks
        case checksFailing
        case checksPending
        /// `approvers`: who approved, the viewer as "You".
        case approvals(approvers: [String])
        case approvalsMissing(Int?)
        case changesRequested
        case noConflicts
        case conflicts
        case upToDate
        case behindTarget
        case draft
        case unresolvedThreads
        case policy(String)
        case other(String?)
        /// Mergeability not worked out yet: the call decides.
        case unknown
    }

    let kind: Kind
    let mark: Mark

    var id: Kind { kind }

    /// The list for `detail` (open), `checks` and `reviewers` as the detail
    /// read them: the four usual lines, each marked by the host's blocks,
    /// then the blocks without a line of their own. An unknown mergeability
    /// is one line saying the host decides. `hasNoChecks`: the host answered
    /// that the pull request has no check (the Checks line says so, neutral).
    static func items(detail: CodePullRequestDetail, checks: CodeCommitChecks?, hasNoChecks: Bool,
                      reviewers: [CodePullRequestReviewer]?) -> [CodeMergeReadinessItem] {
        let mergeability = detail.mergeability
        let blocks = mergeability.blocks.filter { $0 != .notOpen }
        if mergeability.isUnknown && blocks.isEmpty {
            return [CodeMergeReadinessItem(kind: .unknown, mark: .unknown)]
        }
        var items: [CodeMergeReadinessItem] = []
        if blocks.contains(.draft) {
            items.append(CodeMergeReadinessItem(kind: .draft, mark: .blocking))
        }
        if blocks.contains(.checksFailing) {
            items.append(CodeMergeReadinessItem(kind: .checksFailing, mark: .blocking))
        } else if blocks.contains(.checksPending) {
            items.append(CodeMergeReadinessItem(kind: .checksPending, mark: .warning))
        } else if checks == nil && hasNoChecks {
            items.append(CodeMergeReadinessItem(kind: .noChecks, mark: .neutral))
        } else {
            let status = checks?.status
            items.append(CodeMergeReadinessItem(kind: .checks(status), mark: status == .failed ? .warning : .ok))
        }
        if blocks.contains(.changesRequested) {
            items.append(CodeMergeReadinessItem(kind: .changesRequested, mark: .blocking))
        } else if let missing = blocks.compactMap(\.missingApprovals).first {
            items.append(CodeMergeReadinessItem(kind: .approvalsMissing(missing), mark: .blocking))
        } else {
            let approvers = (reviewers ?? []).filter { $0.verdict.isApproval && !$0.isTeam }
                .map { $0.isViewer ? CodePullRequestCopy.you : $0.name }
            items.append(CodeMergeReadinessItem(kind: .approvals(approvers: approvers), mark: .ok))
        }
        if blocks.contains(.conflicts) {
            items.append(CodeMergeReadinessItem(kind: .conflicts, mark: .blocking))
        } else {
            items.append(CodeMergeReadinessItem(kind: .noConflicts, mark: .ok))
        }
        if blocks.contains(.behindTarget) {
            items.append(CodeMergeReadinessItem(kind: .behindTarget, mark: .warning))
        } else {
            items.append(CodeMergeReadinessItem(kind: .upToDate, mark: .ok))
        }
        for block in blocks {
            switch block {
            case .unresolvedThreads:
                items.append(CodeMergeReadinessItem(kind: .unresolvedThreads, mark: .blocking))
            case .policy(let name):
                items.append(CodeMergeReadinessItem(kind: .policy(name), mark: .blocking))
            case .other(let text):
                items.append(CodeMergeReadinessItem(kind: .other(text), mark: .blocking))
            default:
                break
            }
        }
        return items
    }
}

private extension CodePullRequestMergeBlock {
    /// `.approvalsMissing`'s count (`.some(nil)` when the host didn't say).
    var missingApprovals: Int?? {
        if case .approvalsMissing(let count) = self { return .some(count) }
        return nil
    }
}

// MARK: - Commit defaults

/// The commit title and message each host writes by default, prefilled in
/// the sheet. Sent only when edited, so the host's own templates apply
/// otherwise.
enum CodeMergeDefaults {

    /// GitHub only (`commit_title`): "Merge pull request #47 from
    /// owner/branch", or the squash commit's "Title (#47)". `nil`: the host
    /// takes no title for `method` (or it can't be told: a fork's branch).
    static func title(for method: CodeMergeMethod, detail: CodePullRequestDetail, repository: CodeRepository) -> String? {
        guard repository.host == .github, method.takesCommitMessage else { return nil }
        switch method {
        case .squash:
            return "\(detail.title) (#\(detail.number))"
        default:
            guard !detail.isFromFork, !detail.sourceBranch.isEmpty,
                  let owner = repository.fullPath.split(separator: "/").first else { return "" }
            return "Merge pull request #\(detail.number) from \(owner)/\(detail.sourceBranch)"
        }
    }

    /// The commit message: GitHub's merge commit takes the title as its
    /// body (squash: empty, GitHub lists the commits); GitLab "Merge branch
    /// 'a' into 'b'" (squash: the title); Azure DevOps "Merged PR 47:
    /// Title". `nil`: no message for `method` (rebase, fast-forward).
    static func message(for method: CodeMergeMethod, detail: CodePullRequestDetail, repository: CodeRepository) -> String? {
        guard method.takesCommitMessage else { return nil }
        switch repository.host {
        case .github:
            return method == .squash ? "" : detail.title
        case .gitlab:
            if method == .squash { return detail.title }
            return "Merge branch '\(detail.sourceBranch)' into '\(detail.targetBranch)'\n\n\(detail.title)\n\n"
                + "See merge request \(repository.fullPath)!\(detail.number)"
        case .azureDevOps:
            return "Merged PR \(detail.number): \(detail.title)"
        }
    }
}

extension CodeMergeMethod {

    /// The analytics `method` value.
    var analyticsValue: String {
        switch self {
        case .merge:       return "merge"
        case .squash:      return "squash"
        case .rebase:      return "rebase"
        case .rebaseMerge: return "rebase_merge"
        case .fastForward: return "fast_forward"
        }
    }
}

// MARK: - Sheet

/// A merge the host took: the sheet's success state ("Pull Request #47
/// Merged").
struct CodeMergeResult: Equatable {
    let number: Int
    let host: CodeHostKind
    let targetBranch: String
    let sourceBranch: String
    let deletedSourceBranch: Bool
}

/// The merge sheet (Merge board): open or not, the method and fields, the
/// call in flight, its failure or its result. Kept while the sheet closes
/// and reopens (nothing typed is lost) until a merge succeeds.
struct CodeMergeSheetState: Equatable {
    var isPresented = false
    var method: CodeMergeMethod
    /// GitHub's commit title (empty when the host takes none).
    var title: String
    var message: String
    var deleteSourceBranch: Bool
    var isTitleEdited = false
    var isMessageEdited = false
    var isMerging = false
    /// A refusal or a failure, in the sheet's alert (the sheet stays).
    var errorMessage: String?
    /// The head moved: the alert offers Reload.
    var offersReload = false
    /// "This token only reads", over the merge sheet.
    var tokenFlow = CodeReadOnlyTokenFlow()
    var result: CodeMergeResult?
    /// "Merge without waiting for requirements to be met": off each time
    /// the sheet opens, never stored.
    var bypassRules = false
    /// Azure DevOps: why the policies are bypassed (required there).
    var bypassReason = ""
    /// Merge was tapped with the bypass on: the confirmation is showing.
    var isConfirmingBypass = false
}

// MARK: - UiState

struct CodePullRequestMergeUiState {
    let repository: CodeRepository
    let account: AccountModel
    var detail: CodePullRequestDetail
    /// The detail's checks and reviewers (readiness lines).
    var checks: CodeCommitChecks?
    /// The host answered and the pull request has no check.
    var hasNoChecks = false
    var reviewers: [CodePullRequestReviewer]?
    /// The token is known to only read: the sheet says so, Merge stays on
    /// and opens "This token only reads".
    var isKnownReadOnly = false
    /// The server can't merge bypassing the rules (GitHub Enterprise Server
    /// without the asynchronous merge): not offered this session.
    var isBypassUnsupported = false
    var sheet: CodeMergeSheetState

    init(repository: CodeRepository, account: AccountModel, detail: CodePullRequestDetail) {
        self.repository = repository
        self.account = account
        self.detail = detail
        let method = detail.preferredMergeMethod ?? .merge
        self.sheet = CodeMergeSheetState(
            method: method,
            title: CodeMergeDefaults.title(for: method, detail: detail, repository: repository) ?? "",
            message: CodeMergeDefaults.message(for: method, detail: detail, repository: repository) ?? "",
            deleteSourceBranch: detail.deletesSourceBranchByDefault
        )
    }

    var host: CodeHostKind { repository.host }
    /// "#47" or "!47".
    var reference: String { host.pullRequestReference(detail.number) }

    /// The Merge button shows on open pull requests (drafts too: the sheet
    /// explains why it's blocked).
    var canShowMerge: Bool { detail.state.isOpen }

    /// The methods offered, in the host's order; the one picked when the
    /// repository lists none.
    var methods: [CodeMergeMethod] {
        detail.allowedMergeMethods.isEmpty ? [sheet.method] : detail.allowedMergeMethods
    }

    /// What the host said holds the merge back (merged / closed aside: the
    /// button isn't shown then).
    var blocks: [CodePullRequestMergeBlock] { detail.mergeability.blocks.filter { $0 != .notOpen } }

    /// A known block disables Merge (its reason shows above it). An
    /// unknown mergeability lets the call decide.
    var isBlocked: Bool { !blocks.isEmpty }

    var readiness: [CodeMergeReadinessItem] {
        CodeMergeReadinessItem.items(detail: detail, checks: checks, hasNoChecks: hasNoChecks, reviewers: reviewers)
    }

    /// GitHub takes a commit title (merge and squash).
    var takesTitle: Bool { CodeMergeDefaults.title(for: sheet.method, detail: detail, repository: repository) != nil }
    /// The method writes a commit with a message (not rebase or
    /// fast-forward).
    var takesMessage: Bool { sheet.method.takesCommitMessage }

    /// "Delete branch" is offered: the branch is known and not a fork's.
    var canDeleteSourceBranch: Bool { !detail.sourceBranch.isEmpty && !detail.isFromFork }

    /// GitHub deletes merged branches itself in this repository: the switch
    /// stays on (turning it off wouldn't keep the branch).
    var isDeletionHostManaged: Bool { host == .github && detail.deletesSourceBranchByDefault }

    // MARK: Bypass

    /// The sheet offers "Merge without waiting for requirements to be met":
    /// blocked only by requirements a bypass skips, and the host lets the
    /// viewer try (`CodePullRequestDetail.offersMergeBypass(on:)`; never on
    /// GitLab, never for conflicts or a draft).
    var offersBypass: Bool {
        canShowMerge && isBlocked && !isBypassUnsupported && detail.offersMergeBypass(on: host)
    }

    /// The bypass switch is on (and still offered).
    var isBypassing: Bool { offersBypass && sheet.bypassRules }

    /// Azure DevOps asks for a reason to bypass its policies.
    var requiresBypassReason: Bool { isBypassing && host == .azureDevOps }

    /// The reason without surrounding blanks; `nil` when blank.
    var trimmedBypassReason: String? {
        let text = sheet.bypassReason.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Merge is enabled: nothing blocks (or every block is bypassed, with
    /// the reason Azure DevOps asks for), nothing in flight, not merged yet.
    var canMerge: Bool {
        guard canShowMerge, !sheet.isMerging, sheet.result == nil else { return false }
        guard isBlocked else { return true }
        return isBypassing && (!requiresBypassReason || trimmedBypassReason != nil)
    }

    /// What Merge sends: the title / message only when edited (else the
    /// host's own), the head the user saw, the bypass when switched on.
    var options: CodeMergeOptions {
        let method = sheet.method
        let defaultTitle = CodeMergeDefaults.title(for: method, detail: detail, repository: repository)
        let defaultMessage = CodeMergeDefaults.message(for: method, detail: detail, repository: repository)
        let title = defaultTitle != nil && sheet.isTitleEdited && sheet.title != defaultTitle ? sheet.title : nil
        let message = defaultMessage != nil && sheet.isMessageEdited && sheet.message != defaultMessage ? sheet.message : nil
        return CodeMergeOptions(
            method: method, title: title, message: message,
            deleteSourceBranch: canDeleteSourceBranch && (sheet.deleteSourceBranch || isDeletionHostManaged),
            expectedHeadSHA: detail.headSHA,
            bypassRules: isBypassing,
            bypassReason: requiresBypassReason ? trimmedBypassReason : nil
        )
    }
}
