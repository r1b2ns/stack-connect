import SwiftUI

// MARK: - Token help

/// What the token must allow, per host, and where to create it.
enum AccountWizardCodeHostHelp {

    /// The read-only permissions the token needs and the optional write
    /// permissions, each with the flag of the feature that writes: CI with
    /// `codeHostCIWrites`, pull request reviews and merges with
    /// `codeBrowsing`, issues / work items with `codeIssues`, Star / Watch /
    /// Fork with `codeDiscovery`, GitHub's notifications with `codeFeed`.
    /// GitLab has a single write line (the api scope covers every write),
    /// shown once.
    static func permissions(for host: CodeHostKind, featureFlags: FeatureFlags = .shared) -> [StackTrustItem] {
        let optional: [(isOn: Bool, systemImage: String, text: String?)] = [
            (featureFlags.allowsCodeHostCIWrites, "arrow.clockwise.circle", optionalWritePermission(for: host)),
            (featureFlags.allowsCodePullRequestReviews, "checkmark.bubble", optionalReviewPermission(for: host)),
            (featureFlags.allowsCodeIssues, "exclamationmark.bubble", optionalIssuesPermission(for: host)),
            (featureFlags.allowsCodeDiscovery, "star", optionalDiscoveryPermission(for: host)),
            (featureFlags.allowsCodeFeed, "bell", optionalFeedPermission(for: host))
        ]
        var items = readPermissions(for: host, featureFlags: featureFlags)
        for line in optional where line.isOn {
            guard let text = line.text, !items.contains(where: { $0.text == text }) else { continue }
            items.append(StackTrustItem(systemImage: line.systemImage, text: text))
        }
        return items
    }

    /// GitLab's one optional write line: the api scope covers every write
    /// (pipelines, reviews, merges, issues, Star / Watch / Fork, To-Dos).
    private static var gitLabWritePermission: String {
        String(localized: "code.write.wizard.gitlab",
               defaultValue: "Optional, to make changes from the app: the api scope instead of read_api, and the Developer role in the project (Maintainer to merge into a protected branch).",
               comment: "Account wizard, GitLab token help: the optional scope for every write (CI actions, reviews, merges, issues, star, watch, fork, To-Dos). api and read_api are GitLab's scope names; Developer and Maintainer are GitLab's role names.")
    }

    /// The optional permission to review and merge pull requests.
    static func optionalReviewPermission(for host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.review.wizard.github",
                          defaultValue: "Optional, to review or merge pull requests from the app: Pull requests with read and write access, plus Contents with read and write access to merge (classic tokens: the repo scope). Merging changes to workflow files also needs Workflows with read and write access (classic tokens: the workflow scope).",
                          comment: "Account wizard, GitHub token help: the optional permissions for pull request reviews and merges. Pull requests, Contents, Workflows, repo and workflow are GitHub's permission and scope names.")
        case .gitlab:
            return gitLabWritePermission
        case .azureDevOps:
            return String(localized: "code.review.wizard.azure",
                          defaultValue: "Optional, to review or complete pull requests from the app: Code with Read & write.",
                          comment: "Account wizard, Azure DevOps token help: the optional scope for pull request reviews and completion (merge). Code and Read & write are Azure DevOps' scope names.")
        }
    }

    /// The optional permission to restart, cancel and run CI.
    static func optionalWritePermission(for host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.write.wizard.github",
                          defaultValue: "Optional, to restart, cancel or run workflows from the app: Actions with read and write access (classic tokens: the repo scope).",
                          comment: "Account wizard, GitHub token help: the optional permission for CI actions. Actions and repo are GitHub's permission and scope names.")
        case .gitlab:
            return gitLabWritePermission
        case .azureDevOps:
            return String(localized: "code.write.wizard.azure",
                          defaultValue: "Optional, to restart, cancel or run pipelines from the app: Build with Read & execute.",
                          comment: "Account wizard, Azure DevOps token help: the optional scope for CI actions. Build and Read & execute are Azure DevOps' scope names.")
        }
    }

    /// The optional permission to create, edit and comment on issues (work
    /// items on Azure DevOps).
    static func optionalIssuesPermission(for host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.issues.wizard.github",
                          defaultValue: "Optional, to create, edit and comment on issues from the app: Issues with read and write access (classic tokens: the repo scope).",
                          comment: "Account wizard, GitHub token help: the optional permission for issue writes. Issues and repo are GitHub's permission and scope names.")
        case .gitlab:
            return gitLabWritePermission
        case .azureDevOps:
            return String(localized: "code.issues.wizard.azure",
                          defaultValue: "Optional, to create, edit and comment on work items from the app: Work Items with Read & write.",
                          comment: "Account wizard, Azure DevOps token help: the optional scope for work item writes. Work Items and Read & write are Azure DevOps' scope names.")
        }
    }

    /// The optional permission to star, watch and fork (Azure DevOps only
    /// forks).
    static func optionalDiscoveryPermission(for host: CodeHostKind) -> String {
        switch host {
        case .github:
            return String(localized: "code.discovery.wizard.github",
                          defaultValue: "Optional, to star, watch or fork repositories from the app: the Starring and Watching account permissions with read and write access, plus Administration with read and write access to fork (classic tokens: the public_repo or repo scope).",
                          comment: "Account wizard, GitHub token help: the optional permissions for star, watch and fork. Starring, Watching, Administration, public_repo and repo are GitHub's permission and scope names.")
        case .gitlab:
            return gitLabWritePermission
        case .azureDevOps:
            return String(localized: "code.discovery.wizard.azure",
                          defaultValue: "Optional, to fork repositories from the app: Code with Read, write & manage.",
                          comment: "Account wizard, Azure DevOps token help: the optional scope for forks. Code and Read, write & manage are Azure DevOps' scope names.")
        }
    }

    /// The optional permission the Feed needs: GitHub's notifications (only
    /// classic tokens get them), GitLab's To-Dos marked done. Azure DevOps'
    /// Feed only reads: `nil`.
    static func optionalFeedPermission(for host: CodeHostKind) -> String? {
        switch host {
        case .github:
            return String(localized: "code.feed.wizard.github",
                          defaultValue: "Optional, to see your notifications in the Feed: a classic token with the notifications scope. GitHub doesn't deliver them to fine-grained tokens.",
                          comment: "Account wizard, GitHub token help: notifications need a classic token. notifications is GitHub's scope name.")
        case .gitlab:
            return gitLabWritePermission
        case .azureDevOps:
            return nil
        }
    }

    private static func readPermissions(for host: CodeHostKind, featureFlags: FeatureFlags) -> [StackTrustItem] {
        switch host {
        case .github:
            return [
                StackTrustItem(systemImage: "key.fill",
                               text: String(localized: "A fine-grained token with access to the repositories you want to see.",
                                            comment: "Account wizard, GitHub token help: which token to create.")),
                StackTrustItem(systemImage: "checkmark.shield",
                               text: String(localized: "Read-only permissions: Metadata, Contents, Pull requests, Actions and Issues.",
                                            comment: "Account wizard, GitHub token help: the repository permissions to grant. Metadata, Contents, Pull requests, Actions and Issues are GitHub's permission names."))
            ]
        case .gitlab:
            return [
                StackTrustItem(systemImage: "key.fill",
                               text: String(localized: "A personal access token with the read_api scope.",
                                            comment: "Account wizard, GitLab token help: which token to create. read_api is GitLab's scope name.")),
                StackTrustItem(systemImage: "checkmark.shield",
                               text: featureFlags.allowsCodeHostCIWrites || featureFlags.allowsCodePullRequestReviews
                                   ? String(localized: "code.write.wizard.gitlabReads",
                                            defaultValue: "It reads projects, pipelines, merge requests, issues, releases and To-Dos.",
                                            comment: "Account wizard, GitLab token help: what the read scope is used for (writes need the optional api scope). To-Dos is GitLab's feature name.")
                                   : String(localized: "It reads projects, pipelines, merge requests, issues, releases and To-Dos. Nothing is ever changed.",
                                            comment: "Account wizard, GitLab token help: what the scope is used for. To-Dos is GitLab's feature name."))
            ]
        case .azureDevOps:
            return [
                StackTrustItem(systemImage: "key.fill",
                               text: String(localized: "A personal access token for this organization.",
                                            comment: "Account wizard, Azure DevOps token help: which token to create.")),
                StackTrustItem(systemImage: "checkmark.shield",
                               text: String(localized: "Read scopes: Code, Build, Work Items, and Project and Team.",
                                            comment: "Account wizard, Azure DevOps token help: the scopes to grant. Code, Build, Work Items, Project and Team are Azure DevOps' scope names."))
            ]
        }
    }

    /// The host's token page for what's typed so far: GitLab's instance
    /// (gitlab.com when blank), Azure DevOps' organization. Opened, or
    /// copied ("Copy Link"), from the Credentials step.
    static func tokenPageURL(for host: CodeHostKind, instanceURL: String, organization: String) -> URL? {
        host.tokenPageURL(
            instanceURL: CodeHostInput.normalizedInstanceURL(instanceURL),
            organization: CodeHostInput.normalizedOrganization(organization)
        )
    }

    /// "How to create the token": create it on the host's page (`tokenPage`,
    /// the link of the first step, when there is one), copy it, paste it.
    static func tokenSteps(for host: CodeHostKind, tokenPageURL: URL?) -> [TutorialStep] {
        let createLink: TutorialStepAction? = tokenPageURL.map { url in
            .link(TutorialLink(
                item: StackExternalLinkItem(title: tokenPageTitle(for: host), systemImage: "safari", url: url, button: .tokenPage),
                copyButton: .copyTokenPage
            ))
        }
        let createTitle = String(localized: "Create the token",
                                 comment: "Account wizard, code host token steps: step title.")
        let paste = TutorialStep(
            text: String(localized: "Paste it above",
                         comment: "Account wizard, code host token steps: last step title."),
            detail: String(localized: "Come back here and paste the token in the field above.",
                           comment: "Account wizard, code host token steps: last step."),
            action: .paste(title: String(localized: "Paste the token"), button: .tutorialPasteToken)
        )
        switch host {
        case .github:
            return [
                TutorialStep(
                    text: createTitle,
                    detail: String(localized: "Tap the button below. The name and read-only permissions are already filled in.",
                                   comment: "Account wizard, GitHub token steps: the token page opens pre-filled."),
                    action: createLink
                ),
                TutorialStep(
                    text: String(localized: "Choose the repositories",
                                 comment: "Account wizard, GitHub token steps: step title."),
                    detail: String(localized: "Under Repository access, pick the repositories you want to see in StackConnect.",
                                   comment: "Account wizard, GitHub token steps. Repository access is GitHub's label, keep it in English.")
                ),
                TutorialStep(
                    text: String(localized: "Generate and copy",
                                 comment: "Account wizard, GitHub token steps: step title."),
                    detail: String(localized: "Tap Generate token and copy it. GitHub shows it only once.",
                                   comment: "Account wizard, GitHub token steps. Generate token is GitHub's button, keep it in English.")
                ),
                paste
            ]
        case .gitlab:
            return [
                TutorialStep(
                    text: createTitle,
                    detail: String(localized: "Tap the button below. The name and the read_api scope are already filled in.",
                                   comment: "Account wizard, GitLab token steps: the token page opens pre-filled. read_api is GitLab's scope name."),
                    action: createLink
                ),
                TutorialStep(
                    text: String(localized: "Create and copy",
                                 comment: "Account wizard, GitLab and Azure DevOps token steps: step title."),
                    detail: String(localized: "Tap Create token and copy it. GitLab shows it only once.",
                                   comment: "Account wizard, GitLab token steps. Create token is GitLab's button, keep it in English.")
                ),
                paste
            ]
        case .azureDevOps:
            return [
                TutorialStep(
                    text: createTitle,
                    detail: String(localized: "Tap the button below, choose your organization if asked, create a new token and select the Read scopes for Code, Build, Work Items, and Project and Team.",
                                   comment: "Account wizard, Azure DevOps token steps. Code, Build, Work Items, and Project and Team are Azure DevOps' scope names, keep them in English."),
                    action: createLink
                ),
                TutorialStep(
                    text: String(localized: "Create and copy",
                                 comment: "Account wizard, GitLab and Azure DevOps token steps: step title."),
                    detail: String(localized: "Tap Create and copy the token. Azure DevOps shows it only once.",
                                   comment: "Account wizard, Azure DevOps token steps. Create is Azure DevOps' button, keep it in English.")
                ),
                paste
            ]
        }
    }

    static func tokenPageTitle(for host: CodeHostKind) -> String {
        String(localized: "Create a Token on \(host.displayName)",
               comment: "Account wizard: opens the code host's token page. The placeholder is GitHub, GitLab or Azure DevOps.")
    }
}

// MARK: - Credentials

/// The `.accessToken` Credentials component: the host's own field (GitLab
/// instance URL, Azure DevOps organization) and the token. The bottom button
/// validates it at the host.
struct AccountWizardCodeHostCredentialsView<ViewModel: CodeHostConnectionViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var host: CodeHostKind { viewModel.uiState.host }

    var body: some View {
        switch host {
        case .gitlab:
            Section {
                TextField(CodeHostInput.defaultGitLabInstance.absoluteString, text: $viewModel.uiState.instanceURL)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("codeHost.instanceURL")
            } header: {
                Text("GitLab Address", comment: "Account wizard, GitLab: header of the instance URL field.")
            } footer: {
                Text("Leave it empty for gitlab.com. For a self-managed GitLab, enter its address.",
                     comment: "Account wizard, GitLab: footer of the instance URL field.")
            }
        case .azureDevOps:
            Section {
                TextField(String(localized: "organization", comment: "Account wizard, Azure DevOps: placeholder of the organization field."),
                          text: $viewModel.uiState.organization)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityIdentifier("codeHost.organization")
            } header: {
                Text("Organization", comment: "Account wizard, Azure DevOps: header of the organization field.")
            } footer: {
                Text("As in dev.azure.com/organization.", comment: "Account wizard, Azure DevOps: footer of the organization field.")
            }
        case .github:
            EmptyView()
        }

        Section {
            StackRevealableSecureField(
                title: String(localized: "Paste the token", comment: "Account wizard, code host: placeholder of the token field."),
                text: $viewModel.uiState.token,
                trackingScreen: .accountWizardCredentials,
                revealButton: .revealToken,
                pasteButton: .pasteToken,
                identifier: "codeHost.token"
            )
        } header: {
            Text("Personal Access Token", comment: "Accounts lists: how a GitHub, GitLab or Azure DevOps account is connected.")
        } footer: {
            Text("Kept only in this device's Keychain.", comment: "Account wizard, code host: where the token is stored.")
        }

        if viewModel.uiState.isBusy {
            Section {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Checking the token…", comment: "Account wizard, code host: the token is being validated.")
                        .foregroundStyle(.secondary)
                }
            }
        }

        if let error = viewModel.uiState.errorMessage {
            AccountWizardErrorSection(message: error)
        }
    }
}

/// Below the bottom button: what the token needs, and the host's page.
struct AccountWizardCodeHostTokenHelpSection<ViewModel: CodeHostConnectionViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    /// Redraws the permissions when a flag changes (`codeBrowsing`,
    /// `codeHostCIWrites`: read or read and write).
    @ObservedObject private var featureFlagsStore = FeatureFlagsStore.shared

    private var host: CodeHostKind { viewModel.uiState.host }

    var body: some View {
        Section {
            StackTrustCard(items: AccountWizardCodeHostHelp.permissions(for: host), tint: host.providerType.color, style: .tinted)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } header: {
            Text("What the Token Needs", comment: "Account wizard, code host: header of the token permissions help.")
        }

        // The steps, link to the token page first: shown open, the link is
        // the way to create the token.
        TutorialGuideView(
            label: String(localized: "How to create the token",
                          comment: "Account wizard, code host: title of the token creation steps."),
            systemImage: "questionmark.circle",
            blocks: [
                TutorialBlock(
                    icon: "key.fill",
                    title: String(localized: "How to create the token",
                                  comment: "Account wizard, code host: title of the token creation steps."),
                    steps: AccountWizardCodeHostHelp.tokenSteps(for: host, tokenPageURL: tokenPageURL),
                    isShareable: false
                )
            ],
            isCollapsible: false,
            trackingScreen: .accountWizardCredentials,
            // The token goes straight into the field, never logged.
            onPaste: { viewModel.uiState.token = StackRevealableSecureField.cleanedPaste($0) }
        )
    }

    private var tokenPageURL: URL? {
        AccountWizardCodeHostHelp.tokenPageURL(
            for: host,
            instanceURL: viewModel.uiState.instanceURL,
            organization: viewModel.uiState.organization
        )
    }
}

// MARK: - Repositories (Items)

/// The repositories the token reaches, all ticked at first.
struct AccountWizardCodeHostPickerView<ViewModel: CodeHostConnectionViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private var state: CodeHostConnectionUiState { viewModel.uiState }

    var body: some View {
        if state.repositories.isEmpty {
            Section {
                Text("This token doesn't reach any repository yet. You can still add the account: repositories it reaches later show up in it.",
                     comment: "Account wizard, code host: the token reaches no repository.")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(state.repositories) { repository in
                    // Tracked by the ViewModel (`toggle_repository`).
                    Button {
                        viewModel.toggleRepository(repository.id)
                    } label: {
                        StackSelectableRow(
                            title: repository.name,
                            subtitle: repository.namespace.isEmpty ? nil : repository.namespace,
                            isSelected: state.selectedIds.contains(repository.id),
                            isPrivate: repository.visibility.showsPrivacyLock
                        )
                    }
                    .accessibilityIdentifier("codeHost.repository.\(repository.fullPath)")
                }
            } header: {
                HStack {
                    Text(AccountWizardCopy.shortTitle(of: .items, kind: .repositories))
                    Spacer()
                    if state.repositories.count > 1 {
                        Button(state.areAllSelected ? String(localized: "Select None") : String(localized: "Select All")) {
                            viewModel.setAllRepositoriesSelected(!state.areAllSelected)
                        }
                        .font(.footnote)
                        .textCase(nil)
                    }
                }
            } footer: {
                Text("With every repository selected, repositories this token reaches later show up too.",
                     comment: "Account wizard, code host: footer of the repository selection.")
            }
        }

        if let error = state.errorMessage {
            AccountWizardErrorSection(message: error)
        }
    }
}

// MARK: - Review

/// Review of a code host account: its name and what is stored where.
struct AccountWizardCodeHostReview<ViewModel: CodeHostConnectionViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let kind: AccountWizardKindConfig

    private var state: CodeHostConnectionUiState { viewModel.uiState }

    var body: some View {
        Section {
            TextField(String(localized: "Account Name"), text: $viewModel.uiState.accountName)
                .textContentType(.name)
                .accessibilityIdentifier("codeHost.accountName")
        } header: {
            Text("General")
        }

        AccountWizardSummarySection(rows: summaryRows)

        if let error = state.errorMessage {
            AccountWizardErrorSection(message: error)
        }
    }

    private var summaryRows: [AccountWizardSummarySection.Row] {
        var rows: [AccountWizardSummarySection.Row] = [
            .init(title: String(localized: "Type", comment: "Account wizard review: the account type."),
                  value: AccountWizardCopy.title(of: kind.kind)),
            .init(title: String(localized: "Connection", comment: "Account wizard review: how the account connects."),
                  value: AccountWizardCopy.label(of: .accessToken))
        ]
        if let user = state.user {
            rows.append(.init(title: String(localized: "Token Of", comment: "Account wizard review: who the code host token belongs to (login or organization)."),
                              value: user.login))
        }
        if let location = state.locationLabel {
            rows.append(.init(title: String(localized: "Where", comment: "Account wizard review: the GitLab instance or Azure DevOps organization."),
                              value: location))
        }
        rows.append(.init(
            title: AccountWizardCopy.shortTitle(of: .items, kind: .repositories),
            value: state.areAllSelected || state.repositories.isEmpty
                ? String(localized: "All", comment: "Account wizard review: every repository the token reaches.")
                : String(localized: "\(state.selectedIds.count) selected", comment: "Account wizard review: how many repositories were picked.")
        ))
        rows.append(.init(title: String(localized: "Stored", comment: "Account wizard review: where the credentials are kept."),
                          value: AccountWizardCopy.storage(of: .accessToken, savesPassword: false)))
        return rows
    }
}

// MARK: - Copy helper

extension AccountWizardCopy {
    /// The short name of the Items step for a selection kind.
    static func shortTitle(of step: AccountWizardStep, kind: SelectionStep.Kind) -> String {
        switch kind {
        case .team:         return String(localized: "Teams", comment: "Account wizard: short name of the team selection step.")
        case .apps:         return String(localized: "Apps")
        case .projects:     return String(localized: "Projects")
        case .repositories: return String(localized: "Repositories", comment: "Code host: the repositories of an account (step and section title).")
        }
    }
}
