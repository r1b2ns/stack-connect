import SwiftUI

// MARK: - Factory

@MainActor
struct OfferCodesViewFactory {
    static func build(app: AppModel, account: AccountModel) -> some View {
        OfferCodesEntryView(app: app, account: account)
    }
}

// MARK: - Entry

private struct OfferCodesEntryView: View {
    @StateObject private var viewModel: OfferCodesViewModel

    init(app: AppModel, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: OfferCodesViewModel(app: app, account: account))
    }

    var body: some View {
        OfferCodesView(viewModel: viewModel)
    }
}

// MARK: - View

/// The subscriptions of an app and their offer codes, like App Store
/// Connect's Subscriptions › Offer Codes: one section per subscription
/// (under its group), pull to refresh, "New Offer" in the toolbar. A row
/// opens the offer detail through `HomeCoordinator`.
struct OfferCodesView<ViewModel: OfferCodesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        buildContent()
            .navigationTitle(OfferCodesCopy.title)
            .trackScreen(.offerCodes)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { buildToolbar() }
            .task {
                if !viewModel.uiState.hasLoaded {
                    await viewModel.load()
                }
            }
            .refreshable { await viewModel.refresh() }
            .onReceive(NotificationCenter.default.publisher(for: .offerCodeDidChange)) { notification in
                if let offer = notification.object as? OfferCodeModel {
                    viewModel.replace(offer)
                }
            }
            .sheet(isPresented: $viewModel.uiState.showCreate) {
                OfferCodeCreateViewFactory.build(
                    appId: viewModel.uiState.app.id,
                    account: viewModel.uiState.account,
                    subscriptions: viewModel.uiState.subscriptions
                ) { offer, subscriptionId in
                    viewModel.didCreate(offer, subscriptionId: subscriptionId)
                }
            }
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    private func buildContent() -> some View {
        List {
            if viewModel.uiState.isLoading && viewModel.uiState.groups.isEmpty {
                buildLoadingRow()
            } else if let error = viewModel.uiState.error, viewModel.uiState.groups.isEmpty {
                StackErrorContentView(
                    message: error,
                    reportContext: reportContext,
                    onRetry: { Task { await viewModel.refresh() } }
                )
                .listRowBackground(Color.clear)
            } else if viewModel.uiState.hasLoaded && viewModel.uiState.subscriptions.isEmpty {
                buildNoSubscriptionsState()
            } else {
                if let error = viewModel.uiState.error {
                    StackInlineErrorSection(message: error, reportContext: reportContext)
                }
                buildSections()
            }
        }
    }

    private var reportContext: ErrorReportContext {
        ErrorReportContext(
            screen: OfferCodesCopy.title,
            account: viewModel.uiState.account,
            appName: viewModel.uiState.app.name,
            appIdentifier: viewModel.uiState.app.bundleId
        )
    }

    private func buildLoadingRow() -> some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    private func buildNoSubscriptionsState() -> some View {
        ContentUnavailableView {
            Label(String(localized: "No Subscriptions", comment: "Offer codes: empty state title when the app has no auto-renewable subscriptions."), systemImage: "creditcard")
        } description: {
            Text(String(localized: "Offer codes are for auto-renewable subscriptions. Create a subscription in App Store Connect first.", comment: "Offer codes: empty state description when the app has no auto-renewable subscriptions."))
        }
        .listRowBackground(Color.clear)
    }

    private func buildSections() -> some View {
        ForEach(viewModel.uiState.sections) { section in
            Section {
                if section.offers.isEmpty {
                    Text(String(localized: "No offers yet", comment: "Offer codes: placeholder row of a subscription without offers."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(section.offers) { offer in
                        buildRow(offer, subscription: section.subscription)
                    }
                }
            } header: {
                Text(OfferCodesCopy.sectionTitle(group: section.group, subscription: section.subscription))
            }
        }
    }

    private func buildRow(_ offer: OfferCodeModel, subscription: OfferCodeSubscriptionModel) -> some View {
        StackTrackedButton(.offerCodeItem, on: .offerCodes) {
            homeCoordinator.navigateToOfferCodeDetail(
                offer: offer,
                subscription: subscription,
                appId: viewModel.uiState.app.id,
                account: viewModel.uiState.account
            )
        } label: {
            StackActivatableRow(
                title: offer.displayName,
                details: OfferCodesCopy.details(of: offer),
                isActive: offer.isActive
            )
        }
        .foregroundStyle(.primary)
        .accessibilityIdentifier("offerCodes.offer.\(offer.id)")
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        if viewModel.uiState.canManage {
            ToolbarItem(placement: .primaryAction) {
                StackTrackedButton(.newOffer, on: .offerCodes) {
                    viewModel.presentCreate()
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(!viewModel.uiState.canCreate)
                .accessibilityLabel(String(localized: "New Offer", comment: "Offer codes: toolbar button that opens the new offer form."))
                .accessibilityIdentifier("offerCodes.newOffer")
            }
        }
    }
}

// MARK: - Copy

/// Texts shared by the offer code screens.
enum OfferCodesCopy {

    static var title: String {
        String(localized: "Offer Codes", comment: "Offer codes: App Detail row and screen title (subscription offer codes).")
    }

    /// "Premium › Monthly", or the subscription alone when the group is unnamed.
    static func sectionTitle(group: OfferCodeSubscriptionGroupModel, subscription: OfferCodeSubscriptionModel) -> String {
        guard let name = group.name, !name.isEmpty else { return subscription.displayName }
        return "\(name) › \(subscription.displayName)"
    }

    /// The secondary lines of an offer row: type and duration, eligibility,
    /// number of codes.
    static func details(of offer: OfferCodeModel) -> [String] {
        [offer.summary, offer.eligibilitySummary, codeCount(of: offer)].compactMap { $0 }
    }

    /// "120 codes", or `nil` when App Store Connect didn't say.
    static func codeCount(of offer: OfferCodeModel) -> String? {
        guard let total = offer.totalNumberOfCodes else { return nil }
        return String(localized: "\(total) codes", comment: "Offer codes: how many codes an offer has (custom code redemptions and one-time-use codes).")
    }
}
