import SwiftUI

/// Pull request reviews, phase 5: the merge sheet's strings (keys
/// `code.merge.*`). Method names follow each host (GitHub "Merge Commit",
/// GitLab "Fast-Forward"); GitLab says "merge request".
enum CodeMergeCopy {

    // MARK: Buttons and titles

    static let mergeButton = String(localized: "code.merge.button", defaultValue: "Merge",
                                    comment: "Pull request detail: button opening the merge sheet; also the merge sheet's button for a merge commit.")

    /// Azure DevOps completes a pull request (prototype: Concluir): the
    /// bar's button and the sheet's confirm there.
    static let completeButton = String(localized: "code.merge.button.azure", defaultValue: "Complete",
                                       comment: "Pull request detail, Azure DevOps: button opening the merge sheet and the sheet's confirm. Complete is Azure DevOps' word for merging a pull request.")

    /// The bar's button: Merge, or Complete on Azure DevOps.
    static func mergeButton(_ host: CodeHostKind) -> String {
        host == .azureDevOps ? completeButton : mergeButton
    }

    /// "Merge · #47".
    static func sheetTitle(_ reference: String) -> String {
        String(localized: "code.merge.sheet.title", defaultValue: "Merge · \(reference)",
               comment: "Pull request merge sheet: title. The placeholder is the pull request's reference, e.g. #47 or !47.")
    }

    /// "Merge · #47", "Complete · !47" on Azure DevOps.
    static func sheetTitle(_ reference: String, host: CodeHostKind) -> String {
        guard host == .azureDevOps else { return sheetTitle(reference) }
        return String(localized: "code.merge.sheet.title.azure", defaultValue: "Complete · \(reference)",
                      comment: "Pull request merge sheet, Azure DevOps: title. Complete is Azure DevOps' word for merging. The placeholder is the pull request's reference, e.g. !47.")
    }

    /// The sheet's confirm on `host`: Complete on Azure DevOps (the method
    /// is picked above it), else by method.
    static func confirmTitle(_ method: CodeMergeMethod, host: CodeHostKind) -> String {
        host == .azureDevOps ? completeButton : confirmTitle(method)
    }

    /// The sheet's Merge: "Merge", "Squash and Merge", "Rebase and Merge"…
    static func confirmTitle(_ method: CodeMergeMethod) -> String {
        switch method {
        case .merge:
            return mergeButton
        case .squash:
            return String(localized: "code.merge.confirm.squash", defaultValue: "Squash and Merge",
                          comment: "Pull request merge sheet: Merge with the Squash method.")
        case .rebase:
            return String(localized: "code.merge.confirm.rebase", defaultValue: "Rebase and Merge",
                          comment: "Pull request merge sheet: Merge with the Rebase method.")
        case .rebaseMerge:
            return String(localized: "code.merge.confirm.semiLinear", defaultValue: "Semi-Linear Merge",
                          comment: "Pull request merge sheet: Merge rebasing the commits, then adding a merge commit (semi-linear history).")
        case .fastForward:
            return String(localized: "code.merge.confirm.fastForward", defaultValue: "Fast-Forward Merge",
                          comment: "Pull request merge sheet, GitLab: Merge with the fast-forward method (no merge commit).")
        }
    }

    // MARK: Method

    static let methodHeader = String(localized: "code.merge.method.header", defaultValue: "Merge Method",
                                     comment: "Pull request merge sheet: header of the choice between merge methods (merge commit, squash, rebase).")

    /// The method's name as `host` writes it.
    static func methodTitle(_ method: CodeMergeMethod, host: CodeHostKind) -> String {
        switch method {
        case .merge:
            if host == .github {
                return String(localized: "code.merge.method.mergeCommit", defaultValue: "Merge Commit",
                              comment: "Pull request merge sheet, GitHub: the merge method adding a merge commit.")
            }
            // Its own key, not the button's: the picker's segment is the
            // method's short name ("Merge"), the button an action.
            return String(localized: "code.merge.method.merge", defaultValue: "Merge",
                          comment: "Pull request merge sheet, GitLab and Azure DevOps: the merge method adding a merge commit, as a short segment of the method picker.")
        case .squash:
            return String(localized: "code.merge.method.squash", defaultValue: "Squash",
                          comment: "Pull request merge sheet: the merge method combining the commits into one.")
        case .rebase:
            return String(localized: "code.merge.method.rebase", defaultValue: "Rebase",
                          comment: "Pull request merge sheet: the merge method replaying the commits onto the target, no merge commit.")
        case .rebaseMerge:
            return String(localized: "code.merge.method.semiLinear", defaultValue: "Semi-Linear",
                          comment: "Pull request merge sheet: the merge method rebasing, then adding a merge commit (semi-linear history).")
        case .fastForward:
            return String(localized: "code.merge.method.fastForward", defaultValue: "Fast-Forward",
                          comment: "Pull request merge sheet, GitLab: the fast-forward merge method.")
        }
    }

    /// What the method does, under the choice.
    static func methodHelp(_ method: CodeMergeMethod, host: CodeHostKind, target: String) -> String {
        switch method {
        case .merge:
            switch host {
            case .github:
                return String(localized: "code.merge.method.merge.help.github", defaultValue: "Adds a merge commit with every commit of the pull request.",
                              comment: "Pull request merge sheet, GitHub: help under Merge Commit.")
            case .gitlab:
                return String(localized: "code.merge.method.merge.help.gitlab", defaultValue: "Adds a merge commit, the project's merge method.",
                              comment: "Pull request merge sheet, GitLab: help under Merge.")
            case .azureDevOps:
                return String(localized: "code.merge.method.merge.help.azure", defaultValue: "Adds a merge commit, without fast-forward.",
                              comment: "Pull request merge sheet, Azure DevOps: help under Merge (no fast-forward).")
            }
        case .squash:
            return String(localized: "code.merge.method.squash.help", defaultValue: "Combines every commit into one commit on \(target).",
                          comment: "Pull request merge sheet: help under Squash. The placeholder is the target branch, e.g. main.")
        case .rebase:
            if host == .azureDevOps {
                return String(localized: "code.merge.method.rebase.help.azure", defaultValue: "Rebases the commits onto \(target) and fast-forwards it.",
                              comment: "Pull request merge sheet, Azure DevOps: help under Rebase. The placeholder is the target branch.")
            }
            return String(localized: "code.merge.method.rebase.help", defaultValue: "Replays the commits onto \(target), without a merge commit.",
                          comment: "Pull request merge sheet, GitHub: help under Rebase. The placeholder is the target branch.")
        case .rebaseMerge:
            return String(localized: "code.merge.method.semiLinear.help", defaultValue: "Rebases the commits onto \(target), then adds a merge commit.",
                          comment: "Pull request merge sheet: help under Semi-Linear. The placeholder is the target branch.")
        case .fastForward:
            return String(localized: "code.merge.method.fastForward.help", defaultValue: "Moves \(target) forward to the branch, without a merge commit.",
                          comment: "Pull request merge sheet, GitLab: help under Fast-Forward. The placeholder is the target branch.")
        }
    }

    // MARK: Commit

    static let commitHeader = String(localized: "code.merge.commit.header", defaultValue: "Commit Message",
                                     comment: "Pull request merge sheet: header of the merge (or squash) commit's title and message.")
    static let commitTitlePlaceholder = String(localized: "code.merge.commit.titlePlaceholder", defaultValue: "Commit title",
                                               comment: "Pull request merge sheet, GitHub: placeholder of the commit title field.")
    static let commitBodyPlaceholder = String(localized: "code.merge.commit.bodyPlaceholder", defaultValue: "Description (optional)",
                                              comment: "Pull request merge sheet, GitHub: placeholder of the commit description field.")
    static let commitMessagePlaceholder = String(localized: "code.merge.commit.messagePlaceholder", defaultValue: "Commit message",
                                                 comment: "Pull request merge sheet, GitLab and Azure DevOps: placeholder of the commit message field.")

    // MARK: Delete branch

    /// "Delete Branch feature/tags" (the branch is shown monospaced apart).
    static let deleteBranch = String(localized: "code.merge.deleteBranch", defaultValue: "Delete Branch",
                                     comment: "Pull request merge sheet: switch deleting the source branch after the merge. The branch name shows under it.")
    static let deleteBranchHostManaged = String(localized: "code.merge.deleteBranch.hostManaged",
                                                defaultValue: "This repository deletes merged branches itself.",
                                                comment: "Pull request merge sheet, GitHub: the repository setting deletes the branch after every merge, so the switch stays on.")

    // MARK: Readiness

    static func markLabel(_ mark: CodeMergeReadinessItem.Mark) -> String {
        switch mark {
        case .ok:
            return String(localized: "code.merge.mark.ok", defaultValue: "OK",
                          comment: "Pull request merge sheet, VoiceOver: a readiness line that doesn't hold the merge.")
        case .warning:
            return String(localized: "code.merge.mark.warning", defaultValue: "Needs attention",
                          comment: "Pull request merge sheet, VoiceOver: a readiness line that holds the merge until the branch is updated or checks finish.")
        case .blocking:
            return String(localized: "code.merge.mark.blocking", defaultValue: "Blocks the merge",
                          comment: "Pull request merge sheet, VoiceOver: a readiness line that blocks the merge.")
        case .unknown:
            return String(localized: "code.merge.mark.unknown", defaultValue: "Not known yet",
                          comment: "Pull request merge sheet, VoiceOver: the host hasn't said whether the pull request can be merged.")
        case .neutral:
            return String(localized: "code.merge.mark.neutral", defaultValue: "Nothing to check",
                          comment: "Pull request merge sheet, VoiceOver: a readiness line with nothing to check (e.g. the pull request has no CI checks).")
        }
    }

    /// A readiness line's title and detail.
    static func readiness(_ item: CodeMergeReadinessItem, host: CodeHostKind, source: String, target: String) -> (title: String, detail: String) {
        switch item.kind {
        case .checks(let status):
            return (checksTitle, checksDetail(status))
        case .noChecks:
            return (checksTitle, noChecks(host: host))
        case .checksFailing:
            return (checksTitle, String(localized: "code.merge.ready.checks.failing", defaultValue: "A required check failed.",
                                        comment: "Pull request merge sheet, Checks line: a required CI check failed."))
        case .checksPending:
            return (checksTitle, String(localized: "code.merge.ready.checks.pending", defaultValue: "Required checks are still running.",
                                        comment: "Pull request merge sheet, Checks line: required CI checks haven't finished."))
        case .approvals(let approvers):
            guard !approvers.isEmpty else {
                return (approvalsTitle, String(localized: "code.merge.ready.approvals.none", defaultValue: "No more approvals are needed.",
                                               comment: "Pull request merge sheet, Approvals line: the host asks for no more approvals."))
            }
            let names = approvers.formatted(.list(type: .and).locale(.app))
            return (approvalsTitle, String(localized: "code.merge.ready.approvals.ok", defaultValue: "Approved by \(names).",
                                           comment: "Pull request merge sheet, Approvals line: who approved. The placeholder is a list of names, e.g. “diego-s and marina-k”."))
        case .approvalsMissing(let count):
            return (approvalsTitle, approvalsMissing(count))
        case .changesRequested:
            return (approvalsTitle, String(localized: "code.merge.ready.changesRequested", defaultValue: "A reviewer requested changes.",
                                           comment: "Pull request merge sheet, Approvals line: a reviewer's change request holds the merge."))
        case .noConflicts:
            return (String(localized: "code.merge.ready.noConflicts", defaultValue: "No Conflicts",
                           comment: "Pull request merge sheet: title of the line saying the branch merges cleanly."),
                    String(localized: "code.merge.ready.noConflicts.detail", defaultValue: "Can be merged without conflicts.",
                           comment: "Pull request merge sheet: the branch merges cleanly into the target."))
        case .conflicts:
            return (String(localized: "code.merge.ready.conflicts", defaultValue: "Conflicts",
                           comment: "Pull request merge sheet: title of the line saying the branch conflicts with the target."),
                    String(localized: "code.merge.ready.conflicts.detail", defaultValue: "The branch conflicts with \(target).",
                           comment: "Pull request merge sheet: the branch conflicts with the target. The placeholder is the target branch, e.g. main."))
        case .upToDate:
            return (upToDateTitle(target),
                    String(localized: "code.merge.ready.upToDate.detail", defaultValue: "No update needed before merging.",
                           comment: "Pull request merge sheet: the branch doesn't need to be updated with the target first."))
        case .behindTarget:
            return (upToDateTitle(target),
                    String(localized: "code.merge.ready.behind.detail", defaultValue: "\(target) has new commits, and the branch rules ask to update first.",
                           comment: "Pull request merge sheet: the branch must be updated with the target first. The placeholder is the target branch."))
        case .draft:
            return (String(localized: "code.merge.ready.draft", defaultValue: "Draft",
                           comment: "Pull request merge sheet: title of the line saying the pull request is a draft."),
                    String(localized: "code.merge.ready.draft.detail", defaultValue: "Marked as a draft.",
                           comment: "Pull request merge sheet: the pull request is marked as a draft."))
        case .unresolvedThreads:
            return (String(localized: "code.merge.ready.threads", defaultValue: "Unresolved Threads",
                           comment: "Pull request merge sheet: title of the line saying comment threads must be resolved first."),
                    String(localized: "code.merge.ready.threads.detail", defaultValue: "Every thread must be resolved before merging.",
                           comment: "Pull request merge sheet: the host asks for every comment thread to be resolved first."))
        case .policy(let name):
            return (policyTitle, policyText(name))
        case .other(let text):
            return (String(localized: "code.merge.ready.other", defaultValue: "Not Ready",
                           comment: "Pull request merge sheet: title of the line with another reason the host gave."),
                    otherText(text, host: host))
        case .unknown:
            return (String(localized: "code.merge.ready.unknown", defaultValue: "Not Checked Yet",
                           comment: "Pull request merge sheet: title of the line saying the host hasn't worked out whether it can be merged."),
                    String(localized: "code.merge.ready.unknown.detail", defaultValue: "\(host.displayName) is still checking whether this can be merged. You can try; \(host.displayName) decides.",
                           comment: "Pull request merge sheet: mergeability unknown. Both placeholders are the host name: GitHub, GitLab or Azure DevOps."))
        }
    }

    private static let checksTitle = String(localized: "code.merge.ready.checks", defaultValue: "Checks",
                                            comment: "Pull request merge sheet: title of the line about CI checks.")
    private static let approvalsTitle = String(localized: "code.merge.ready.approvals", defaultValue: "Approvals",
                                               comment: "Pull request merge sheet: title of the line about approvals.")
    private static let policyTitle = String(localized: "code.merge.ready.policy", defaultValue: "Branch Policy",
                                            comment: "Pull request merge sheet, Azure DevOps: title of the line about a branch policy not met.")

    private static func upToDateTitle(_ target: String) -> String {
        String(localized: "code.merge.ready.upToDate", defaultValue: "Up to Date with \(target)",
               comment: "Pull request merge sheet: title of the line about updating the branch with the target. The placeholder is the target branch, e.g. main.")
    }

    /// "No checks on this pull request" ("merge request" on GitLab).
    private static func noChecks(host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.merge.ready.checks.noneOnMergeRequest", defaultValue: "No checks on this merge request.",
                          comment: "Pull request merge sheet, GitLab, Checks line: the merge request has no CI pipeline or check at all.")
        }
        return String(localized: "code.merge.ready.checks.noneOnPullRequest", defaultValue: "No checks on this pull request.",
                      comment: "Pull request merge sheet, Checks line: the pull request has no CI run or check at all (GitHub, Azure DevOps).")
    }

    private static func checksDetail(_ status: CodePipelineStatus?) -> String {
        switch status {
        case .succeeded?:
            return String(localized: "code.merge.ready.checks.passed", defaultValue: "Checks passed.",
                          comment: "Pull request merge sheet, Checks line: every CI check passed.")
        case .failed?:
            return String(localized: "code.merge.ready.checks.notRequired", defaultValue: "A check failed, but it isn't required to merge.",
                          comment: "Pull request merge sheet, Checks line: a CI check failed that the branch rules don't require.")
        case .running?, .queued?:
            return String(localized: "code.merge.ready.checks.runningNotRequired", defaultValue: "Checks are still running; none is required to merge.",
                          comment: "Pull request merge sheet, Checks line: CI checks are running but none is required.")
        default:
            return String(localized: "code.merge.ready.checks.none", defaultValue: "No required check is failing.",
                          comment: "Pull request merge sheet, Checks line: nothing known holds the merge.")
        }
    }

    private static func approvalsMissing(_ count: Int?) -> String {
        guard let count else {
            return String(localized: "code.merge.ready.approvals.missing", defaultValue: "More approvals are needed.",
                          comment: "Pull request merge sheet: the branch rules ask for more approvals (how many unknown).")
        }
        return String(localized: "code.merge.ready.approvals.missingCount", defaultValue: "\(count) more approvals needed.",
                      comment: "Pull request merge sheet: how many more approvals the branch rules ask for. The placeholder is the count.")
    }

    private static func policyText(_ name: String) -> String {
        guard !name.isEmpty else {
            return String(localized: "code.merge.ready.policy.unnamed", defaultValue: "A branch policy isn't met yet.",
                          comment: "Pull request merge sheet, Azure DevOps: a branch policy without a name holds the merge.")
        }
        return String(localized: "code.merge.ready.policy.detail", defaultValue: "“\(name)” isn't met yet.",
                      comment: "Pull request merge sheet, Azure DevOps: a branch policy holds the merge. The placeholder is the policy's name as Azure DevOps shows it.")
    }

    private static func otherText(_ text: String?, host: CodeHostKind) -> String {
        guard let text, !text.isEmpty else {
            return String(localized: "code.merge.ready.other.detail", defaultValue: "\(host.displayName) can't merge this right now. Open it on \(host.displayName) to see why.",
                          comment: "Pull request merge sheet: the host holds the merge for another reason. Both placeholders are the host name.")
        }
        return String(localized: "code.merge.ready.other.code", defaultValue: "\(host.displayName) can't merge this right now (\(text)). Open it on \(host.displayName) to see why.",
                      comment: "Pull request merge sheet: the host holds the merge for another reason. Arguments: the host name, the host's own status code (English, e.g. jira_association_missing), the host name again.")
    }

    // MARK: Blocked reasons

    /// Why Merge is off, above it: one sentence per block.
    static func blockedReason(_ blocks: [CodePullRequestMergeBlock], host: CodeHostKind, source: String, target: String) -> String? {
        let reasons = blocks.compactMap { reason(for: $0, host: host, source: source, target: target) }
        return reasons.isEmpty ? nil : reasons.joined(separator: "\n")
    }

    static func reason(for block: CodePullRequestMergeBlock, host: CodeHostKind, source: String, target: String) -> String? {
        let name = host.displayName
        switch block {
        case .notOpen:
            return nil
        case .draft:
            if host == .gitlab {
                return String(localized: "code.merge.reason.draft.gitlab", defaultValue: "This merge request is a draft. Mark it as ready on GitLab before merging.",
                              comment: "Pull request merge sheet, GitLab: why Merge is off: the merge request is a draft.")
            }
            return String(localized: "code.merge.reason.draft", defaultValue: "This pull request is a draft. Mark it as ready for review on \(name) before merging.",
                          comment: "Pull request merge sheet: why Merge is off: the pull request is a draft. The placeholder is GitHub or Azure DevOps.")
        case .conflicts:
            return String(localized: "code.merge.reason.conflicts", defaultValue: "Resolve the conflicts on \(name) or in your editor and push again.",
                          comment: "Pull request merge sheet: why Merge is off: conflicts. The placeholder is GitHub, GitLab or Azure DevOps.")
        case .checksFailing:
            return String(localized: "code.merge.reason.checksFailing", defaultValue: "Merging opens up once the required checks pass.",
                          comment: "Pull request merge sheet: why Merge is off: a required CI check failed.")
        case .checksPending:
            return String(localized: "code.merge.reason.checksPending", defaultValue: "Required checks are still running. Merging opens up once they pass.",
                          comment: "Pull request merge sheet: why Merge is off: required CI checks are running.")
        case .approvalsMissing(let count):
            return approvalsMissing(count)
        case .changesRequested:
            return String(localized: "code.merge.reason.changesRequested", defaultValue: "A reviewer requested changes. Merging opens up once they approve.",
                          comment: "Pull request merge sheet: why Merge is off: a reviewer's change request holds it.")
        case .behindTarget:
            return String(localized: "code.merge.reason.behind", defaultValue: "Update \(source) with \(target) before merging.",
                          comment: "Pull request merge sheet: why Merge is off: the branch is behind the target. Arguments: the source branch, the target branch.")
        case .unresolvedThreads:
            return String(localized: "code.merge.reason.threads", defaultValue: "Resolve every thread before merging.",
                          comment: "Pull request merge sheet: why Merge is off: comment threads must be resolved.")
        case .policy(let policy):
            return policyText(policy)
        case .other(let text):
            return otherText(text, host: host)
        }
    }

    // MARK: Bypass

    /// The switch merging without waiting for the requirements.
    static func bypassToggle(_ host: CodeHostKind) -> String {
        if host == .azureDevOps {
            return String(localized: "code.merge.bypass.toggle.azure", defaultValue: "Complete without waiting for policies to be met (bypass policies)",
                          comment: "Pull request merge sheet, Azure DevOps: switch completing the pull request even though its branch policies aren't met. Shown in red: it overrides the repository's rules.")
        }
        return String(localized: "code.merge.bypass.toggle", defaultValue: "Merge without waiting for requirements to be met (bypass rules)",
                      comment: "Pull request merge sheet, GitHub: switch merging even though the branch rules (checks, approvals) aren't met. Shown in red: it overrides the repository's rules.")
    }

    /// Under the switch, once on: what the bypass ignores and that it is
    /// recorded.
    static func bypassWarning(_ host: CodeHostKind) -> String {
        if host == .azureDevOps {
            return String(localized: "code.merge.bypass.warning.azure", defaultValue: "The policies marked above will be ignored. Azure DevOps records the bypass and your reason on the pull request.",
                          comment: "Pull request merge sheet, Azure DevOps: warning once the bypass switch is on. The blocked policies are listed above it.")
        }
        return String(localized: "code.merge.bypass.warning", defaultValue: "The requirements marked above will be ignored. GitHub records the bypass in the repository's audit log.",
                      comment: "Pull request merge sheet, GitHub: warning once the bypass switch is on. The unmet requirements (checks, approvals) are listed above it.")
    }

    static let bypassReasonHeader = String(localized: "code.merge.bypass.reason.header", defaultValue: "Reason for Bypassing",
                                           comment: "Pull request merge sheet, Azure DevOps: header of the field with the reason for bypassing the branch policies.")
    static let bypassReasonPlaceholder = String(localized: "code.merge.bypass.reason.placeholder", defaultValue: "Required by Azure DevOps",
                                                comment: "Pull request merge sheet, Azure DevOps: placeholder of the required field with the reason for bypassing the branch policies.")

    /// The sheet's Merge while bypassing.
    static func bypassConfirmTitle(_ host: CodeHostKind) -> String {
        if host == .azureDevOps {
            return String(localized: "code.merge.bypass.confirm.azure", defaultValue: "Complete, Bypassing Policies",
                          comment: "Pull request merge sheet, Azure DevOps: the confirm button once the bypass switch is on. Complete is Azure DevOps' word for merging.")
        }
        return String(localized: "code.merge.bypass.confirm", defaultValue: "Merge, Bypassing Rules",
                      comment: "Pull request merge sheet, GitHub: the merge button once the bypass switch is on.")
    }

    /// The confirmation before a merge bypassing the rules.
    static func bypassConfirmation(_ reference: String, target: String, host: CodeHostKind) -> StackConfirmation {
        let title: String
        let message: String
        if host == .azureDevOps {
            title = String(localized: "code.merge.bypass.alert.title.azure", defaultValue: "Bypass the policies?",
                           comment: "Pull request merge sheet, Azure DevOps: title of the confirmation before completing while bypassing the branch policies.")
            message = String(localized: "code.merge.bypass.alert.message.azure", defaultValue: "\(reference) will be completed into \(target) although its policies aren't met. Azure DevOps records this bypass with your reason.",
                             comment: "Pull request merge sheet, Azure DevOps: confirmation before bypassing the branch policies. Arguments: the pull request's reference (e.g. !47), the target branch.")
        } else {
            title = String(localized: "code.merge.bypass.alert.title", defaultValue: "Bypass the rules?",
                           comment: "Pull request merge sheet, GitHub: title of the confirmation before merging while bypassing the branch rules.")
            message = String(localized: "code.merge.bypass.alert.message", defaultValue: "\(reference) will be merged into \(target) although its requirements aren't met. GitHub records this bypass.",
                             comment: "Pull request merge sheet, GitHub: confirmation before bypassing the branch rules. Arguments: the pull request's reference (e.g. #47), the target branch.")
        }
        return StackConfirmation(title: title, message: message, confirmTitle: bypassConfirmTitle(host), isDestructive: true,
                                 confirmIdentifier: "codeMerge.sheet.bypassConfirm")
    }

    static let readOnlyNote = String(localized: "code.merge.readOnlyNote", defaultValue: "This token only reads. Tap Merge to see the permission it needs.",
                                     comment: "Pull request merge sheet: the token can't merge; the Merge button stays on and explains the permission needed.")

    // MARK: Done

    /// "Pull Request #47 Merged" / "Merge Request !47 Merged".
    static func doneTitle(_ result: CodeMergeResult) -> String {
        let reference = result.host.pullRequestReference(result.number)
        if result.host == .gitlab {
            return String(localized: "code.merge.done.title.gitlab", defaultValue: "Merge Request \(reference) Merged",
                          comment: "Pull request merge sheet, GitLab: title once merged. The placeholder is the reference, e.g. !47.")
        }
        return String(localized: "code.merge.done.title", defaultValue: "Pull Request \(reference) Merged",
                      comment: "Pull request merge sheet: title once merged. The placeholder is the reference, e.g. #47.")
    }

    static func doneMessage(_ result: CodeMergeResult) -> String {
        let target = result.targetBranch
        let source = result.sourceBranch
        if result.deletedSourceBranch {
            return String(localized: "code.merge.done.deleted", defaultValue: "Merged into \(target). The branch \(source) was deleted.",
                          comment: "Pull request merge sheet: once merged, the source branch deleted. Arguments: the target branch, the source branch.")
        }
        return String(localized: "code.merge.done.kept", defaultValue: "Merged into \(target). The branch \(source) was kept.",
                      comment: "Pull request merge sheet: once merged, the source branch kept. Arguments: the target branch, the source branch.")
    }

    static func backToList(_ host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.merge.done.back.gitlab", defaultValue: "Back to Merge Requests",
                          comment: "Pull request merge sheet, GitLab: once merged, button closing the sheet and the merge request.")
        }
        return String(localized: "code.merge.done.back", defaultValue: "Back to Pull Requests",
                      comment: "Pull request merge sheet: once merged, button closing the sheet and the pull request.")
    }

    // MARK: Errors

    /// A refused merge: the head moved, the host's message, or the review
    /// copy.
    static func message(for error: CodePullRequestWriteError, host: CodeHostKind) -> String {
        switch error {
        case .headChanged:
            return String(localized: "code.merge.error.headChanged", defaultValue: "New commits were pushed. Reload and review them before merging.",
                          comment: "Pull request merge sheet: the source branch moved since the pull request was read; nothing was merged.")
        case .bypassUnsupported:
            return String(localized: "code.merge.error.bypassUnsupported", defaultValue: "This server can't merge while bypassing the rules. Nothing was merged.",
                          comment: "Pull request merge sheet, GitHub Enterprise Server: the server has no merge that bypasses the branch rules; nothing was merged.")
        case .mergeStillProcessing:
            return String(localized: "code.merge.error.stillProcessing", defaultValue: "\(host.displayName) is still processing the merge. The pull request updates once it finishes.",
                          comment: "Pull request merge sheet: the host accepted the merge but hadn't finished it yet. The placeholder is the host name, e.g. GitHub.")
        case .mergeQueued:
            return String(localized: "code.merge.error.queued", defaultValue: "\(host.displayName) added the pull request to the merge queue. It merges once the queue reaches it.",
                          comment: "Pull request merge sheet: the host put the pull request in its merge queue instead of merging it now. The placeholder is the host name, e.g. GitHub.")
        default:
            return CodeReviewCopy.message(for: error, host: host)
        }
    }

    // MARK: Read-only sheet

    static func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.merge.readOnly.github", defaultValue: "To merge pull requests, the token needs the Pull requests and Contents permissions with read and write access (classic tokens: the repo scope). Nothing was merged.",
                          comment: "Pull request merge sheet, GitHub: why merging needs a new token. Pull requests, Contents and repo are GitHub's permission and scope names.")
        case .gitlab:
            return String(localized: "code.merge.readOnly.gitlab", defaultValue: "To merge merge requests, the token needs the api scope and the Developer or Maintainer role the branch protection asks for. Nothing was merged.",
                          comment: "Pull request merge sheet, GitLab: why merging needs a new token. api is GitLab's scope name; Developer and Maintainer are GitLab's role names.")
        case .azureDevOps:
            return String(localized: "code.merge.readOnly.azure", defaultValue: "To complete pull requests, the token needs the Code scope with Read & write. Nothing was merged.",
                          comment: "Pull request merge sheet, Azure DevOps: why completing needs a new token. Code and Read & write are Azure DevOps' scope names.")
        }
    }

    /// The permission's own name, as the host writes it (not translated).
    static func writePermission(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "Pull requests + Contents: Read and write"
        case .gitlab:      return "api"
        case .azureDevOps: return "Code: Read & write"
        }
    }
}
