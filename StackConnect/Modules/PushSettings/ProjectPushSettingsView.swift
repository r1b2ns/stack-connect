import SwiftUI

// MARK: - Navigation

/// Opens a provider's push settings limited to some items. `HomeCoordinator`
/// conforms (through the push settings gate, on the Home stack);
/// `StackProjectEditorCoordinator` too (the editor sheet's own stack, past
/// the gate already).
@MainActor
protocol ScopedPushSettingsNavigating: SystemSettingsOpening {
    /// Returns the push settings gate's check when there is one (awaited by
    /// the unit tests); `nil` when it opened at once.
    @discardableResult
    func openScopedPushSettings(_ destination: ScopedPushSettingsDestination) -> Task<Void, Never>?
}

// MARK: - Factory

@MainActor
struct ProjectPushSettingsViewFactory {
    /// Edit Project › Push for `scope`, its rows opened through `navigator`.
    static func build(scope: ProjectPushSettingsScope, navigator: any ScopedPushSettingsNavigating) -> some View {
        ProjectPushSettingsEntry(scope: scope, navigator: navigator)
    }
}

// MARK: - Entry

private struct ProjectPushSettingsEntry: View {
    @StateObject private var viewModel: ProjectPushSettingsViewModel
    let navigator: any ScopedPushSettingsNavigating

    init(scope: ProjectPushSettingsScope, navigator: any ScopedPushSettingsNavigating) {
        self.navigator = navigator
        _viewModel = StateObject(wrappedValue: ProjectPushSettingsViewModel(scope: scope))
    }

    var body: some View {
        ProjectPushSettingsView(viewModel: viewModel, navigator: navigator)
    }
}

// MARK: - View

/// Edit Project › Push: the notifications-off notice, what the screen does,
/// then one row per provider of the project's items (App Store Connect,
/// Google Play, GitHub, GitLab, Azure DevOps), each with how many of them
/// send alerts, opening that provider's push settings limited to the
/// project's items. Firebase projects have no push settings: a note says so.
struct ProjectPushSettingsView<ViewModel: ProjectPushSettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let navigator: any ScopedPushSettingsNavigating
    @Environment(\.scenePhase) private var scenePhase

    private var state: ProjectPushSettingsUiState { viewModel.uiState }

    var body: some View {
        List {
            buildHeaderSection()
            if state.isEmpty {
                Section {
                    StackNoticeRow(text: PushScopeCopy.projectEmpty)
                        .accessibilityIdentifier("projectPushSettings.empty")
                }
            } else {
                Section {
                    ForEach(state.rows) { row in
                        buildRow(row)
                    }
                } footer: {
                    if state.unavailableItemCount > 0 {
                        Text(PushScopeCopy.firebaseUnavailable)
                    }
                }
            }
        }
        .navigationTitle(PushScopeCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.projectPushSettings)
        .stackGroupedBackground()
        // Runs again when back from a row's screen: the counts follow.
        .task { await viewModel.load() }
        // Reachable only subscribed (the push settings gate): the
        // notification prompt when never answered, else whether they're off.
        .task { await viewModel.checkNotificationPermission() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await viewModel.refreshNotificationAuthorization() }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func buildHeaderSection() -> some View {
        if state.areNotificationsDenied {
            Section {
                StackNotificationsDeniedNotice(noteIdentifier: "projectPushSettings.notificationsDenied",
                                               buttonIdentifier: "projectPushSettings.openNotificationSettings") {
                    viewModel.openNotificationSettings(via: navigator)
                }
            }
        }
        Section {
            StackNoticeRow(text: PushScopeCopy.projectNotice(state.projectName))
            if !state.isRelayConfigured {
                StackNoteBox(text: PushRelayError.notConfiguredMessage)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .accessibilityIdentifier("projectPushSettings.notConfigured")
            }
        }
    }

    private func buildRow(_ row: ProjectPushSettingsRow) -> some View {
        StackTrackedButton(row.destination.provider.pushSettingsButton, on: .projectPushSettings) {
            navigator.openScopedPushSettings(row.destination)
        } label: {
            HStack(spacing: 12) {
                buildIcon(row.destination.provider)
                Text(row.destination.provider.displayName)
                    .foregroundStyle(.primary)
                Spacer()
                if let onCount = row.onCount {
                    Text(PushScopeCopy.onCount(onCount, of: row.itemCount))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("projectPushSettings.\(row.destination.provider.identifier)")
    }

    @ViewBuilder
    private func buildIcon(_ provider: AccountPushSettingsDestination) -> some View {
        switch provider {
        case .appStoreConnect:
            StackIconTile(systemName: "app.badge.fill", color: .blue, size: 28, font: .subheadline)
        case .googlePlay:
            StackIconTile(systemName: "play.fill", color: .green, size: 28, font: .subheadline)
        case .codeHost(let host):
            CodeHostBadge(host: host, size: 28)
        }
    }
}

// MARK: - Provider

extension AccountPushSettingsDestination {

    /// The provider's name, as on Settings › Push's rows.
    var displayName: String {
        switch self {
        case .appStoreConnect:     return String(localized: "App Store Connect")
        case .googlePlay:          return String(localized: "Google Play")
        case .codeHost(let host):  return host.displayName
        }
    }

    /// The row's tap: the same as Settings › Push's row of the provider.
    var pushSettingsButton: AnalyticsButton {
        switch self {
        case .appStoreConnect:     return .pushSettingsAppStoreConnect
        case .googlePlay:          return .pushSettingsGooglePlay
        case .codeHost(let host):  return host.pushSettingsButton
        }
    }

    /// Stable accessibility suffix.
    var identifier: String {
        switch self {
        case .appStoreConnect:     return "appStoreConnect"
        case .googlePlay:          return "googlePlay"
        case .codeHost(let host):  return host.rawValue
        }
    }
}

// MARK: - Copy

/// The words of the push settings opened from an item (a project, a
/// repository, an app).
enum PushScopeCopy {

    /// The entries' title and the project screen's title.
    static var title: String {
        String(localized: "Push", comment: "Settings: row that opens Settings › Push (live CI runs on the Lock Screen), and that screen's title.")
    }

    static func projectNotice(_ projectName: String) -> String {
        String(localized: "Turn on push notifications for the apps and repositories of \(projectName). Each row shows only this project's items.",
               comment: "Edit Project › Push: what the screen does. The argument is the project's name.")
    }

    static var projectEmpty: String {
        String(localized: "None of this project's items can send push notifications yet. Link a mobile app or a repository to turn them on here.",
               comment: "Edit Project › Push: the project has no app or repository (only Firebase projects, or nothing linked).")
    }

    static var firebaseUnavailable: String {
        String(localized: "Firebase projects have no push notifications.",
               comment: "Edit Project › Push: footer when the project also links Firebase projects, which can't be turned on here.")
    }

    static func onCount(_ onCount: Int, of total: Int) -> String {
        String(localized: "\(onCount) of \(total) on",
               comment: "Edit Project › Push: a provider row's summary, how many of the project's items of that provider send push notifications.")
    }

    /// The editor's and the repository settings' row subtitle.
    static var rowSubtitle: String {
        String(localized: "Alerts on your devices",
               comment: "Edit Project and Repository Settings: subtitle of the Push row, which opens the push notification settings of the project's or the repository's items.")
    }
}

// MARK: - App menu item

/// An app detail's "…" menu › Push: the push settings of that app only.
struct StackAppPushMenuItem: View {

    let screen: AnalyticsScreen
    let identifier: String
    let action: () -> Void

    var body: some View {
        StackTrackedButton(.appPush, on: screen, action: action) {
            Label(PushScopeCopy.title, systemImage: "bell.badge")
        }
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Entry row

/// The "Push" row of Edit Project and Repository Settings: the bell of
/// Settings › Push, opening the push settings of that item's scope.
struct PushScopeEntryRowLabel: View {
    var body: some View {
        StackListRow(icon: "bell.badge.fill", iconColor: .red, title: PushScopeCopy.title, subtitle: PushScopeCopy.rowSubtitle)
    }
}
