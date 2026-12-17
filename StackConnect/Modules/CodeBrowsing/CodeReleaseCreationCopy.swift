import Foundation

/// The user-facing strings of tag and release creation: the New Tag sheet
/// (Code › Tags "+") and the New Release wizard (Code › Releases "+"), keyed
/// `code.newTag.*` / `code.newRelease.*` like the other Code copy. Host
/// specific where the hosts differ (permissions, rules, options).
enum CodeReleaseCreationCopy {

    // MARK: - Shared

    static let updateToken = String(localized: "code.newTag.updateToken", defaultValue: "Update Token",
                                    comment: "New Tag / New Release: opens the account's token update, from the read-only banner.")
    static let readOnlyTitle = String(localized: "code.newTag.readOnly.title", defaultValue: "This Token Only Reads",
                                      comment: "New Tag / New Release: title of the banner shown when the token can't create tags or releases.")

    /// The banner's text: what the token needs to create tags on `host`.
    static func readOnlyTags(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.newTag.readOnly.github",
                          defaultValue: "To create tags, the token needs Contents: Read and write (fine-grained) or the repo scope (classic).",
                          comment: "New Tag, GitHub: why the token can't create tags. Contents and repo are GitHub's permission and scope names.")
        case .gitlab:
            return String(localized: "code.newTag.readOnly.gitlab",
                          defaultValue: "To create tags, the token needs the api scope and the Developer role or above.",
                          comment: "New Tag, GitLab: why the token can't create tags. api and Developer are GitLab's scope and role names.")
        case .azureDevOps:
            return String(localized: "code.newTag.readOnly.azure",
                          defaultValue: "To create tags, the token needs the Code (Read & write) scope and the Create tag permission on the repository.",
                          comment: "New Tag, Azure DevOps: why the token can't create tags. Code (Read & write) and Create tag are Azure DevOps' names.")
        }
    }

    /// The banner's text: what the token needs to create releases on `host`.
    static func readOnlyReleases(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .azureDevOps:
            return String(localized: "code.newRelease.readOnly.github",
                          defaultValue: "To create releases, the token needs Contents: Read and write (fine-grained) or the repo scope (classic).",
                          comment: "New Release, GitHub: why the token can't create releases. Contents and repo are GitHub's permission and scope names.")
        case .gitlab:
            return String(localized: "code.newRelease.readOnly.gitlab",
                          defaultValue: "To create releases, the token needs the api scope and the Developer role or above in the project.",
                          comment: "New Release, GitLab: why the token can't create releases. api and Developer are GitLab's scope and role names.")
        }
    }

    /// The permission's own name on `host` (the read-only sheet).
    static func writePermission(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "Contents: Read and write"
        case .gitlab:      return "api · Developer"
        case .azureDevOps: return "Code: Read & write · Create tag"
        }
    }

    /// A rule refused the tag: the warning's title.
    static func blockedTitle(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.newTag.blocked.title.github", defaultValue: "Blocked by a Ruleset",
                          comment: "New Tag / New Release, GitHub: title of the warning when a repository ruleset refused the tag.")
        case .gitlab:
            return String(localized: "code.newTag.blocked.title.gitlab", defaultValue: "Protected Tag",
                          comment: "New Tag / New Release, GitLab: title of the warning when the tag name matches a protected tag pattern.")
        case .azureDevOps:
            return String(localized: "code.newTag.blocked.title.azure", defaultValue: "No Permission to Create Tags",
                          comment: "New Tag, Azure DevOps: title of the warning when the Create tag permission is denied.")
        }
    }

    /// A rule refused the tag: why, and who can.
    static func blockedMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.newTag.blocked.github",
                          defaultValue: "A repository ruleset restricts creating tags with this pattern. Only people on its bypass list can create it.",
                          comment: "New Tag / New Release, GitHub: a ruleset refused the tag.")
        case .gitlab:
            return String(localized: "code.newTag.blocked.gitlab",
                          defaultValue: "This name matches a protected tag pattern of the project: only Maintainers (or whoever the rule allows) can create it.",
                          comment: "New Tag / New Release, GitLab: a protected tag pattern refused the tag. Maintainer is GitLab's role name.")
        case .azureDevOps:
            return String(localized: "code.newTag.blocked.azure",
                          defaultValue: "The Create tag permission is denied for you in this repository. Ask a project administrator.",
                          comment: "New Tag, Azure DevOps: the repository's Create tag permission is denied.")
        }
    }

    static let alreadyExists = String(localized: "code.newTag.alreadyExists",
                                      defaultValue: "A tag or release with this name already exists. Pick another name.",
                                      comment: "New Tag / New Release: the host says the name is taken.")

    /// Any other refusal, with the host's own words when it sent some.
    static func rejected(_ host: CodeHostKind, hostMessage: String?) -> String {
        let name = host.displayName
        let text = String(localized: "code.newTag.rejected", defaultValue: "\(name) refused the request.",
                          comment: "New Tag / New Release: the host refused the write. The placeholder is GitHub, GitLab or Azure DevOps.")
        guard let hostMessage, !hostMessage.isEmpty else { return text }
        return text + "\n\n" + hostMessage
    }

    // MARK: - Tag name

    static let nameHeader = String(localized: "code.newTag.name", defaultValue: "Name",
                                   comment: "New Tag / New Release: header (or label) of the tag name field.")
    static let nameAccessibility = String(localized: "code.newTag.name.accessibility", defaultValue: "Tag Name",
                                          comment: "New Tag / New Release: accessibility label of the tag name field.")

    /// A version chip: "Patch v2.6.1".
    static func suggestion(_ suggestion: CodeVersionSuggestion) -> String {
        let name = suggestion.name
        switch suggestion.bump {
        case .patch:
            return String(localized: "code.newTag.bump.patch", defaultValue: "Patch \(name)",
                          comment: "New Tag / New Release: chip that fills the next patch version. The placeholder is the version, like v2.6.1.")
        case .minor:
            return String(localized: "code.newTag.bump.minor", defaultValue: "Minor \(name)",
                          comment: "New Tag / New Release: chip that fills the next minor version. The placeholder is the version, like v2.7.0.")
        case .major:
            return String(localized: "code.newTag.bump.major", defaultValue: "Major \(name)",
                          comment: "New Tag / New Release: chip that fills the next major version. The placeholder is the version, like v3.0.0.")
        }
    }

    static func suggestionFooter(latest: String) -> String {
        String(localized: "code.newTag.suggestionFooter", defaultValue: "Suggested from the latest tag, \(latest).",
               comment: "New Tag: footer of the name. The placeholder is the latest version tag, like v2.6.0.")
    }

    static func nameIssue(_ issue: CodeTagNameIssue, name: String) -> String {
        switch issue {
        case .empty:
            return String(localized: "code.newTag.name.empty", defaultValue: "Enter the tag name.",
                          comment: "New Tag / New Release: the tag name is empty.")
        case .invalid:
            return String(localized: "code.newTag.name.invalid",
                          defaultValue: "Invalid name: no spaces, \"..\", ~ ^ : ? * [ \\ or a slash or dot at the end.",
                          comment: "New Tag / New Release: the tag name breaks git's rules. Keep the characters as they are.")
        case .exists:
            return String(localized: "code.newTag.name.exists", defaultValue: "A tag \(name) already exists.",
                          comment: "New Tag / New Release: the tag name is taken. The placeholder is the name.")
        }
    }

    // MARK: - New Tag

    static let newTag = String(localized: "code.newTag.title", defaultValue: "New Tag",
                               comment: "Tags: the + button that creates a tag, and the title of the sheet that creates it.")
    static let newRelease = String(localized: "code.newRelease.title", defaultValue: "New Release",
                                   comment: "Releases: the + button that creates a release, and the title of the wizard that creates it.")
    static let create = String(localized: "code.newTag.create", defaultValue: "Create",
                               comment: "New Tag: creates the tag.")
    static let sourceHeader = String(localized: "code.newTag.from", defaultValue: "From",
                                     comment: "New Tag / New Release: header (or label) of where the tag points: a branch or a commit.")
    static let branch = String(localized: "code.newTag.from.branch", defaultValue: "Branch",
                               comment: "New Tag: segment that tags a branch's latest commit; also the branch picker's title.")
    static let commit = String(localized: "code.newTag.from.commit", defaultValue: "Commit",
                               comment: "New Tag: segment that tags one of the recent commits.")
    static let branchFooter = String(localized: "code.newTag.from.branch.footer",
                                     defaultValue: "Uses the branch's latest commit at the moment the tag is created.",
                                     comment: "New Tag: footer when tagging a branch.")

    static func commitFooter(branch: String) -> String {
        String(localized: "code.newTag.from.commit.footer", defaultValue: "Latest commits of \(branch). Pick another branch above.",
               comment: "New Tag: footer of the recent commits list. The placeholder is the branch name.")
    }

    static let typeHeader = String(localized: "code.newTag.type", defaultValue: "Type",
                                   comment: "New Tag: header of the lightweight / annotated choice.")
    static let lightweight = String(localized: "code.newTag.type.lightweight", defaultValue: "Lightweight",
                                    comment: "New Tag: a tag that is only a name on a commit (git's lightweight tag).")
    static let annotated = String(localized: "code.newTag.type.annotated", defaultValue: "Annotated",
                                  comment: "New Tag: a tag with an author, a date and a message (git's annotated tag).")
    static let messagePlaceholder = String(localized: "code.newTag.message", defaultValue: "Tag message",
                                           comment: "New Tag: placeholder of the annotated tag's message.")

    static func typeFooter(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.newTag.type.footer.github",
                          defaultValue: "Annotated keeps the author, date and message. Created through the API it isn't signed, so it doesn't get the Verified badge.",
                          comment: "New Tag, GitHub: what an annotated tag is, and that API tags are unsigned. Verified is GitHub's badge name.")
        case .gitlab:
            return String(localized: "code.newTag.type.footer.gitlab",
                          defaultValue: "Annotated keeps the author, date and message. Tags created through the API aren't signed.",
                          comment: "New Tag, GitLab: what an annotated tag is, and that API tags are unsigned.")
        case .azureDevOps:
            return String(localized: "code.newTag.type.footer.azure",
                          defaultValue: "Annotated keeps the author, date and message; it's what Azure DevOps shows as the tag's description.",
                          comment: "New Tag, Azure DevOps: what an annotated tag is.")
        }
    }

    /// Tags can't be edited: the form's last footer.
    static func cannotEditFooter(_ host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.newTag.footer.github",
                          defaultValue: "A tag can't be edited once created: to change it, delete it on GitHub and create it again.",
                          comment: "New Tag, GitHub: tags can't be edited.")
        case .gitlab:
            return String(localized: "code.newTag.footer.gitlab",
                          defaultValue: "A tag can't be edited once created. Deleting a protected tag also needs Maintainer.",
                          comment: "New Tag, GitLab: tags can't be edited. Maintainer is GitLab's role name.")
        case .azureDevOps:
            return String(localized: "code.newTag.footer.azure",
                          defaultValue: "A tag can't be edited once created. Azure DevOps has no releases: the tag is the end point here.",
                          comment: "New Tag, Azure DevOps: tags can't be edited, and there are no releases.")
        }
    }

    static let createTagFailed = String(localized: "code.newTag.failed", defaultValue: "Couldn't Create the Tag",
                                        comment: "New Tag: title of the alert when the tag couldn't be created.")

    static func tagCreated(_ name: String) -> String {
        String(localized: "code.newTag.created", defaultValue: "Tag \(name) Created",
               comment: "New Tag: title once the tag was created. The placeholder is its name.")
    }

    static func tagCreatedMessage(annotated: Bool, target: String) -> String {
        if annotated {
            return String(localized: "code.newTag.created.annotated", defaultValue: "Annotated, on \(target).",
                          comment: "New Tag: what was created. The placeholder is the branch and short SHA, like main (e81c2d4), or a short SHA.")
        }
        return String(localized: "code.newTag.created.lightweight", defaultValue: "Lightweight, on \(target).",
                      comment: "New Tag: what was created. The placeholder is the branch and short SHA, like main (e81c2d4), or a short SHA.")
    }

    static let createReleaseWithTag = String(localized: "code.newTag.createRelease", defaultValue: "Create Release with This Tag",
                                             comment: "New Tag: once created, opens the New Release wizard with the new tag.")
    static let noCommits = String(localized: "code.newTag.noCommits", defaultValue: "No commits to tag on this branch.",
                                  comment: "New Tag: the branch's recent commits couldn't be read or there are none.")

    // MARK: - New Release

    static func stepName(_ step: CodeNewReleaseStep) -> String {
        switch step {
        case .tag:
            return String(localized: "code.newRelease.step.tag", defaultValue: "Tag",
                          comment: "New Release: name of step 1 (choose or create the tag).")
        case .notes:
            return String(localized: "code.newRelease.step.notes", defaultValue: "Notes",
                          comment: "New Release: name of step 2 (title and notes).")
        case .options:
            return String(localized: "code.newRelease.step.options", defaultValue: "Options",
                          comment: "New Release: name of step 3 (host options).")
        case .review:
            return String(localized: "code.newRelease.step.review", defaultValue: "Review",
                          comment: "New Release: name of step 4 (summary before publishing).")
        }
    }

    static func stepLabel(_ step: CodeNewReleaseStep) -> String {
        let number = String(step.rawValue)
        let name = stepName(step)
        return String(localized: "code.newRelease.stepLabel", defaultValue: "Step \(number) of 4 · \(name)",
                      comment: "New Release: subtitle under the title. First placeholder: the step number; second: its name.")
    }

    static func stepProgress(_ step: CodeNewReleaseStep) -> String {
        let number = String(step.rawValue)
        return String(localized: "code.newRelease.stepProgress", defaultValue: "Step \(number) of 4",
                      comment: "New Release: accessibility text of the step progress bar. The placeholder is the step number.")
    }

    static let back = String(localized: "code.newRelease.back", defaultValue: "Back",
                             comment: "New Release: goes back one step.")
    static let continueTitle = String(localized: "code.newRelease.continue", defaultValue: "Continue",
                                      comment: "New Release: goes to the next step.")
    static let reviewTitle = String(localized: "code.newRelease.toReview", defaultValue: "Review",
                                    comment: "New Release: from the options to the review step.")
    static let tagHeader = String(localized: "code.newRelease.tag", defaultValue: "Tag",
                                  comment: "New Release: header of the tag step; also the review's row of the tag.")
    static let newTagSegment = String(localized: "code.newRelease.tag.new", defaultValue: "New Tag",
                                      comment: "New Release: segment that creates a new tag with the release.")
    static let existingTagSegment = String(localized: "code.newRelease.tag.existing", defaultValue: "Existing Tag",
                                           comment: "New Release: segment that picks a tag that has no release yet.")
    static let tagMessageOptional = String(localized: "code.newRelease.tagMessage", defaultValue: "Tag Message (Optional)",
                                           comment: "New Release, GitLab: the new tag's message; with one GitLab creates an annotated tag.")

    static func newTagFooter(_ host: CodeHostKind, latest: String?) -> String {
        switch host {
        case .gitlab:
            return String(localized: "code.newRelease.tag.footer.gitlab",
                          defaultValue: "With a message, GitLab creates an annotated tag with the release. Without one, a lightweight tag.",
                          comment: "New Release, GitLab: how the new tag is created.")
        case .github, .azureDevOps:
            guard let latest else {
                return String(localized: "code.newRelease.tag.footer.github.noVersion",
                              defaultValue: "GitHub creates the lightweight tag with the release, on the branch's latest commit.",
                              comment: "New Release, GitHub: how the new tag is created.")
            }
            return String(localized: "code.newRelease.tag.footer.github",
                          defaultValue: "The suggested version comes from the latest tag (\(latest)). GitHub creates the lightweight tag with the release, on the branch's latest commit.",
                          comment: "New Release, GitHub: where the suggestion comes from and how the new tag is created. The placeholder is the latest version tag.")
        }
    }

    static let existingFooter = String(localized: "code.newRelease.existing.footer", defaultValue: "Only tags without a release are listed.",
                                       comment: "New Release: footer of the existing tags list.")
    static let noExistingTags = String(localized: "code.newRelease.existing.empty", defaultValue: "Every tag already has a release.",
                                       comment: "New Release: no tag is left without a release.")
    static let titleField = String(localized: "code.newRelease.title.field", defaultValue: "Title",
                                   comment: "New Release: label of the release's title field.")
    static let notesHeader = String(localized: "code.newRelease.notes", defaultValue: "Notes",
                                    comment: "New Release: header of the notes; also the review's row of the notes.")
    static let compareWith = String(localized: "code.newRelease.compareWith", defaultValue: "Compare With",
                                    comment: "New Release: picks the previous tag the notes are generated from.")
    static let noPreviousTag = String(localized: "code.newRelease.compareWith.none", defaultValue: "None",
                                      comment: "New Release: no tag to compare with (all history).")

    static func generate(_ host: CodeHostKind, again: Bool) -> String {
        if again {
            return String(localized: "code.newRelease.generate.again", defaultValue: "Generate Again",
                          comment: "New Release: generates the notes again.")
        }
        if host == .gitlab {
            return String(localized: "code.newRelease.generate.gitlab", defaultValue: "Build Notes from Commits",
                          comment: "New Release, GitLab: builds the notes from the commits since the compared tag.")
        }
        return String(localized: "code.newRelease.generate.github", defaultValue: "Generate Notes on GitHub",
                      comment: "New Release, GitHub: asks GitHub to generate the notes.")
    }

    static func generateFooter(_ host: CodeHostKind) -> String {
        if host == .gitlab {
            return String(localized: "code.newRelease.generate.footer.gitlab",
                          defaultValue: "GitLab doesn't generate notes. The app lists the commits since the compared tag and builds a list you can edit.",
                          comment: "New Release, GitLab: how the notes are built.")
        }
        return String(localized: "code.newRelease.generate.footer.github",
                      defaultValue: "Uses GitHub's generated notes: merged pull requests and new contributors since the compared tag, following the repository's .github/release.yml.",
                      comment: "New Release, GitHub: what the generated notes contain. Keep .github/release.yml as is.")
    }

    static let write = String(localized: "code.newRelease.write", defaultValue: "Write",
                              comment: "New Release: segment that edits the notes' Markdown.")
    static let preview = String(localized: "code.newRelease.preview", defaultValue: "Preview",
                                comment: "New Release: segment that shows the notes rendered.")
    static let notesPlaceholder = String(localized: "code.newRelease.notes.placeholder",
                                         defaultValue: "Describe what changed or generate the notes above",
                                         comment: "New Release: placeholder of the empty notes editor.")
    static let notesAccessibility = String(localized: "code.newRelease.notes.accessibility", defaultValue: "Release Notes",
                                           comment: "New Release: accessibility label of the notes editor.")
    static let nothingToPreview = String(localized: "code.newRelease.notes.empty", defaultValue: "Nothing written yet",
                                         comment: "New Release: the notes preview with no notes.")
    static let notesFailed = String(localized: "code.newRelease.notes.failed", defaultValue: "Couldn't Generate the Notes",
                                    comment: "New Release: title of the alert when the notes couldn't be generated.")

    // Options, GitHub

    static let publishingHeader = String(localized: "code.newRelease.publishing", defaultValue: "Publishing",
                                         comment: "New Release, GitHub: header of draft / pre-release / latest.")
    static let saveAsDraft = String(localized: "code.newRelease.draft", defaultValue: "Save as Draft",
                                    comment: "New Release, GitHub: toggle that saves the release as a draft.")
    static let prerelease = String(localized: "code.newRelease.prerelease", defaultValue: "Pre-release",
                                   comment: "New Release, GitHub: toggle that marks the release as a pre-release; also its badge.")
    static let markLatest = String(localized: "code.newRelease.latest", defaultValue: "Set as Latest",
                                   comment: "New Release, GitHub: toggle that makes the release the repository's latest.")
    static let publishingFooter = String(localized: "code.newRelease.publishing.footer",
                                         defaultValue: "A draft is only visible to people with write access and doesn't create the tag yet. A pre-release or a draft never becomes the latest.",
                                         comment: "New Release, GitHub: footer of the publishing options.")
    static let filesHeader = String(localized: "code.newRelease.files", defaultValue: "Files",
                                    comment: "New Release, GitHub: header of the binaries row.")
    static let attachOnGitHub = String(localized: "code.newRelease.files.github", defaultValue: "Attach Binaries on GitHub",
                                       comment: "New Release, GitHub: opens the repository's releases on GitHub to upload files.")
    static let filesFooter = String(localized: "code.newRelease.files.footer",
                                    defaultValue: "Uploading files happens outside the app, on GitHub, in another step. The source code zip and tar.gz are added on their own.",
                                    comment: "New Release, GitHub: why files aren't uploaded in the app.")

    // Options, GitLab

    static let releaseDateHeader = String(localized: "code.newRelease.date.header", defaultValue: "Release Date",
                                          comment: "New Release, GitLab: header of now / schedule.")
    static let now = String(localized: "code.newRelease.date.now", defaultValue: "Now",
                            comment: "New Release, GitLab: releases now; also the review's date value.")
    static let schedule = String(localized: "code.newRelease.date.schedule", defaultValue: "Schedule",
                                 comment: "New Release, GitLab: sets a future release date.")
    static let date = String(localized: "code.newRelease.date", defaultValue: "Date",
                             comment: "New Release, GitLab: the release date picker; also the review's row.")
    static let scheduleFooter = String(localized: "code.newRelease.date.footer",
                                       defaultValue: "A future date makes it an \"Upcoming release\" on GitLab. The release exists already; it only shows as upcoming until the date.",
                                       comment: "New Release, GitLab: what a future release date does. Upcoming release is GitLab's name.")
    static let milestonesHeader = String(localized: "code.newRelease.milestones", defaultValue: "Milestones",
                                         comment: "New Release, GitLab: header of the milestones; also the review's row.")
    static let noMilestones = String(localized: "code.newRelease.milestones.empty", defaultValue: "No active milestones.",
                                     comment: "New Release, GitLab: the project has no active milestone.")
    static let linksHeader = String(localized: "code.newRelease.links", defaultValue: "File Links",
                                    comment: "New Release, GitLab: header of the release's file links; also the review's row.")
    static let addLink = String(localized: "code.newRelease.links.add", defaultValue: "Add Link",
                                comment: "New Release, GitLab: adds a file link; also the link sheet's title.")
    static let linksFooter = String(localized: "code.newRelease.links.footer",
                                    defaultValue: "GitLab only keeps links (URL and type); the file has to live elsewhere, such as the Package Registry.",
                                    comment: "New Release, GitLab: what a file link is. Package Registry is GitLab's name.")
    static let gitLabInfo = String(localized: "code.newRelease.gitlab.info",
                                   defaultValue: "GitLab has no draft, pre-release or \"set as latest\". The latest is always the one with the newest date.",
                                   comment: "New Release, GitLab: note under the options.")
    static let linkName = String(localized: "code.newRelease.link.name", defaultValue: "Name",
                                 comment: "New Release, GitLab, Add Link: the link's name field.")
    static let linkURL = String(localized: "code.newRelease.link.url", defaultValue: "URL",
                                comment: "New Release, GitLab, Add Link: the link's address field.")
    static let linkType = String(localized: "code.newRelease.link.type", defaultValue: "Type",
                                 comment: "New Release, GitLab, Add Link: the link's type picker.")
    static let add = String(localized: "code.newRelease.link.addButton", defaultValue: "Add",
                            comment: "New Release, GitLab, Add Link: adds the link.")
    static let linkURLInvalid = String(localized: "code.newRelease.link.invalid", defaultValue: "Enter an https address.",
                                       comment: "New Release, GitLab, Add Link: the address isn't an https URL.")
    static let removeLink = String(localized: "code.newRelease.link.remove", defaultValue: "Remove",
                                   comment: "New Release, GitLab: removes a file link (swipe).")

    static func linkTypeName(_ type: CodeReleaseLink.LinkType) -> String {
        switch type {
        case .other:
            return String(localized: "code.newRelease.link.type.other", defaultValue: "Other",
                          comment: "New Release, GitLab: link type other.")
        case .package:
            return String(localized: "code.newRelease.link.type.package", defaultValue: "Package",
                          comment: "New Release, GitLab: link type package.")
        case .image:
            return String(localized: "code.newRelease.link.type.image", defaultValue: "Image",
                          comment: "New Release, GitLab: link type image.")
        case .runbook:
            return String(localized: "code.newRelease.link.type.runbook", defaultValue: "Runbook",
                          comment: "New Release, GitLab: link type runbook.")
        }
    }

    // Review

    static let sourceRow = String(localized: "code.newRelease.review.source", defaultValue: "Source",
                                  comment: "New Release: the review's row of where the tag points.")
    static let tagsCommit = String(localized: "code.newRelease.review.tagCommit", defaultValue: "Tag's commit",
                                   comment: "New Release: the review's source for an existing tag.")

    static func newTagValue(_ name: String) -> String {
        String(localized: "code.newRelease.review.newTag", defaultValue: "\(name) (new)",
               comment: "New Release: the review's tag when it's created with the release. The placeholder is the tag name.")
    }

    static func notesLines(_ count: Int) -> String {
        if count == 0 {
            return String(localized: "code.newRelease.review.notesEmpty", defaultValue: "Empty",
                          comment: "New Release: the review's notes value when there are none.")
        }
        if count == 1 {
            return String(localized: "code.newRelease.review.notesLine", defaultValue: "1 line",
                          comment: "New Release: the review's notes value: one line of notes.")
        }
        let number = String(count)
        return String(localized: "code.newRelease.review.notesLines", defaultValue: "\(number) lines",
                      comment: "New Release: the review's notes value. The placeholder is the number of lines (2 or more).")
    }

    static let noneValue = String(localized: "code.newRelease.review.none", defaultValue: "None",
                                  comment: "New Release, GitLab: the review's milestones value when none is picked.")
    static let draftBadge = String(localized: "code.newRelease.badge.draft", defaultValue: "Draft",
                                   comment: "New Release, GitHub: badge of a draft release.")
    static let latestBadge = String(localized: "code.newRelease.badge.latest", defaultValue: "Latest",
                                    comment: "New Release, GitHub: badge of the release marked as latest.")
    static let upcomingBadge = String(localized: "code.newRelease.badge.upcoming", defaultValue: "Upcoming",
                                      comment: "New Release, GitLab: badge of a release with a future date. GitLab's own word.")

    static func reviewFooter(_ host: CodeHostKind, isDraft: Bool) -> String {
        if host == .gitlab {
            return String(localized: "code.newRelease.review.footer.gitlab",
                          defaultValue: "Publishing notifies whoever follows the project and starts tag pipelines, if any.",
                          comment: "New Release, GitLab: what publishing does.")
        }
        if isDraft {
            return String(localized: "code.newRelease.review.footer.draft",
                          defaultValue: "Draft: no one outside sees it and no notification goes out. Publish it later on GitHub.",
                          comment: "New Release, GitHub: what saving a draft does.")
        }
        return String(localized: "code.newRelease.review.footer.github",
                      defaultValue: "Publishing notifies whoever watches the repository and starts on: release workflows.",
                      comment: "New Release, GitHub: what publishing does. Keep on: release as is (a workflow trigger).")
    }

    static let publish = String(localized: "code.newRelease.publish", defaultValue: "Publish Release",
                                comment: "New Release: publishes the release.")
    static let saveDraft = String(localized: "code.newRelease.saveDraft", defaultValue: "Save Draft",
                                  comment: "New Release, GitHub: saves the release as a draft.")
    static let publishFailed = String(localized: "code.newRelease.failed", defaultValue: "Couldn't Publish the Release",
                                      comment: "New Release: title of the alert when the release couldn't be created.")

    static func doneTitle(_ title: String, isDraft: Bool) -> String {
        if isDraft {
            return String(localized: "code.newRelease.done.draft", defaultValue: "Draft \(title) Saved",
                          comment: "New Release, GitHub: title once the draft was saved. The placeholder is the release title.")
        }
        return String(localized: "code.newRelease.done", defaultValue: "Release \(title) Published",
                      comment: "New Release: title once the release was published. The placeholder is the release title.")
    }

    static let doneDraftMessage = String(localized: "code.newRelease.done.draft.message", defaultValue: "The tag is only created when you publish it.",
                                         comment: "New Release, GitHub: message once a draft was saved.")

    static func doneNewTagMessage(tag: String, branch: String) -> String {
        String(localized: "code.newRelease.done.newTag", defaultValue: "Tag \(tag) created on \(branch).",
               comment: "New Release: message once published with a new tag. First placeholder: the tag; second: the branch.")
    }

    static func doneExistingTagMessage(tag: String) -> String {
        String(localized: "code.newRelease.done.existingTag", defaultValue: "Published on tag \(tag).",
               comment: "New Release: message once published on an existing tag. The placeholder is the tag.")
    }

    static func doneScheduledMessage(date: String) -> String {
        String(localized: "code.newRelease.done.scheduled", defaultValue: "Shows as Upcoming until \(date).",
               comment: "New Release, GitLab: message once a release with a future date was created. The placeholder is the date.")
    }

    static let openRelease = String(localized: "code.newRelease.open", defaultValue: "Open Release",
                                    comment: "New Release: once published, opens the release.")

    // Azure DevOps

    static let azureTitle = String(localized: "code.newRelease.azure.title", defaultValue: "Azure Repos Has No Releases",
                                   comment: "New Release, Azure DevOps: title of the empty state. Azure Repos is Microsoft's product name.")
    static let azureMessage = String(localized: "code.newRelease.azure.message",
                                     defaultValue: "In Azure DevOps, a \"Release\" is a deploy pipeline, not a page with notes. The closest thing is an annotated tag: the version name, a commit and a message.",
                                     comment: "New Release, Azure DevOps: why there are no releases.")
    static let azureButton = String(localized: "code.newRelease.azure.button", defaultValue: "Create Annotated Tag",
                                    comment: "New Release, Azure DevOps: opens New Tag with Annotated chosen.")
    static let azureFooter = String(localized: "code.newRelease.azure.footer",
                                    defaultValue: "That's why the repository home on Azure DevOps doesn't show Releases; the Tags screen has the + button.",
                                    comment: "New Release, Azure DevOps: where tags are created instead.")
}
