import SwiftUI

// MARK: - Factory

@MainActor
struct StoreReleaseDetailViewFactory {
    static func build(release: StoreRelease, app: StoreApp, account: AccountModel) -> some View {
        StoreReleaseDetailEntry(release: release, app: app, account: account)
    }
}

private struct StoreReleaseDetailEntry: View {
    @StateObject private var viewModel: StoreReleaseDetailViewModel

    init(release: StoreRelease, app: StoreApp, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: StoreReleaseDetailViewModel(release: release, app: app, account: account))
    }

    var body: some View {
        StoreReleaseDetailView(viewModel: viewModel)
    }
}

// MARK: - ViewModel

@MainActor
protocol StoreReleaseDetailViewModelProtocol: ObservableObject {
    var uiState: StoreReleaseDetailUiState { get }
    /// Google Play: the store's own release screen (rollout, halt, resume,
    /// promote). App Store: the app's App Store Connect page, the same screen
    /// the Stores app detail opens for `StoreLink.appStoreConnectPage`.
    func manageRoute() async -> HomeRoute
}

struct StoreReleaseDetailUiState {
    let release: StoreRelease
    let app: StoreApp
    let account: AccountModel

    private var isGooglePlay: Bool { release.origin.provider == .googlePlay }

    /// Google Play's release screen needs the version rule; App Store releases
    /// open the app's own App Store Connect page, which the Stores app detail
    /// offers to every App Store account (`StoreLink.links(for:)`).
    var canManage: Bool { isGooglePlay ? account.canView(.version) : true }

    var manageTitle: String {
        isGooglePlay
            ? String(localized: "Manage in Google Play", comment: "Stores release detail: opens the Google Play release screen (rollout, halt, promote).")
            : StoreLink.appStoreConnectPage.title
    }

    var manageIcon: String {
        isGooglePlay ? "arrow.up.forward.app" : StoreLink.appStoreConnectPage.icon
    }

    var manageButton: AnalyticsButton {
        isGooglePlay ? .manageRelease : StoreLink.appStoreConnectPage.analyticsButton
    }

    /// Release notes by locale, sorted by locale name.
    var notes: [StoreLocalizedText] {
        release.releaseNotes
            .map { StoreLocalizedText(locale: $0.key, text: $0.value) }
            .sorted { StoreLocale.displayName($0.locale) < StoreLocale.displayName($1.locale) }
    }
}

/// One text of one locale (release notes).
struct StoreLocalizedText: Identifiable, Equatable {
    let locale: String
    let text: String

    var id: String { locale }
}

@MainActor
final class StoreReleaseDetailViewModel: StoreReleaseDetailViewModelProtocol {

    let uiState: StoreReleaseDetailUiState
    private let resolver: StoresLinkResolver
    private let legacy: StoresLegacyStore

    init(release: StoreRelease, app: StoreApp, account: AccountModel, storage: PersistentStorable? = nil) {
        let store: PersistentStorable = storage ?? SwiftDataStorable.shared
        self.uiState = StoreReleaseDetailUiState(release: release, app: app, account: account)
        self.resolver = StoresLinkResolver(storage: store)
        self.legacy = StoresLegacyStore(storage: store)
    }

    func manageRoute() async -> HomeRoute {
        switch uiState.release.origin.provider {
        case .googlePlay:
            return await resolver.route(for: uiState.release, app: uiState.app, account: uiState.account)
        case .apple, .firebase, .github, .gitlab, .azureDevOps:
            return .appDetail(app: await legacy.appModelForLinks(of: uiState.app), account: uiState.account)
        }
    }
}

// MARK: - View

struct StoreReleaseDetailView<ViewModel: StoreReleaseDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var release: StoreRelease { viewModel.uiState.release }

    var body: some View {
        List {
            buildSummarySection()
            buildRolloutSection()
            buildNotesSection()
            buildStoreSection()
            if viewModel.uiState.canManage {
                Section {
                    StackTrackedButton(viewModel.uiState.manageButton, on: .storeReleaseDetail) {
                        Task { homeCoordinator.push(await viewModel.manageRoute()) }
                    } label: {
                        Label(viewModel.uiState.manageTitle, systemImage: viewModel.uiState.manageIcon)
                    }
                }
            }
        }
        .navigationTitle(release.versionName ?? String(localized: "Untitled release", comment: "Stores release row: a release without a version name."))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.storeReleaseDetail)
    }

    private func buildSummarySection() -> some View {
        Section {
            LabeledContent(String(localized: "Status")) {
                StackCapsuleBadge(title: release.status.displayName, color: release.status.color)
            }
            StoreDetailRow(title: String(localized: "Channel", comment: "Stores release detail: production or the testing track."), value: release.channel.displayName)
            StoreDetailRow(title: String(localized: "Platform"), value: release.platform.flatMap { $0 == .unknown ? nil : $0.displayName })
            StoreDetailRow(title: String(localized: "Builds", comment: "Stores app menu: the app's uploaded builds (App Store builds, Google Play app bundles)."), value: release.buildNumbers.isEmpty ? nil : release.buildNumbers.joined(separator: ", "))
            StoreDetailRow(title: String(localized: "Created"), value: release.createdDate?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: .app)))
        }
    }

    @ViewBuilder
    private func buildRolloutSection() -> some View {
        if let rollout = release.rollout {
            Section {
                StoreDetailRow(title: String(localized: "Users", comment: "Stores release detail: share of users the rollout reaches."), value: rollout.percentText)
                StoreDetailRow(title: String(localized: "Day", comment: "Stores release detail: day of the App Store phased release."), value: rollout.phase.map { String(localized: "\($0) of 7") })
                StoreDetailRow(title: String(localized: "State", comment: "Stores release detail: whether the rollout runs or is paused."), value: rollout.isPaused ? String(localized: "Paused") : String(localized: "Active"))
            } header: {
                Text("Rollout", comment: "Stores release detail: the staged rollout / phased release section.")
            }
        }
    }

    @ViewBuilder
    private func buildNotesSection() -> some View {
        let notes = viewModel.uiState.notes
        if !notes.isEmpty {
            Section {
                ForEach(notes) { note in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(StoreLocale.displayName(note.locale))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(note.text)
                            .font(.subheadline)
                            .textSelection(.enabled)
                    }
                }
            } header: {
                Text("Release Notes")
            }
        }
    }

    /// The store's own words: its raw state and extras (`details`).
    @ViewBuilder
    private func buildStoreSection() -> some View {
        switch release.details {
        case .appStore(let details):
            Section {
                StoreDetailRow(title: String(localized: "App Store State", comment: "Stores release detail: the raw App Store Connect state."), value: details.rawState ?? details.appVersionState)
                StoreDetailRow(title: String(localized: "Release Type"), value: details.releaseType)
                StoreDetailRow(title: String(localized: "Copyright"), value: details.copyright)
                StoreDetailRow(title: String(localized: "Phased Release"), value: details.phasedReleaseState)
            } header: {
                Text(verbatim: ServiceRegistry.descriptor(for: .apple).displayName)
            }
        case .googlePlay(let details):
            Section {
                StoreDetailRow(title: String(localized: "Track", comment: "Stores release detail: the Google Play track name."), value: details.track)
                StoreDetailRow(title: String(localized: "Google Play Status", comment: "Stores release detail: the raw Google Play release status."), value: details.rawStatus)
                StoreDetailRow(title: String(localized: "Lifecycle", comment: "Stores release detail: the raw Google Play release lifecycle state."), value: details.rawLifecycleState)
                StoreDetailRow(title: String(localized: "Update Priority", comment: "Stores release detail: Google Play in-app update priority."), value: details.inAppUpdatePriority.map(String.init))
                StoreDetailRow(title: String(localized: "Countries", comment: "Stores release detail: Google Play country targeting."), value: details.countryTargeting.map { targeting in
                    targeting.countries.joined(separator: ", ") + (targeting.includeRestOfWorld ? " + " + String(localized: "Rest of world") : "")
                })
            } header: {
                Text(verbatim: ServiceRegistry.descriptor(for: .googlePlay).displayName)
            }
        case nil:
            EmptyView()
        }
    }
}
