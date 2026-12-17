import SwiftUI

// MARK: - Factory

@MainActor
struct CodeRepositorySettingsViewFactory {
    static func build(repository: CodeRepository, account: AccountModel) -> some View {
        CodeRepositorySettingsEntry(repository: repository, account: account)
    }
}

// MARK: - Entry

private struct CodeRepositorySettingsEntry: View {
    @StateObject private var viewModel: CodeRepositorySettingsViewModel

    init(repository: CodeRepository, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: CodeRepositorySettingsViewModel(repository: repository, account: account))
    }

    var body: some View {
        CodeRepositorySettingsView(viewModel: viewModel)
    }
}

// MARK: - Sheets

/// What a Repository Settings row opens over the screen.
enum CodeRepositorySettingsSheet: Identifiable, Hashable {
    case text(CodeRepositorySettingsTextField)
    case topics
    case defaultBranch
    /// GitHub: allowed merge methods and commit wording.
    case mergeMethods
    /// GitHub: a branch's protection; GitLab: a protected branch.
    case protection(branch: String)
    /// GitLab: a new protected branch.
    case newProtectedBranch
    case visibility
    /// Azure DevOps: the merge strategy policy of the shown branch.
    case azureMergeTypes

    var id: String {
        switch self {
        case .text(let field):          return "text.\(field.rawValue)"
        case .topics:                   return "topics"
        case .defaultBranch:            return "defaultBranch"
        case .mergeMethods:             return "mergeMethods"
        case .protection(let branch):   return "protection.\(branch)"
        case .newProtectedBranch:       return "newProtectedBranch"
        case .visibility:               return "visibility"
        case .azureMergeTypes:          return "azureMergeTypes"
        }
    }
}

// MARK: - View

/// Repository Settings (repository home "…" › Repository Settings): the
/// repository card, the read-only or no-admin banner, then the host's
/// sections. Toggles and pickers save as they change ("Saving…", "Didn't
/// save. Value restored." and an alert with "Try Again"); rows with more
/// than one value open a sheet that saves once.
struct CodeRepositorySettingsView<ViewModel: CodeRepositorySettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.openURL) private var openURL
    @Environment(\.analytics) private var analytics
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @State private var sheet: CodeRepositorySettingsSheet?

    private var state: CodeRepositorySettingsUiState { viewModel.uiState }
    private var host: CodeHostKind { state.host }

    var body: some View {
        buildContent()
            .navigationTitle(CodeRepositorySettingsCopy.title)
            .navigationBarTitleDisplayMode(.large)
            .toast(message: $viewModel.toastMessage)
            .trackScreen(.codeRepositorySettings)
            .task { await viewModel.load() }
            .alert(
                CodeRepositorySettingsCopy.saveFailedTitle,
                isPresented: Binding(get: { state.errorMessage != nil }, set: { if !$0 { viewModel.dismissError() } }),
                presenting: state.errorMessage
            ) { _ in
                Button(CodeRepositorySettingsCopy.tryAgain) {
                    analytics.track(.buttonTap(.retryRepositorySetting, on: .codeRepositorySettings))
                    Task { await viewModel.retry() }
                }
                .accessibilityIdentifier("codeRepositorySettings.tryAgain")
                Button(String(localized: "OK"), role: .cancel) { viewModel.dismissError() }
            } message: { message in
                Text(message)
            }
            .sheet(item: $sheet) { sheet in
                buildSheet(sheet)
                    .stackFormSheet()
            }
            .codeReadOnlyTokenFlow(
                state.tokenFlow, host: host, purpose: .settings, account: state.account, repository: state.repository,
                onCloseSheet: { _ in },
                onSheetDismiss: {},
                onTokenUpdateFinished: { viewModel.tokenUpdateDidFinish() }
            )
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if let settings = state.settings {
            buildList(settings)
        } else if let error = state.loadError {
            StackErrorContentView(
                message: error,
                reportContext: ErrorReportContext(screen: CodeRepositorySettingsCopy.title, account: state.account,
                                                  appName: state.repository.fullPath),
                onRetry: { Task { await viewModel.reload() } }
            )
            .accessibilityIdentifier("codeRepositorySettings.error")
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("codeRepositorySettings.loading")
        }
    }

    private func buildList(_ settings: CodeRepositorySettings) -> some View {
        List {
            buildHeaderSection(settings)
            buildBanners(settings)
            buildPushSection()
            switch settings.host {
            case .github:
                CodeRepositorySettingsGitHubSections(viewModel: viewModel, settings: settings) { sheet = $0 }
            case .gitlab:
                CodeRepositorySettingsGitLabSections(viewModel: viewModel, settings: settings) { sheet = $0 }
            case .azureDevOps:
                CodeRepositorySettingsAzureSections(viewModel: viewModel, settings: settings) { sheet = $0 }
            }
            CodeRepositorySettingsDangerZone(viewModel: viewModel, settings: settings) { sheet = $0 }
            CodeRepositoryImportSection(repository: state.repository, account: state.account, toastMessage: $viewModel.toastMessage)
            buildOpenOnWebSection()
        }
        .listStyle(.insetGrouped)
        .refreshable { await viewModel.reload() }
        .accessibilityIdentifier("codeRepositorySettings.list")
    }

    // MARK: - Header

    /// Host badge, "GitHub · owner", the name and the person's role.
    private func buildHeaderSection(_ settings: CodeRepositorySettings) -> some View {
        Section {
            HStack(spacing: 12) {
                CodeHostBadge(host: host, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: [host.displayName, state.repository.namespace].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: settings.name)
                        .font(.headline)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                if let role = settings.roleName {
                    StackCapsuleBadge(title: role, color: state.isLocked ? .secondary : .green)
                        .fixedSize()
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("codeRepositorySettings.header")
        }
    }

    // MARK: - Banners

    @ViewBuilder
    private func buildBanners(_ settings: CodeRepositorySettings) -> some View {
        if state.showsReadOnlyBanner {
            StackReadOnlyTokenBanner(title: CodeRepositorySettingsCopy.readOnlyTitle, message: CodeRepositorySettingsCopy.readOnlyMessage(host),
                                     buttonTitle: CodeRepositorySettingsCopy.updateToken, identifier: "codeRepositorySettings.readOnly",
                                     buttonIdentifier: "codeRepositorySettings.updateToken", systemImage: "key.fill") {
                viewModel.updateToken()
            }
        } else if state.showsNotAdminBanner {
            // Every setting (the role) or only some (Azure DevOps' permissions).
            let isPartial = state.access != .notAdmin
            StackReadOnlyTokenBanner(title: isPartial ? CodeRepositorySettingsCopy.notAdminPartialTitle : CodeRepositorySettingsCopy.notAdminTitle,
                                     message: isPartial ? CodeRepositorySettingsCopy.notAdminPartialMessage(state.deniedPermissions)
                                        : CodeRepositorySettingsCopy.notAdminMessage(role: settings.roleName),
                                     buttonTitle: CodeRepositorySettingsCopy.askForAccess, identifier: "codeRepositorySettings.notAdmin",
                                     buttonIdentifier: "codeRepositorySettings.askForAccess", tint: .blue, systemImage: "person.2.fill") {
                guard let url = CodeHostWebURL.sanitized(state.repository.webURL) else { return }
                analytics.track(.buttonTap(.openRepositorySettingsOnWeb, on: .codeRepositorySettings))
                openURL(url)
            }
        }
        if settings.isArchived {
            Section {
                Label(CodeRepositorySettingsCopy.archivedFooter, systemImage: "archivebox")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("codeRepositorySettings.archived")
            }
        }
    }

    // MARK: - Push

    /// "Push": the push settings of this repository only, once the
    /// subscription is verified (the push settings gate). Shown whatever the
    /// role: turning push on needs the hooks permission, which the push
    /// screen checks and explains.
    @ViewBuilder
    private func buildPushSection() -> some View {
        if CodeHostCIWebhookRegistrar.supportedHosts.contains(host) {
            Section {
                StackTrackedButton(.repositoryPush, on: .codeRepositorySettings) {
                    homeCoordinator.navigateToScopedPushSettings(.repository(state.repository, accountId: state.account.id))
                } label: {
                    PushScopeEntryRowLabel()
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("codeRepositorySettings.push")
            }
        }
    }

    // MARK: - Web

    @ViewBuilder
    private func buildOpenOnWebSection() -> some View {
        if let url = host.settingsWebURL(of: state.repository) {
            Section {
                StackExternalLink(title: CodeRepositorySettingsCopy.openSettingsOnWeb(host), systemImage: "safari", destination: url,
                                  button: .openRepositorySettingsOnWeb, screen: .codeRepositorySettings,
                                  linkIdentifier: "codeRepositorySettings.openOnWeb")
            }
        }
    }

    // MARK: - Sheets

    @ViewBuilder
    private func buildSheet(_ sheet: CodeRepositorySettingsSheet) -> some View {
        switch sheet {
        case .text(let field):
            CodeRepositorySettingsTextSheet(field: field, host: host, initialValue: field.value(in: state.settings)) { value in
                await viewModel.save(field.change(value))
            }
        case .topics:
            CodeRepositoryTopicsSheet(host: host, initialTopics: state.settings?.topics ?? []) { topics in
                await viewModel.save(.topics(topics))
            }
        case .defaultBranch:
            CodeRepositoryDefaultBranchSheet(current: state.settings?.defaultBranch, loadBranches: { await viewModel.loadBranches() }) { branch in
                await viewModel.save(.defaultBranch(branch))
            }
        case .mergeMethods:
            CodeGitHubMergeMethodsSheet(initial: state.settings?.github?.merge ?? GitHubMergeOptions()) { options in
                await viewModel.save(.gitHubMerge(options))
            }
        case .protection(let branch):
            buildRulesSheet(branch: branch)
        case .newProtectedBranch:
            buildRulesSheet(branch: nil)
        case .visibility:
            CodeRepositoryVisibilitySheet(host: host, name: state.settings?.name ?? state.repository.name,
                                          current: state.settings?.visibility ?? .private) { visibility in
                await viewModel.save(.visibility(visibility))
            }
        case .azureMergeTypes:
            if let policies = state.azurePolicies {
                CodeAzureMergeTypesSheet(initial: policies) { policies in
                    await viewModel.savePolicies(policies)
                }
            }
        }
    }

    private func buildRulesSheet(branch: String?) -> some View {
        CodeBranchRulesSheetFactory.build(
            branch: branch, protectedNames: state.settings?.gitlab?.protectedBranches.map(\.name) ?? [], runner: viewModel.runner,
            onChange: { rules, branch in viewModel.branchRulesDidChange(rules, branch: branch) },
            onAccess: { viewModel.accessDidChange($0) }
        )
    }
}
