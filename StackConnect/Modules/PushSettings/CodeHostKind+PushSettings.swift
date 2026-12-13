import Foundation

// MARK: - Code host analytics

extension CodeHostKind {

    /// Settings › Push › this host (analytics screen).
    var pushSettingsScreen: AnalyticsScreen {
        switch self {
        case .github:      return .pushSettingsGitHub
        case .gitlab:      return .pushSettingsGitLab
        case .azureDevOps: return .pushSettingsAzureDevOps
        }
    }

    /// Settings › Push: this host's row (analytics button).
    var pushSettingsButton: AnalyticsButton {
        switch self {
        case .github:      return .pushSettingsGitHub
        case .gitlab:      return .pushSettingsGitLab
        case .azureDevOps: return .pushSettingsAzureDevOps
        }
    }
}

// MARK: - Copy

/// Settings › Push copy shared by the view model and the token sheet.
enum PushSettingsCopy {

    /// The scopes push needs, as the host writes them (not translated).
    static func pushScopes(_ host: CodeHostKind) -> String {
        switch host {
        case .github:      return "admin:repo_hook"
        case .gitlab:      return "api"
        case .azureDevOps: return "Service Hooks: Read & write · Build: Read & execute"
        }
    }

    /// The "This Token Only Reads" sheet, when turning push on.
    static func pushScopesMessage(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return CIWebhookError.missingPermission(host).message
        case .azureDevOps:
            return String(localized: "To send alerts and follow CI runs live, the token needs the Service Hooks scope with Read & write. To approve runs, it also needs Build with Read & execute. Repositories, pull requests and runs keep working without them.",
                          comment: "Settings › Push, Azure DevOps: why turning a repository on needs a new token. Service Hooks, Build, Read & write and Read & execute are Azure DevOps' scope names.")
        }
    }

    /// A repository left off because the token still lacks the scopes.
    static func missingPushScopes(_ host: CodeHostKind) -> String {
        switch host {
        case .github, .gitlab:
            return CIWebhookError.missingPermission(host).message
        case .azureDevOps:
            return String(localized: "Your token can't manage service hooks. Add the Service Hooks (Read & write) and Build (Read & execute) scopes, then try again.",
                          comment: "Settings › Push, Azure DevOps: a repository stays off because the token lacks the push scopes. 'Service Hooks (Read & write)' and 'Build (Read & execute)' are Azure DevOps' scope names.")
        }
    }
}
