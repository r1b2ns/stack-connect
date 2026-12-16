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

// MARK: - Delete permission

extension PushSettingsCopy {

    /// An Azure DevOps repository turned on although the user can't delete
    /// service hook subscriptions in its project: a note, not an error.
    static let missingDeletePermissionWarning = String(
        localized: "You can't delete service hook subscriptions in this project. Alerts still work; when you turn them off, Azure DevOps disables the old subscriptions, and a project administrator can delete them in Project Settings › Service hooks.",
        comment: "Settings › Push › Azure DevOps: note under a repository turned on although the user lacks the project's 'Delete subscriptions' permission. Informational, not an error. 'Project Settings' and 'Service hooks' are Azure DevOps names: keep them as is.")
}

// MARK: - No account

extension PushSettingsCopy {

    /// The empty state's title when no account of `provider` is connected.
    static func noAccountTitle(_ provider: ProviderType) -> String {
        let name = provider.displayName
        return String(localized: "No \(name) Account",
                      comment: "Settings › Push › a store or code host: title of the empty state when no account of it is connected. The placeholder is the service's name (App Store Connect, Google Play, GitHub, GitLab, Azure DevOps), never translated.")
    }

    /// The empty state's button: opens the account wizard on `provider`.
    static func connectAccountButton(_ provider: ProviderType) -> String {
        let name = provider.displayName
        return String(localized: "Connect \(name) Account",
                      comment: "Settings › Push › a store or code host, empty state: button that opens the account wizard on that service. The placeholder is the service's name (App Store Connect, Google Play, GitHub, GitLab, Azure DevOps), never translated.")
    }
}
