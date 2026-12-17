import Foundation

/// The user-facing strings of Repository Settings (repository home "…" ›
/// Repository Settings) and its sheets, keyed `code.repoSettings.*` like the
/// other Code copy. Host specific where the hosts differ (permissions,
/// names). Host product names (GitHub, Issues, Wiki, Auto-merge…) stay as
/// the hosts spell them.
enum CodeRepositorySettingsCopy {

    // MARK: - Screen

    static let menuTitle = String(localized: "code.repoSettings.menu", defaultValue: "Repository Settings",
                                  comment: "Repository home: the … menu item that opens the repository's settings.")
    static let title = String(localized: "code.repoSettings.title", defaultValue: "Settings",
                              comment: "Repository Settings: the screen's title.")
    static let loadFailed = String(localized: "code.repoSettings.loadFailed", defaultValue: "Couldn't Load the Settings",
                                   comment: "Repository Settings: title shown when the settings couldn't be read.")
    static let tryAgain = String(localized: "code.repoSettings.tryAgain", defaultValue: "Try Again",
                                 comment: "Repository Settings: retries a load or a save that failed.")
    static let saving = String(localized: "code.repoSettings.saving", defaultValue: "Saving…",
                               comment: "Repository Settings: shown on a row while its change is being saved.")
    static let notSaved = String(localized: "code.repoSettings.notSaved", defaultValue: "Didn't save. Value restored.",
                                 comment: "Repository Settings: under a row whose change the host refused; the old value is back.")
    static let saveFailedTitle = String(localized: "code.repoSettings.saveFailed", defaultValue: "Couldn't Save",
                                        comment: "Repository Settings: title of the alert when a change wasn't saved.")
    static let on = String(localized: "code.repoSettings.on", defaultValue: "On",
                           comment: "Repository Settings: a setting's value shown as text (no admin access): on.")
    static let off = String(localized: "code.repoSettings.off", defaultValue: "Off",
                            comment: "Repository Settings: a setting's value shown as text (no admin access): off.")
    static let none = String(localized: "code.repoSettings.none", defaultValue: "None",
                             comment: "Repository Settings: an empty value (no description, no topics).")
    static let save = String(localized: "code.repoSettings.save", defaultValue: "Save",
                             comment: "Repository Settings: saves a sheet's changes.")
    static let cancel = String(localized: "code.repoSettings.cancel", defaultValue: "Cancel",
                               comment: "Repository Settings: closes a sheet without saving.")

    static func saved(_ host: CodeHostKind) -> String {
        let name = host.displayName
        return String(localized: "code.repoSettings.saved", defaultValue: "Saved on \(name)",
                      comment: "Repository Settings: toast after a change was saved. The placeholder is GitHub, GitLab or Azure DevOps.")
    }

    static func openSettingsOnWeb(_ host: CodeHostKind) -> String {
        let name = host.displayName
        return String(localized: "code.repoSettings.openOnWeb", defaultValue: "Open Settings on \(name)",
                      comment: "Repository Settings: opens the repository's settings page in the browser. The placeholder is GitHub, GitLab or Azure DevOps.")
    }

    // MARK: - Sections

    static let general = String(localized: "code.repoSettings.section.general", defaultValue: "General",
                                comment: "Repository Settings: section with name, description, website, topics and default branch.")
    static let features = String(localized: "code.repoSettings.section.features", defaultValue: "Features",
                                 comment: "Repository Settings: section with the repository's features (issues, wiki…).")
    static let pullRequests = String(localized: "code.repoSettings.section.pullRequests", defaultValue: "Pull Requests",
                                     comment: "Repository Settings, GitHub: section with the pull request options.")
    static let mergeRequests = String(localized: "code.repoSettings.section.mergeRequests", defaultValue: "Merge Requests",
                                      comment: "Repository Settings, GitLab: section with the merge request options.")
    static let branchProtection = String(localized: "code.repoSettings.section.branchProtection", defaultValue: "Branch Protection",
                                         comment: "Repository Settings, GitHub: section with the default branch's protection.")
    static let protectedBranches = String(localized: "code.repoSettings.section.protectedBranches", defaultValue: "Protected Branches",
                                          comment: "Repository Settings, GitLab: section listing the protected branches.")
    static let approvals = String(localized: "code.repoSettings.section.approvals", defaultValue: "Approvals",
                                  comment: "Repository Settings, GitLab: section with the merge request approval rules.")
    static let accessAndSecurity = String(localized: "code.repoSettings.section.access", defaultValue: "Access & Security",
                                          comment: "Repository Settings, GitHub: section with forking, sign-off and security toggles.")
    static let branchPolicies = String(localized: "code.repoSettings.section.branchPolicies", defaultValue: "Branch Policies",
                                       comment: "Repository Settings, Azure DevOps: section with the policies of the chosen branch.")
    static let repositorySection = String(localized: "code.repoSettings.section.repository", defaultValue: "Repository",
                                          comment: "Repository Settings, Azure DevOps: section with repository-wide policies.")
    static let dangerZone = String(localized: "code.repoSettings.section.danger", defaultValue: "Danger Zone",
                                   comment: "Repository Settings: section with visibility, archive and disable.")

    // MARK: - General

    static let name = String(localized: "code.repoSettings.name", defaultValue: "Name",
                             comment: "Repository Settings: the repository's name.")
    static let description = String(localized: "code.repoSettings.description", defaultValue: "Description",
                                    comment: "Repository Settings: the repository's description.")
    static let website = String(localized: "code.repoSettings.website", defaultValue: "Website",
                                comment: "Repository Settings, GitHub: the repository's website (homepage).")
    static let topics = String(localized: "code.repoSettings.topics", defaultValue: "Topics",
                               comment: "Repository Settings: the repository's topics.")
    static let defaultBranch = String(localized: "code.repoSettings.defaultBranch", defaultValue: "Default Branch",
                                      comment: "Repository Settings: the repository's default branch.")
    static let template = String(localized: "code.repoSettings.template", defaultValue: "Template Repository",
                                 comment: "Repository Settings, GitHub: toggle that makes the repository a template.")
    static let azureGeneralFooter = String(localized: "code.repoSettings.azure.generalFooter",
                                           defaultValue: "Description, topics and visibility belong to the Azure DevOps project, not to the repository.",
                                           comment: "Repository Settings, Azure DevOps: footer of the General section.")

    // MARK: - GitHub features

    static let issues = "Issues"
    static let projects = "Projects"
    static let wiki = "Wiki"
    static let discussions = "Discussions"
    static let allowForking = String(localized: "code.repoSettings.forking", defaultValue: "Allow Forking",
                                     comment: "Repository Settings, GitHub: toggle that allows forks of the repository.")
    static let webSignoff = String(localized: "code.repoSettings.signoff", defaultValue: "Require Sign-off on Web Commits",
                                   comment: "Repository Settings, GitHub: toggle that requires a sign-off on commits made on the website.")
    static let forkingFooter = String(localized: "code.repoSettings.forkingFooter",
                                      defaultValue: "Allow Forking only applies to private repositories of organizations.",
                                      comment: "Repository Settings, GitHub: footer of the Features section, under Allow Forking.")
    static let mergeMethods = String(localized: "code.repoSettings.mergeMethods", defaultValue: "Merge Methods",
                                     comment: "Repository Settings, GitHub: row that opens the allowed merge methods.")
    static let autoMerge = "Auto-merge"
    static let deleteBranchOnMerge = String(localized: "code.repoSettings.deleteBranchOnMerge", defaultValue: "Delete Branch After Merge",
                                            comment: "Repository Settings, GitHub: toggle that deletes a pull request's branch once merged.")
    static let suggestUpdateBranch = String(localized: "code.repoSettings.suggestUpdate", defaultValue: "Suggest Updating the Branch",
                                            comment: "Repository Settings, GitHub: toggle that suggests updating a pull request's branch.")
    static let rulesets = "Rulesets"
    static let rulesetsFooter = String(localized: "code.repoSettings.rulesetsFooter",
                                       defaultValue: "Rulesets open on GitHub: the app only shows whether they're active.",
                                       comment: "Repository Settings, GitHub: footer of the Branch Protection section.")
    static let dependabotAlerts = String(localized: "code.repoSettings.dependabot", defaultValue: "Dependabot Alerts",
                                         comment: "Repository Settings, GitHub: toggle for Dependabot vulnerability alerts.")
    static let secretScanning = "Secret Scanning"
    static let pushProtection = String(localized: "code.repoSettings.pushProtection", defaultValue: "Push Protection",
                                       comment: "Repository Settings, GitHub: toggle for secret scanning push protection.")
    static let pushProtectionHelp = String(localized: "code.repoSettings.pushProtection.help", defaultValue: "Blocks pushes with secrets",
                                           comment: "Repository Settings, GitHub: subtitle of the Push Protection toggle.")
    static let notProtected = String(localized: "code.repoSettings.notProtected", defaultValue: "Not protected",
                                     comment: "Repository Settings: subtitle of a branch without protection.")

    static func activeCount(_ count: Int) -> String {
        String(localized: "code.repoSettings.activeCount", defaultValue: "\(count) active",
               comment: "Repository Settings, GitHub: number of active rulesets.")
    }

    /// "1 approval · checks · conversations resolved".
    static func protectionSummary(_ protection: GitHubBranchProtection) -> String {
        var parts: [String] = []
        if protection.requirePullRequest {
            let count = protection.requiredApprovals
            parts.append(String(localized: "code.repoSettings.summary.approvals", defaultValue: "\(count) approvals",
                                comment: "Repository Settings, GitHub: protection summary, required approvals."))
        }
        if protection.requireStatusChecks {
            parts.append(String(localized: "code.repoSettings.summary.checks", defaultValue: "checks",
                                comment: "Repository Settings, GitHub: protection summary, status checks are required."))
        }
        if protection.requireConversationResolution {
            parts.append(String(localized: "code.repoSettings.summary.conversations", defaultValue: "conversations resolved",
                                comment: "Repository Settings, GitHub: protection summary, conversations must be resolved."))
        }
        if parts.isEmpty {
            return String(localized: "code.repoSettings.summary.protected", defaultValue: "Protected",
                          comment: "Repository Settings, GitHub: protection summary without the usual rules.")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - GitLab

    static func feature(_ feature: GitLabFeature) -> String {
        switch feature {
        case .issues:            return "Issues"
        case .mergeRequests:     return "Merge Requests"
        case .wiki:              return "Wiki"
        case .builds:            return "CI/CD"
        case .containerRegistry: return "Container Registry"
        case .packageRegistry:
            return String(localized: "code.repoSettings.gitlab.packages", defaultValue: "Packages",
                          comment: "Repository Settings, GitLab: the package registry feature.")
        }
    }

    static func accessLevel(_ level: GitLabAccessLevel) -> String {
        switch level {
        case .enabled:
            return String(localized: "code.repoSettings.gitlab.access.enabled", defaultValue: "Everyone With Access",
                          comment: "Repository Settings, GitLab: a feature's access level, everyone who can see the project.")
        case .private:
            return String(localized: "code.repoSettings.gitlab.access.private", defaultValue: "Only Members",
                          comment: "Repository Settings, GitLab: a feature's access level, project members only.")
        case .disabled:
            return off
        }
    }

    static let featuresFooterGitLab = String(localized: "code.repoSettings.gitlab.featuresFooter",
                                             defaultValue: "On GitLab each feature has three access levels.",
                                             comment: "Repository Settings, GitLab: footer of the Features section.")
    static let mergeMethod = String(localized: "code.repoSettings.gitlab.mergeMethod", defaultValue: "Merge Method",
                                    comment: "Repository Settings, GitLab: picker of the merge method.")
    static let squash = "Squash"

    static func mergeMethodName(_ method: GitLabMergeMethod) -> String {
        switch method {
        case .merge:
            return String(localized: "code.repoSettings.gitlab.merge.merge", defaultValue: "Merge Commit",
                          comment: "Repository Settings, GitLab: merge method, a merge commit.")
        case .rebaseMerge:
            return String(localized: "code.repoSettings.gitlab.merge.semiLinear", defaultValue: "Merge with Semi-linear History",
                          comment: "Repository Settings, GitLab: merge method, merge commit with semi-linear history.")
        case .fastForward:
            return "Fast-forward"
        }
    }

    static func squashName(_ option: GitLabSquashOption) -> String {
        switch option {
        case .never:
            return String(localized: "code.repoSettings.gitlab.squash.never", defaultValue: "Never",
                          comment: "Repository Settings, GitLab: squash option, never squash.")
        case .defaultOff:
            return String(localized: "code.repoSettings.gitlab.squash.allow", defaultValue: "Allow",
                          comment: "Repository Settings, GitLab: squash option, allowed and off by default.")
        case .defaultOn:
            return String(localized: "code.repoSettings.gitlab.squash.encourage", defaultValue: "Encourage",
                          comment: "Repository Settings, GitLab: squash option, allowed and on by default.")
        case .always:
            return String(localized: "code.repoSettings.gitlab.squash.always", defaultValue: "Always",
                          comment: "Repository Settings, GitLab: squash option, always squash.")
        }
    }

    static let pipelineMustSucceed = String(localized: "code.repoSettings.gitlab.pipeline", defaultValue: "Pipelines Must Succeed",
                                            comment: "Repository Settings, GitLab: merge check toggle.")
    static let skippedPipelineSucceeds = String(localized: "code.repoSettings.gitlab.skipped",
                                                defaultValue: "Skipped Pipelines Count as Successful",
                                                comment: "Repository Settings, GitLab: merge check toggle.")
    static let allThreadsResolved = String(localized: "code.repoSettings.gitlab.threads", defaultValue: "All Threads Must Be Resolved",
                                           comment: "Repository Settings, GitLab: merge check toggle.")
    static let removeSourceBranch = String(localized: "code.repoSettings.gitlab.removeSource", defaultValue: "Delete Source Branch by Default",
                                           comment: "Repository Settings, GitLab: toggle that deletes the source branch on merge by default.")
    static let autocloseIssues = String(localized: "code.repoSettings.gitlab.autoclose", defaultValue: "Close Referenced Issues",
                                        comment: "Repository Settings, GitLab: toggle that closes issues a merge request references.")
    static let protectBranch = String(localized: "code.repoSettings.gitlab.protectBranch", defaultValue: "Protect a Branch",
                                      comment: "Repository Settings, GitLab: adds a protected branch.")
    static let approvalRules = String(localized: "code.repoSettings.gitlab.approvalRules", defaultValue: "Approval Rules",
                                      comment: "Repository Settings, GitLab: row with the merge request approval rules.")
    static let approvalsFooter = String(localized: "code.repoSettings.gitlab.approvalsFooter",
                                        defaultValue: "Approval rules only exist on GitLab Premium and Ultimate.",
                                        comment: "Repository Settings, GitLab: footer of the Approvals section on a Free project.")

    static func rulesCount(_ count: Int) -> String {
        String(localized: "code.repoSettings.gitlab.rulesCount", defaultValue: "\(count) rules",
               comment: "Repository Settings, GitLab: number of approval rules.")
    }

    static func branchAccess(_ level: GitLabBranchAccessLevel) -> String {
        switch level {
        case .noOne:
            return String(localized: "code.repoSettings.gitlab.level.noOne", defaultValue: "No One",
                          comment: "Repository Settings, GitLab: who may push or merge, no one.")
        case .developers:
            return String(localized: "code.repoSettings.gitlab.level.developers", defaultValue: "Developers + Maintainers",
                          comment: "Repository Settings, GitLab: who may push or merge, Developer role and above.")
        case .maintainers:
            return "Maintainers"
        case .admins:
            return "Admins"
        }
    }

    static func protectedBranchSummary(_ branch: GitLabProtectedBranch) -> String {
        let push = branchAccess(branch.pushAccess)
        let merge = branchAccess(branch.mergeAccess)
        return String(localized: "code.repoSettings.gitlab.branchSummary", defaultValue: "Push: \(push) · Merge: \(merge)",
                      comment: "Repository Settings, GitLab: a protected branch's subtitle. The placeholders are roles (No One, Maintainers…).")
    }

    static func archiveOwnerOnly(role: String) -> String {
        String(localized: "code.repoSettings.gitlab.archiveOwner", defaultValue: "Archiving needs the Owner role. Your role is \(role).",
               comment: "Repository Settings, GitLab: footer of the Danger Zone when the person isn't Owner. The placeholder is a GitLab role.")
    }

    // MARK: - Azure DevOps

    static let caseEnforcement = String(localized: "code.repoSettings.azure.case", defaultValue: "Enforce Consistent Case",
                                        comment: "Repository Settings, Azure DevOps: policy that blocks pushes whose paths differ only by case.")
    static let maximumFileSize = String(localized: "code.repoSettings.azure.fileSize", defaultValue: "Maximum File Size",
                                        comment: "Repository Settings, Azure DevOps: the maximum file size policy.")
    static let noLimit = String(localized: "code.repoSettings.azure.noLimit", defaultValue: "No limit",
                                comment: "Repository Settings, Azure DevOps: no maximum file size.")
    static let branchPoliciesFooter = String(localized: "code.repoSettings.azure.policiesFooter",
                                             defaultValue: "Each policy applies to the branch chosen above. Required reviewers and status checks stay in Azure DevOps.",
                                             comment: "Repository Settings, Azure DevOps: footer of the Branch Policies section.")

    static func policyCount(_ count: Int) -> String {
        String(localized: "code.repoSettings.azure.policyCount", defaultValue: "\(count) policies",
               comment: "Repository Settings, Azure DevOps: number of policies on a branch.")
    }

    // MARK: - Danger zone

    static let visibility = String(localized: "code.repoSettings.visibility", defaultValue: "Visibility",
                                   comment: "Repository Settings: who can see the repository.")

    static func visibilityName(_ visibility: CodeRepositoryVisibility) -> String {
        switch visibility {
        case .public:
            return String(localized: "code.repoSettings.visibility.public", defaultValue: "Public",
                          comment: "Repository Settings: visibility, anyone on the internet.")
        case .private:
            return String(localized: "code.repoSettings.visibility.private", defaultValue: "Private",
                          comment: "Repository Settings: visibility, only people with access.")
        case .internal:
            return String(localized: "code.repoSettings.visibility.internal", defaultValue: "Internal",
                          comment: "Repository Settings: visibility, every signed-in member of the organization or instance.")
        }
    }

    static func archive(_ host: CodeHostKind, isArchived: Bool) -> String {
        switch (host, isArchived) {
        case (.azureDevOps, false):
            return String(localized: "code.repoSettings.disable", defaultValue: "Disable Repository",
                          comment: "Repository Settings, Azure DevOps: disables the repository.")
        case (.azureDevOps, true):
            return String(localized: "code.repoSettings.enable", defaultValue: "Enable Repository",
                          comment: "Repository Settings, Azure DevOps: enables a disabled repository.")
        case (.gitlab, false):
            return String(localized: "code.repoSettings.archiveProject", defaultValue: "Archive Project",
                          comment: "Repository Settings, GitLab: archives the project.")
        case (.gitlab, true):
            return String(localized: "code.repoSettings.unarchiveProject", defaultValue: "Unarchive Project",
                          comment: "Repository Settings, GitLab: unarchives the project.")
        case (.github, false):
            return String(localized: "code.repoSettings.archive", defaultValue: "Archive Repository",
                          comment: "Repository Settings, GitHub: archives the repository.")
        case (.github, true):
            return String(localized: "code.repoSettings.unarchive", defaultValue: "Unarchive Repository",
                          comment: "Repository Settings, GitHub: unarchives the repository.")
        }
    }

    static func dangerFooter(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.repoSettings.dangerFooter.github",
                          defaultValue: "Transferring and deleting the repository stay on the GitHub website.",
                          comment: "Repository Settings, GitHub: footer of the Danger Zone.")
        case .gitlab:
            return String(localized: "code.repoSettings.dangerFooter.gitlab",
                          defaultValue: "Transferring and deleting the project stay on the GitLab website.",
                          comment: "Repository Settings, GitLab: footer of the Danger Zone.")
        case .azureDevOps:
            return String(localized: "code.repoSettings.dangerFooter.azure",
                          defaultValue: "A disabled repository can't be read or pushed to until it's enabled again. Permissions and deletion stay in Azure DevOps.",
                          comment: "Repository Settings, Azure DevOps: footer of the Danger Zone.")
        }
    }

    static let archivedFooter = String(localized: "code.repoSettings.archivedFooter",
                                       defaultValue: "This repository is archived: its settings are read-only until it's unarchived.",
                                       comment: "Repository Settings: shown while the repository is archived or disabled.")

    static func archiveConfirmTitle(_ host: CodeHostKind, isArchived: Bool) -> String {
        archive(host, isArchived: isArchived) + "?"
    }

    static func archiveConfirmMessage(_ host: CodeHostKind, isArchived: Bool) -> String {
        if isArchived {
            return String(localized: "code.repoSettings.unarchiveMessage", defaultValue: "It can be changed and pushed to again.",
                          comment: "Repository Settings: confirmation message before unarchiving or enabling a repository.")
        }
        if host == .azureDevOps {
            return String(localized: "code.repoSettings.disableMessage",
                          defaultValue: "Nobody can read or push to it, and its pipelines stop, until it's enabled again.",
                          comment: "Repository Settings, Azure DevOps: confirmation message before disabling a repository.")
        }
        return String(localized: "code.repoSettings.archiveMessage",
                      defaultValue: "It becomes read-only: no pushes, issues, pull requests or setting changes until it's unarchived.",
                      comment: "Repository Settings: confirmation message before archiving a repository.")
    }

    // MARK: - States

    static let readOnlyTitle = String(localized: "code.repoSettings.readOnly.title", defaultValue: "This Token Only Reads",
                                      comment: "Repository Settings: title of the banner when the token can't change settings.")
    static let updateToken = String(localized: "code.repoSettings.updateToken", defaultValue: "Update Token",
                                    comment: "Repository Settings: opens the account's token update, from the read-only banner.")

    static func readOnlyMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.repoSettings.readOnly.github",
                          defaultValue: "To change settings, the token needs Administration: Read and write on this repository. You can still see the current values.",
                          comment: "Repository Settings, GitHub: why the token can't change settings. Administration is GitHub's permission name.")
        case .gitlab:
            return String(localized: "code.repoSettings.readOnly.gitlab",
                          defaultValue: "To change settings, the token needs the api scope. You can still see the current values.",
                          comment: "Repository Settings, GitLab: why the token can't change settings. api is GitLab's scope name.")
        case .azureDevOps:
            return String(localized: "code.repoSettings.readOnly.azure",
                          defaultValue: "To change settings, the token needs Code (Read, write, & manage) and the Edit policies permission. You can still see the current values.",
                          comment: "Repository Settings, Azure DevOps: why the token can't change settings. Code and Edit policies are Azure DevOps' names.")
        }
    }

    /// The permission's own name on `host` (the read-only sheet).
    static func writePermission(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "Administration: Read and write"
        case .gitlab:      return "api · Maintainer"
        case .azureDevOps: return "Code: Read, write, & manage · Edit policies"
        }
    }

    static let notAdminTitle = String(localized: "code.repoSettings.notAdmin.title", defaultValue: "Only Admins Change These Settings",
                                      comment: "Repository Settings: title of the banner when the person's role can't change settings.")
    static let askForAccess = String(localized: "code.repoSettings.askForAccess", defaultValue: "Ask for Access",
                                     comment: "Repository Settings: opens the repository on the web to ask an admin for access.")

    static func notAdminMessage(role: String?) -> String {
        if let role {
            return String(localized: "code.repoSettings.notAdmin.role",
                          defaultValue: "Your role in this repository is \(role). Ask an admin to change a setting or to give you admin access.",
                          comment: "Repository Settings: banner when the person isn't admin. The placeholder is the host's role name (Write, Developer…).")
        }
        return String(localized: "code.repoSettings.notAdmin.message",
                      defaultValue: "Your role in this repository can't change its settings. Ask an admin to change a setting or to give you admin access.",
                      comment: "Repository Settings: banner when the person isn't admin and the role is unknown.")
    }

    static let notAdminPartialTitle = String(localized: "code.repoSettings.notAdmin.partialTitle",
                                             defaultValue: "Some Settings Need More Access",
                                             comment: "Repository Settings: title of the banner when the person can change some settings but not all.")

    /// The banner when some permissions are missing: what they can't do.
    static func notAdminPartialMessage(_ denied: Set<CodeRepositorySettingsPermission>) -> String {
        let actions = CodeRepositorySettingsPermission.allCases.filter(denied.contains).map(permissionAction)
        let list = actions.formatted(.list(type: .and))
        return String(localized: "code.repoSettings.notAdmin.partial",
                      defaultValue: "Your permissions in this repository don't let you \(list). Ask an admin for access.",
                      comment: "Repository Settings: banner when some permissions are missing. The placeholder lists what the person can't do (rename the repository, edit policies…).")
    }

    /// What a permission lets the person do, inside a sentence.
    static func permissionAction(_ permission: CodeRepositorySettingsPermission) -> String {
        switch permission {
        case .rename:
            return String(localized: "code.repoSettings.permission.rename", defaultValue: "rename the repository",
                          comment: "Repository Settings: a missing permission, inside 'Your permissions … don't let you %@'.")
        case .editPolicies:
            return String(localized: "code.repoSettings.permission.editPolicies", defaultValue: "edit policies and the default branch",
                          comment: "Repository Settings, Azure DevOps: a missing permission, inside 'Your permissions … don't let you %@'.")
        case .disable:
            return String(localized: "code.repoSettings.permission.disable", defaultValue: "disable the repository",
                          comment: "Repository Settings, Azure DevOps: a missing permission, inside 'Your permissions … don't let you %@'.")
        }
    }

    static let planNeededTitle = String(localized: "code.repoSettings.plan.title", defaultValue: "Needs a Paid GitHub Plan",
                                        comment: "Repository Settings, GitHub: title of the notice when branch protection needs a paid plan.")
    static let planNeededMessage = String(localized: "code.repoSettings.plan.message",
                                          defaultValue: "Branch protection and rulesets on a private repository need GitHub Pro, Team or Enterprise. You can also make the repository public. The other settings still work.",
                                          comment: "Repository Settings, GitHub: notice when branch protection needs a paid plan. Pro, Team and Enterprise are GitHub plan names: keep them.")

    // MARK: - Sheets: text, topics, default branch

    static let websitePlaceholder = String(localized: "code.repoSettings.website.placeholder", defaultValue: "example.com",
                                           comment: "Repository Settings, GitHub: placeholder of the Website field.")

    /// The text sheet's footer: the field's rule, in red when the text breaks it.
    static func textFooter(_ field: CodeRepositorySettingsTextField, host: CodeHostKind, isInvalid: Bool) -> String? {
        switch field {
        case .name:
            if isInvalid {
                return String(localized: "code.repoSettings.name.invalid", defaultValue: "A name can't be empty or contain spaces.",
                              comment: "Repository Settings: the name typed can't be saved.")
            }
            if host == .github {
                return String(localized: "code.repoSettings.name.footer.github",
                              defaultValue: "GitHub redirects the old address to the new one. Update your local clones' remote.",
                              comment: "Repository Settings, GitHub: footer of the Name sheet.")
            }
            return String(localized: "code.repoSettings.name.footer",
                          defaultValue: "Only the name changes: the repository's address stays the same.",
                          comment: "Repository Settings, GitLab and Azure DevOps: footer of the Name sheet.")
        case .description:
            return nil
        case .homepage:
            guard isInvalid else { return nil }
            return String(localized: "code.repoSettings.website.invalid", defaultValue: "Type a web address, like example.com.",
                          comment: "Repository Settings, GitHub: the website typed isn't a web address.")
        }
    }

    static let addTopic = String(localized: "code.repoSettings.addTopic", defaultValue: "Add a Topic",
                                 comment: "Repository Settings: placeholder and button that add a topic.")
    static let noTopics = String(localized: "code.repoSettings.noTopics", defaultValue: "No topics",
                                 comment: "Repository Settings: the topics sheet without topics.")

    static func topicsFooter(_ host: CodeHostKind) -> String {
        if host == .github {
            return String(localized: "code.repoSettings.topicsFooter.github",
                          defaultValue: "Lowercase letters, numbers and hyphens, up to 50 characters. Up to 20 topics.",
                          comment: "Repository Settings, GitHub: the rules of a topic.")
        }
        return String(localized: "code.repoSettings.topicsFooter", defaultValue: "Swipe a topic to remove it.",
                      comment: "Repository Settings, GitLab: footer of the topics field.")
    }

    /// "ios, swiftui +3", or "None".
    static func topicsSummary(_ topics: [String]) -> String {
        guard !topics.isEmpty else { return none }
        let shown = topics.prefix(2).joined(separator: ", ")
        guard topics.count > 2 else { return shown }
        let more = topics.count - 2
        return String(localized: "code.repoSettings.topicsSummary", defaultValue: "\(shown) +\(more)",
                      comment: "Repository Settings: the first topics and how many more. Arguments: topics separated by commas, a count.")
    }

    static let noBranches = String(localized: "code.repoSettings.noBranches", defaultValue: "No branches",
                                   comment: "Repository Settings: the default branch sheet without branches.")
    static let pickBranch = String(localized: "code.repoSettings.pickBranch", defaultValue: "Choose a branch.",
                                   comment: "Repository Settings: the default branch sheet saved without a branch.")
    static let defaultBranchFooter = String(localized: "code.repoSettings.defaultBranchFooter",
                                            defaultValue: "New pull requests and clones start from the default branch.",
                                            comment: "Repository Settings: footer of the default branch sheet.")
    static let branch = String(localized: "code.repoSettings.branch", defaultValue: "Branch",
                               comment: "Repository Settings, Azure DevOps: the branch whose policies are shown.")

    // MARK: - Merge guards

    static let atLeastOneMethod = String(localized: "code.repoSettings.atLeastOneMethod", defaultValue: "At least one method must stay on.",
                                         comment: "Repository Settings, GitHub: the last allowed merge method can't be turned off.")
    static let atLeastOneMergeType = String(localized: "code.repoSettings.atLeastOneMergeType", defaultValue: "At least one merge type must stay on.",
                                            comment: "Repository Settings, Azure DevOps: the last allowed merge type can't be turned off.")

    // MARK: - GitLab approvals

    static let premium = "Premium"

    // MARK: - Azure DevOps policies

    static let minimumReviewers = String(localized: "code.repoSettings.azure.minReviewers", defaultValue: "Minimum Number of Reviewers",
                                         comment: "Repository Settings, Azure DevOps: policy that requires reviewers.")
    static let reviewers = String(localized: "code.repoSettings.azure.reviewers", defaultValue: "Reviewers",
                                  comment: "Repository Settings, Azure DevOps: how many reviewers are required.")
    static let creatorVoteCounts = String(localized: "code.repoSettings.azure.creatorVote",
                                          defaultValue: "Authors Can Approve Their Own Changes",
                                          comment: "Repository Settings, Azure DevOps: the pull request's author's vote counts.")
    static let resetOnSourcePush = String(localized: "code.repoSettings.azure.resetOnPush", defaultValue: "Reset Votes on New Pushes",
                                          comment: "Repository Settings, Azure DevOps: votes are reset when the branch changes.")
    static let linkedWorkItems = String(localized: "code.repoSettings.azure.workItems", defaultValue: "Require Linked Work Items",
                                        comment: "Repository Settings, Azure DevOps: policy that requires linked work items.")
    static let commentResolution = String(localized: "code.repoSettings.azure.comments", defaultValue: "Require Comment Resolution",
                                          comment: "Repository Settings, Azure DevOps: policy that requires resolved comments.")
    static let buildValidation = String(localized: "code.repoSettings.azure.build", defaultValue: "Build Validation",
                                        comment: "Repository Settings, Azure DevOps: a build validation policy without a name.")

    /// "Required · expires in 12 h", "Optional · never expires".
    static func buildSummary(_ build: AzureBuildPolicy) -> String {
        let kind = build.isBlocking
            ? String(localized: "code.repoSettings.azure.required", defaultValue: "Required",
                     comment: "Repository Settings, Azure DevOps: a build validation that blocks completion.")
            : String(localized: "code.repoSettings.azure.optional", defaultValue: "Optional",
                     comment: "Repository Settings, Azure DevOps: a build validation that doesn't block completion.")
        guard let minutes = build.validDuration else { return kind }
        let expiry: String
        if minutes <= 0 {
            expiry = String(localized: "code.repoSettings.azure.neverExpires", defaultValue: "never expires",
                            comment: "Repository Settings, Azure DevOps: a build result that stays valid.")
        } else {
            let duration = Duration.seconds(minutes * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
            expiry = String(localized: "code.repoSettings.azure.expires", defaultValue: "expires in \(duration)",
                            comment: "Repository Settings, Azure DevOps: how long a build result stays valid. The placeholder is a duration (12h).")
        }
        return [kind, expiry].joined(separator: " · ")
    }

    /// "10 MB", or "No limit".
    static func fileSize(_ bytes: Int?) -> String {
        guard let bytes, bytes > 0 else { return noLimit }
        return Int64(bytes).formatted(.byteCount(style: .file))
    }

    // MARK: - Sheets: merge methods (GitHub)

    static let change = String(localized: "code.repoSettings.change", defaultValue: "Change",
                               comment: "Repository Settings: confirms the visibility change.")
    static let allowSection = String(localized: "code.repoSettings.merge.allow", defaultValue: "Allow",
                                     comment: "Repository Settings, GitHub: header of the allowed merge methods.")
    static let squashTitleSection = String(localized: "code.repoSettings.merge.squashTitle", defaultValue: "Squash Commit Title",
                                           comment: "Repository Settings, GitHub: header of the squash commit's default title.")
    static let squashMessageSection = String(localized: "code.repoSettings.merge.squashMessage", defaultValue: "Squash Commit Message",
                                             comment: "Repository Settings, GitHub: header of the squash commit's default message.")
    static let mergeTitleSection = String(localized: "code.repoSettings.merge.mergeTitle", defaultValue: "Merge Commit Title",
                                          comment: "Repository Settings, GitHub: header of the merge commit's default title.")
    static let mergeMessageSection = String(localized: "code.repoSettings.merge.mergeMessage", defaultValue: "Merge Commit Message",
                                            comment: "Repository Settings, GitHub: header of the merge commit's default message.")
    static let pullRequestTitle = String(localized: "code.repoSettings.merge.prTitle", defaultValue: "Pull Request Title",
                                         comment: "Repository Settings, GitHub: a commit's default title is the pull request's title.")
    static let commitOrPullRequestTitle = String(localized: "code.repoSettings.merge.commitOrPrTitle",
                                                 defaultValue: "Commit or Pull Request Title",
                                                 comment: "Repository Settings, GitHub: the squash commit's default title option.")
    static let commitOrPullRequestTitleHelp = String(localized: "code.repoSettings.merge.commitOrPrTitle.help",
                                                     defaultValue: "The commit's when the pull request has only one",
                                                     comment: "Repository Settings, GitHub: subtitle of Commit or Pull Request Title.")
    static let pullRequestDescription = String(localized: "code.repoSettings.merge.prBody", defaultValue: "Pull Request Description",
                                               comment: "Repository Settings, GitHub: a commit's default message is the pull request's description.")
    static let commitMessages = String(localized: "code.repoSettings.merge.commitMessages", defaultValue: "Commit Messages",
                                       comment: "Repository Settings, GitHub: the squash commit's message lists the commits' messages.")
    static let blank = String(localized: "code.repoSettings.merge.blank", defaultValue: "Blank",
                              comment: "Repository Settings, GitHub: a commit's default message is empty.")
    static let defaultMergeMessage = String(localized: "code.repoSettings.merge.defaultMessage", defaultValue: "Default Merge Message",
                                            comment: "Repository Settings, GitHub: the merge commit's default title option.")
    static let defaultMergeMessageHelp = "Merge pull request #123 from…"

    static func methodName(_ method: GitHubMergeMethodKind) -> String {
        switch method {
        case .mergeCommit:
            return String(localized: "code.repoSettings.merge.method.merge", defaultValue: "Merge Commit",
                          comment: "Repository Settings, GitHub: the merge commit method.")
        case .squash:
            return String(localized: "code.repoSettings.merge.method.squash", defaultValue: "Squash Merge",
                          comment: "Repository Settings, GitHub: the squash merge method.")
        case .rebase:
            return String(localized: "code.repoSettings.merge.method.rebase", defaultValue: "Rebase Merge",
                          comment: "Repository Settings, GitHub: the rebase merge method.")
        }
    }

    static func methodHelp(_ method: GitHubMergeMethodKind) -> String {
        switch method {
        case .mergeCommit:
            return String(localized: "code.repoSettings.merge.method.merge.help", defaultValue: "Keeps every commit and adds a merge commit",
                          comment: "Repository Settings, GitHub: subtitle of the merge commit method.")
        case .squash:
            return String(localized: "code.repoSettings.merge.method.squash.help", defaultValue: "Combines everything into one commit",
                          comment: "Repository Settings, GitHub: subtitle of the squash merge method.")
        case .rebase:
            return String(localized: "code.repoSettings.merge.method.rebase.help", defaultValue: "Replays the commits onto the base",
                          comment: "Repository Settings, GitHub: subtitle of the rebase merge method.")
        }
    }

    /// "Squash, Rebase".
    static func methodsSummary(_ options: GitHubMergeOptions) -> String {
        options.allowedMethods.map { method -> String in
            switch method {
            case .mergeCommit: return "Merge"
            case .squash:      return "Squash"
            case .rebase:      return "Rebase"
            }
        }.joined(separator: ", ")
    }

    // MARK: - Sheets: branch protection

    static func protectTitle(_ branch: String) -> String {
        String(localized: "code.repoSettings.protect.title", defaultValue: "Protect \(branch)",
               comment: "Repository Settings: title of a branch's protection sheet. The placeholder is the branch's name.")
    }

    static let cantSaveRules = String(localized: "code.repoSettings.protect.cantSave", defaultValue: "Check the branch's name and rules.",
                                      comment: "Repository Settings: the protection sheet can't be saved as it is.")
    static let pullRequestSection = String(localized: "code.repoSettings.protect.prSection", defaultValue: "Pull Request",
                                           comment: "Repository Settings, GitHub: protection sheet section about pull requests.")
    static let requirePullRequest = String(localized: "code.repoSettings.protect.requirePR", defaultValue: "Require a Pull Request",
                                           comment: "Repository Settings, GitHub: protection rule.")

    static func requirePullRequestHelp(_ branch: String) -> String {
        String(localized: "code.repoSettings.protect.requirePR.help", defaultValue: "Nobody pushes straight to \(branch)",
               comment: "Repository Settings, GitHub: subtitle of Require a Pull Request. The placeholder is the branch's name.")
    }

    static let requiredApprovals = String(localized: "code.repoSettings.protect.approvals", defaultValue: "Required Approvals",
                                          comment: "Repository Settings, GitHub: how many approvals a pull request needs (0 to 6).")
    static let dismissStaleReviews = String(localized: "code.repoSettings.protect.dismissStale", defaultValue: "Dismiss Approvals on New Pushes",
                                            comment: "Repository Settings, GitHub: protection rule.")
    static let requireCodeOwners = String(localized: "code.repoSettings.protect.codeOwners", defaultValue: "Require Code Owner Review",
                                          comment: "Repository Settings, GitHub: protection rule.")
    static let checksSection = String(localized: "code.repoSettings.protect.checksSection", defaultValue: "Checks",
                                      comment: "Repository Settings, GitHub: protection sheet section about status checks.")
    static let requireStatusChecks = String(localized: "code.repoSettings.protect.checks", defaultValue: "Require Status Checks",
                                            comment: "Repository Settings, GitHub: protection rule.")
    static let requireUpToDate = String(localized: "code.repoSettings.protect.upToDate", defaultValue: "Branch Up to Date Before Merging",
                                        comment: "Repository Settings, GitHub: protection rule (strict status checks).")
    static let addCheck = String(localized: "code.repoSettings.protect.addCheck", defaultValue: "Add a Required Check",
                                 comment: "Repository Settings, GitHub: placeholder and button that add a required status check.")
    static let checksFooter = String(localized: "code.repoSettings.protect.checksFooter",
                                     defaultValue: "Type a check's name as it appears on pull requests. Swipe one to remove it.",
                                     comment: "Repository Settings, GitHub: footer of the required checks.")
    static let rulesSection = String(localized: "code.repoSettings.protect.rulesSection", defaultValue: "Rules",
                                     comment: "Repository Settings, GitHub: protection sheet section with the other rules.")
    static let requireConversations = String(localized: "code.repoSettings.protect.conversations", defaultValue: "Require Resolved Conversations",
                                             comment: "Repository Settings, GitHub: protection rule.")
    static let requireLinearHistory = String(localized: "code.repoSettings.protect.linear", defaultValue: "Require Linear History",
                                             comment: "Repository Settings, GitHub: protection rule.")
    static let allowForcePushes = String(localized: "code.repoSettings.protect.forcePushes", defaultValue: "Allow Force Pushes",
                                         comment: "Repository Settings, GitHub: protection rule.")
    static let allowDeletions = String(localized: "code.repoSettings.protect.deletions", defaultValue: "Allow Deleting the Branch",
                                       comment: "Repository Settings, GitHub: protection rule.")
    static let enforceAdmins = String(localized: "code.repoSettings.protect.admins", defaultValue: "Apply to Admins Too",
                                      comment: "Repository Settings, GitHub: protection rule.")
    static let protectionFooter = String(localized: "code.repoSettings.protect.footer",
                                         defaultValue: "Save sends every rule at once. On the Free plan, GitHub doesn't protect branches of private repositories.",
                                         comment: "Repository Settings, GitHub: footer of the protection sheet.")
    static let branchOrWildcard = String(localized: "code.repoSettings.protect.nameField", defaultValue: "Branch or wildcard (release/*)",
                                         comment: "Repository Settings, GitLab: placeholder of a new protected branch's name.")
    static let wildcardFooter = String(localized: "code.repoSettings.protect.wildcardFooter",
                                       defaultValue: "A wildcard like release/* protects every branch it matches.",
                                       comment: "Repository Settings, GitLab: footer of a new protected branch's name.")
    static let alreadyProtected = String(localized: "code.repoSettings.protect.already", defaultValue: "This branch is already protected.",
                                         comment: "Repository Settings, GitLab: the name typed is already a protected branch.")
    static let allowedToMerge = String(localized: "code.repoSettings.protect.allowedMerge", defaultValue: "Allowed to Merge",
                                       comment: "Repository Settings, GitLab: who may merge into a protected branch.")
    static let allowedToPush = String(localized: "code.repoSettings.protect.allowedPush", defaultValue: "Allowed to Push and Merge",
                                      comment: "Repository Settings, GitLab: who may push to a protected branch.")
    static let allowForcePush = String(localized: "code.repoSettings.protect.forcePush", defaultValue: "Allow Force Push",
                                       comment: "Repository Settings, GitLab: protected branch option.")
    static let gitLabProtectionFooter = String(localized: "code.repoSettings.protect.gitlabFooter",
                                               defaultValue: "Saving replaces the branch's protection on GitLab.",
                                               comment: "Repository Settings, GitLab: footer of the protected branch sheet.")
    static let removeProtectionMessage = String(localized: "code.repoSettings.protect.removeMessage",
                                                defaultValue: "Anyone who can push will push and force push to it.",
                                                comment: "Repository Settings: confirmation message before removing a branch's protection.")

    static func removeProtection(_ host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.repoSettings.protect.unprotect", defaultValue: "Unprotect",
                          comment: "Repository Settings, GitLab: removes a protected branch.")
        }
        return String(localized: "code.repoSettings.protect.remove", defaultValue: "Remove Protection",
                      comment: "Repository Settings, GitHub: removes a branch's protection.")
    }

    static func removeProtectionTitle(_ branch: String) -> String {
        String(localized: "code.repoSettings.protect.removeTitle", defaultValue: "Remove the protection of \(branch)?",
               comment: "Repository Settings: confirmation title. The placeholder is the branch's name.")
    }

    // MARK: - Sheets: Azure DevOps merge types

    static let mergeStrategy = String(localized: "code.repoSettings.azure.mergeStrategy", defaultValue: "Merge Strategy",
                                      comment: "Repository Settings, Azure DevOps: the merge types policy.")
    static let limitMergeTypes = String(localized: "code.repoSettings.azure.limitMergeTypes", defaultValue: "Limit Merge Types",
                                        comment: "Repository Settings, Azure DevOps: turns the merge types policy on.")

    static func limitMergeTypesFooter(_ branch: String) -> String {
        String(localized: "code.repoSettings.azure.limitFooter", defaultValue: "Pull requests into \(branch) can only complete with the types left on.",
               comment: "Repository Settings, Azure DevOps: footer of Limit Merge Types. The placeholder is the branch's name.")
    }

    static func mergeTypeName(_ type: AzureMergeType) -> String {
        switch type {
        case .noFastForward:
            return String(localized: "code.repoSettings.azure.type.merge", defaultValue: "Basic Merge (No Fast-forward)",
                          comment: "Repository Settings, Azure DevOps: merge type.")
        case .squash:
            return String(localized: "code.repoSettings.azure.type.squash", defaultValue: "Squash Merge",
                          comment: "Repository Settings, Azure DevOps: merge type.")
        case .rebase:
            return String(localized: "code.repoSettings.azure.type.rebase", defaultValue: "Rebase and Fast-forward",
                          comment: "Repository Settings, Azure DevOps: merge type.")
        case .rebaseMerge:
            return String(localized: "code.repoSettings.azure.type.semiLinear", defaultValue: "Semi-linear Merge",
                          comment: "Repository Settings, Azure DevOps: merge type (rebase with merge commit).")
        }
    }

    static func mergeTypeHelp(_ type: AzureMergeType) -> String {
        switch type {
        case .noFastForward:
            return String(localized: "code.repoSettings.azure.type.merge.help", defaultValue: "Keeps the history as it happened",
                          comment: "Repository Settings, Azure DevOps: subtitle of a merge type.")
        case .squash:
            return String(localized: "code.repoSettings.azure.type.squash.help", defaultValue: "One commit on the target branch",
                          comment: "Repository Settings, Azure DevOps: subtitle of a merge type.")
        case .rebase:
            return String(localized: "code.repoSettings.azure.type.rebase.help", defaultValue: "A linear history without a merge commit",
                          comment: "Repository Settings, Azure DevOps: subtitle of a merge type.")
        case .rebaseMerge:
            return String(localized: "code.repoSettings.azure.type.semiLinear.help", defaultValue: "Rebased commits and a merge commit",
                          comment: "Repository Settings, Azure DevOps: subtitle of a merge type.")
        }
    }

    /// "Squash, Rebase", or "Off" when the types aren't limited.
    static func mergeTypesSummary(_ policies: AzureBranchPolicies) -> String {
        guard policies.limitMergeTypes else { return off }
        return policies.allowedMergeTypes.map { type -> String in
            switch type {
            case .noFastForward: return "Merge"
            case .squash:        return "Squash"
            case .rebase:        return "Rebase"
            case .rebaseMerge:   return "Semi-linear"
            }
        }.joined(separator: ", ")
    }

    // MARK: - Sheets: visibility

    static let whoCanSee = String(localized: "code.repoSettings.visibility.who", defaultValue: "Who Can See It",
                                  comment: "Repository Settings: header of the visibility choices.")

    static func visibilityHelp(_ visibility: CodeRepositoryVisibility, host: CodeHostKind) -> String {
        switch visibility {
        case .public:
            return String(localized: "code.repoSettings.visibility.public.help", defaultValue: "Anyone on the internet",
                          comment: "Repository Settings: subtitle of the Public visibility.")
        case .private:
            return String(localized: "code.repoSettings.visibility.private.help", defaultValue: "Only you and people with access",
                          comment: "Repository Settings: subtitle of the Private visibility.")
        case .internal:
            if host == .gitlab {
                return String(localized: "code.repoSettings.visibility.internal.gitlab", defaultValue: "Anyone signed in to this GitLab",
                              comment: "Repository Settings, GitLab: subtitle of the Internal visibility.")
            }
            return String(localized: "code.repoSettings.visibility.internal.help", defaultValue: "Members of the enterprise",
                          comment: "Repository Settings, GitHub: subtitle of the Internal visibility.")
        }
    }

    static func makeVisibilityTitle(_ visibility: CodeRepositoryVisibility) -> String {
        switch visibility {
        case .public:
            return String(localized: "code.repoSettings.visibility.makePublic", defaultValue: "Make Public?",
                          comment: "Repository Settings: warning title before making a repository public.")
        case .private:
            return String(localized: "code.repoSettings.visibility.makePrivate", defaultValue: "Make Private?",
                          comment: "Repository Settings: warning title before making a repository private.")
        case .internal:
            return String(localized: "code.repoSettings.visibility.makeInternal", defaultValue: "Make Internal?",
                          comment: "Repository Settings: warning title before making a repository internal.")
        }
    }

    static func visibilityWarning(_ visibility: CodeRepositoryVisibility, host: CodeHostKind) -> String {
        switch (visibility, host) {
        case (.private, .github):
            return String(localized: "code.repoSettings.visibility.warnPrivate.github",
                          defaultValue: "Stars and watchers from outside go away, public forks are detached and GitHub Pages may go offline.",
                          comment: "Repository Settings, GitHub: what making a repository private changes.")
        case (.private, _):
            return String(localized: "code.repoSettings.visibility.warnPrivate",
                          defaultValue: "Only members keep access to the code, issues and merge requests.",
                          comment: "Repository Settings, GitLab: what making a project private changes.")
        case (.public, _):
            return String(localized: "code.repoSettings.visibility.warnPublic",
                          defaultValue: "Anyone can see the code and its whole history, including anything committed by mistake.",
                          comment: "Repository Settings: what making a repository public changes.")
        case (.internal, _):
            return String(localized: "code.repoSettings.visibility.warnInternal",
                          defaultValue: "Everyone signed in can see the code; people outside lose access.",
                          comment: "Repository Settings: what making a repository internal changes.")
        }
    }

    static func typeNameToConfirm(_ name: String) -> String {
        String(localized: "code.repoSettings.visibility.confirm", defaultValue: "Type \(name) to confirm.",
               comment: "Repository Settings: footer of the confirmation field. The placeholder is the repository's name.")
    }

    // MARK: - Errors

    static func errorMessage(_ error: Error, host: CodeHostKind) -> String {
        let name = host.displayName
        switch error {
        case CodeRepositorySettingsError.rejected(let message?):
            return String(localized: "code.repoSettings.error.rejectedMessage", defaultValue: "\(name) refused the change: \(message)",
                          comment: "Repository Settings: the host refused a change. Arguments: GitHub, GitLab or Azure DevOps; the host's reason.")
        case CodeRepositorySettingsError.rejected(nil), CodeHostError.actionRejected:
            return String(localized: "code.repoSettings.error.rejected", defaultValue: "\(name) refused the change.",
                          comment: "Repository Settings: the host refused a change. The placeholder is GitHub, GitLab or Azure DevOps.")
        case CodeRepositorySettingsError.notApplied:
            return String(localized: "code.repoSettings.error.notApplied",
                          defaultValue: "\(name) kept the old value. This setting may not apply to this repository.",
                          comment: "Repository Settings: the host answered but ignored the change. The placeholder is GitHub, GitLab or Azure DevOps.")
        case CodeRepositorySettingsError.planRequired:
            return String(localized: "code.repoSettings.error.plan",
                          defaultValue: "Protecting branches of a private repository needs GitHub Pro, Team or Enterprise.",
                          comment: "Repository Settings, GitHub: branch protection isn't available on the Free plan for private repositories.")
        case CodeRepositorySettingsError.notAdmin:
            return String(localized: "code.repoSettings.error.notAdmin", defaultValue: "Your role can't change this setting.",
                          comment: "Repository Settings: the person's role can't change a setting.")
        default:
            return CodeHostError.from(error).message(host: host)
        }
    }
}
