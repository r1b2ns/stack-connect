import SwiftUI

// MARK: - Factory

@MainActor
struct HomeViewFactory {
    /// The Home stack driven by `coordinator`: the Accounts tab of the
    /// compact-width root (`RootTabView`) builds `HomeView` the same way.
    static func build<ViewModel: HomeViewModelProtocol>(viewModel: ViewModel, coordinator: HomeCoordinator) -> some View {
        HomeView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

struct HomeView<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    @State private var isCustomizingWidgets = false

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            HomeContentList(viewModel: viewModel, showsBanners: true, isCustomizingWidgets: $isCustomizingWidgets)
            .navigationTitle("StackConnect")
            .trackScreen(.home)
            .homeNavigationDestinations()
            .homePresentations(viewModel: viewModel)
            .toolbar { HomeCustomizeWidgetsToolbarItem(isCustomizingWidgets: $isCustomizingWidgets) }
            .refreshable { await viewModel.refresh() }
            .task {
                viewModel.triggerSync()
                await viewModel.loadDashboard()
            }
            .sheet(isPresented: $isCustomizingWidgets) {
                CustomizeWidgetsView(viewModel: viewModel)
            }
            .homeAddAccountPresentation(coordinator: coordinator)
        }
        .pushSubscriptionGate(coordinator)
    }
}

// MARK: - Content

/// The Home's list: banners (optional), the Accounts card (flag `projects`
/// OFF; ON, the Projects card, whose list holds the Accounts card) or the
/// no-accounts call to action, and the widgets. The root of the Apps tab
/// shows it whole; "All apps and accounts" (pushed from Today, flag
/// `today`) shows it without the banners, which stay on Today.
struct HomeContentList<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let showsBanners: Bool
    @Binding var isCustomizingWidgets: Bool
    @EnvironmentObject private var coordinator: HomeCoordinator

    var body: some View {
        List {
            if showsBanners {
                HomeReconnectingTip(appleIds: viewModel.uiState.reconnectingAppleIds)
                HomeSyncBanner(syncState: viewModel.uiState.syncState)
                HomeSignInAgainBanner(viewModel: viewModel)
                HomeAgreementsBanners(viewModel: viewModel)
                HomeTipCard(viewModel: viewModel) {
                    coordinator.navigateToTipJar()
                }
            }
            buildAccountsSection()
            buildProjectsSection()
            buildWidgetsSection()
        }
        .overlay {
            // Apple's empty-list pattern: with nothing else in the List,
            // the card is centered in the visible area. The List stays, so
            // pull-to-refresh and the large title keep working.
            if viewModel.uiState.showsCenteredFirstAccountPrompt {
                buildAddAccountEmptyState()
                    // The in-list card's width: the grouped section's
                    // margin plus the row's, so the message wraps the same.
                    .scenePadding(.horizontal)
                    .padding(.horizontal)
            }
        }
        // An empty List drops the grouped background: keep the Home's grey
        // (light and dark) behind the centered card.
        .scrollContentBackground(viewModel.uiState.showsCenteredFirstAccountPrompt ? .hidden : .automatic)
        .background {
            if viewModel.uiState.showsCenteredFirstAccountPrompt {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()
            }
        }
    }

    // MARK: - Widgets Section

    @ViewBuilder
    private func buildWidgetsSection() -> some View {
        if viewModel.uiState.showsWidgetsEmptyState {
            Section {
                HomeWidgetsEmptyState {
                    isCustomizingWidgets = true
                }
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowSeparator(.hidden)
            }
            .listRowBackground(Color.clear)
        } else if !viewModel.uiState.widgets.isEmpty {
            Section {
                ForEach(viewModel.uiState.widgets, id: \.id) { widget in
                    HomeWidgetContainerView(widget: widget)
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowSeparator(.hidden)
                }
            }
            .listRowBackground(Color.clear)
        }
    }

    // MARK: - Accounts Section

    /// The Accounts card (Summary style): opens the unified accounts list,
    /// every store grouped and searchable. With no account yet, the
    /// "Connect Your Accounts" empty state takes its place. With flag
    /// `projects` ON the card moves to the top of the projects list (the
    /// Projects card below opens it), so it isn't shown here.
    @ViewBuilder
    private func buildAccountsSection() -> some View {
        if viewModel.uiState.showsCenteredFirstAccountPrompt {
            // Shown in the List's overlay instead.
            EmptyView()
        } else if viewModel.uiState.showsAddAccountEmptyState {
            Section {
                buildAddAccountEmptyState()
                    .listRowBackground(Color.clear)
            }
        } else if viewModel.uiState.showsAccountsCard {
            Section {
                StackTrackedButton(.accounts, on: .home) {
                    coordinator.navigateToAccountsList()
                } label: {
                    StackAccountsSummaryView(summary: viewModel.uiState.accountsSummary)
                }
                .foregroundStyle(.primary)
                // UI tests: opens the accounts list (flag `projects` OFF).
                .accessibilityIdentifier("home.accounts")
            }
        }
    }

    // MARK: - Projects Section

    /// The Projects card (flag `projects`, live), in the Accounts card's
    /// place: opens the projects list, whose first row is the Accounts card.
    @ViewBuilder
    private func buildProjectsSection() -> some View {
        if viewModel.uiState.showsProjects {
            Section {
                StackTrackedButton(.projects, on: .home) {
                    coordinator.navigateToProjectsList()
                } label: {
                    StackSummaryRow(
                        systemName: StackProjectCopy.systemImage,
                        color: StackProjectCopy.color,
                        title: StackProjectCopy.title,
                        countText: StackProjectCopy.projectCount(viewModel.uiState.projectCount)
                    )
                }
                .foregroundStyle(.primary)
                .accessibilityIdentifier("home.projects")
            }
        }
    }

    /// "Connect Your Accounts" (`FirstAccountPrompt`): opens the wizard's
    /// Type step. Centered in the List's overlay when it is the Home's only
    /// content (`showsCenteredFirstAccountPrompt`); otherwise a row under
    /// the banners, so nothing overlaps.
    private func buildAddAccountEmptyState() -> some View {
        StackFirstAccountCTA {
            coordinator.presentAddAccount(viewModel.addFirstAccount())
        }
    }
}

// MARK: - Toolbar

/// The Home's "Customize Widgets" toolbar button.
struct HomeCustomizeWidgetsToolbarItem: ToolbarContent {

    @Binding var isCustomizingWidgets: Bool

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            StackTrackedButton(.customizeWidgets, on: .home) {
                isCustomizingWidgets = true
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .accessibilityLabel(String(localized: "Customize Widgets"))
        }
    }
}

// MARK: - Agreement Share Activity Items

extension AgreementSharePayload {

    /// Activity items for the "ask the Account Holder" share sheet: the message
    /// text, with the recipient ("Name <email>") as the share sheet's header title
    /// and a subject for Mail. View-layer mapping (UIKit), kept out of the ViewModel.
    var shareActivityItems: [Any] {
        let icon = UIImage(systemName: "person.crop.circle.badge.exclamationmark.fill")?
            .applyingSymbolConfiguration(UIImage.SymbolConfiguration(pointSize: 60))?
            .withTintColor(.systemOrange, renderingMode: .alwaysOriginal)
        return [
            StackShareTextItemSource(
                text: message.text,
                subject: message.subject,
                previewTitle: message.recipientTitle,
                previewURL: message.url,
                previewIcon: icon
            )
        ]
    }
}

