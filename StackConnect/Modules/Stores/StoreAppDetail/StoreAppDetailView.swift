import SwiftUI

// MARK: - Factory

@MainActor
struct StoreAppDetailViewFactory {
    static func build(app: StoreApp, account: AccountModel) -> some View {
        StoreAppDetailEntry(app: app, account: account)
    }
}

// MARK: - Entry

private struct StoreAppDetailEntry: View {
    @StateObject private var viewModel: StoreAppDetailViewModel

    init(app: StoreApp, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: StoreAppDetailViewModel(app: app, account: account))
    }

    var body: some View {
        StoreAppDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// One app of a store account: its sections (from the service's
/// `StoreCapability` set), then the store-only sections, which open the
/// store's own screens where every write lives.
struct StoreAppDetailView<ViewModel: StoreAppDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var app: StoreApp { viewModel.uiState.app }

    var body: some View {
        buildContent()
            .navigationTitle(app.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .task { await viewModel.load() }
            .toast(message: $viewModel.uiState.toastMessage)
            .trackScreen(.storeAppDetail)
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.isAppInScope {
            List {
                buildHeaderSection()
                buildMenuSection()
                buildStoreSection()
                buildSigningSection()
            }
        } else {
            ContentUnavailableView {
                Label(String(localized: "App Unavailable"), systemImage: "lock.fill")
            } description: {
                Text("This app isn't included in the apps shared with this account.")
            }
        }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            HStack(spacing: 16) {
                // The app's own icon, like its list row; the store tile
                // stands in until (or unless) one is cached.
                StackAppIcon(url: viewModel.uiState.iconURL, size: 64, cornerRadius: 14) {
                    StackIconTile(systemName: app.descriptor.iconName, color: app.descriptor.color, size: 64, font: .title2)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(app.name)
                        .font(.title3)
                        .fontWeight(.semibold)

                    HStack(spacing: 4) {
                        Text(app.identifier)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        CopyButton(text: app.identifier)
                    }

                    Text(headerLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let release = viewModel.uiState.headline {
                        StackStatusLine(color: release.status.color, text: release.status.displayName, detail: release.displayVersion)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    /// "App Store Connect · iOS · macOS".
    private var headerLine: String {
        [app.descriptor.displayName, viewModel.uiState.platformsText].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - Menu

    @ViewBuilder
    private func buildMenuSection() -> some View {
        if !viewModel.uiState.sections.isEmpty {
            Section {
                ForEach(viewModel.uiState.sections) { section in
                    StackTrackedButton(section.analyticsButton, on: .storeAppDetail) {
                        homeCoordinator.push(viewModel.route(for: section))
                    } label: {
                        StackListRow(icon: section.icon, iconColor: section.color, title: section.title)
                    }
                    .foregroundStyle(.primary)
                }
            } header: {
                Text("App", comment: "Stores app detail: header of the sections every store has.")
            }
        }
    }

    @ViewBuilder
    private func buildStoreSection() -> some View {
        let links = viewModel.uiState.appLinks
        if !links.isEmpty {
            Section {
                ForEach(links) { link in
                    buildLinkRow(link)
                }
                if app.origin.provider == .googlePlay, let url = URL(string: "https://play.google.com/console") {
                    Link(String(localized: "Open Play Console"), destination: url)
                        .trackOpenURL(.openPlayConsole, on: .storeAppDetail)
                }
            } header: {
                Text(app.descriptor.displayName)
            } footer: {
                Text(storeFooter)
            }
        }
    }

    private var storeFooter: String {
        switch app.origin.provider {
        case .googlePlay:
            return String(localized: "New releases, rollouts and store listing edits stay in the Google Play screens. Opening Tracks or App Details briefly opens a Play edit.", comment: "Stores app detail footer, Google Play section.")
        default:
            return String(localized: "Submissions, phased releases and metadata edits stay in the App Store Connect screens.", comment: "Stores app detail footer, App Store Connect section.")
        }
    }

    @ViewBuilder
    private func buildSigningSection() -> some View {
        let links = viewModel.uiState.signingLinks
        if !links.isEmpty {
            Section {
                ForEach(links) { link in
                    buildLinkRow(link)
                }
            } header: {
                Text("Signing", comment: "Stores app detail: certificates, identifiers, profiles and devices of the account.")
            }
        }
    }

    private func buildLinkRow(_ link: StoreLink) -> some View {
        StackTrackedButton(link.analyticsButton, on: .storeAppDetail) {
            Task { homeCoordinator.push(await viewModel.route(for: link)) }
        } label: {
            StackListRow(icon: link.icon, iconColor: link.color, title: link.title)
        }
        .foregroundStyle(.primary)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                StackTrackedButton(.favorite, on: .storeAppDetail) {
                    Task { await viewModel.toggleFavorite() }
                } label: {
                    Label(viewModel.uiState.isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                          systemImage: viewModel.uiState.isFavorite ? "star.slash" : "star")
                }
                StackTrackedButton(viewModel.uiState.isArchived ? .unarchive : .archive, on: .storeAppDetail) {
                    Task { await viewModel.toggleArchive() }
                } label: {
                    Label(viewModel.uiState.isArchived ? String(localized: "Unarchive") : String(localized: "Archive"),
                          systemImage: viewModel.uiState.isArchived ? "tray.and.arrow.up" : "archivebox")
                }
            } label: {
                Image(systemName: viewModel.uiState.isFavorite ? "star.fill" : "ellipsis.circle")
            }
            .accessibilityLabel(String(localized: "More"))
        }
    }
}
