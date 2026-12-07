import SwiftUI

// MARK: - Factory

@MainActor
struct StoreListingsViewFactory {
    static func build(app: StoreApp, account: AccountModel) -> some View {
        StoreListingsEntry(app: app, account: account)
    }
}

private struct StoreListingsEntry: View {
    let app: StoreApp
    @StateObject private var viewModel: StoreSectionViewModel<StoreListing>

    init(app: StoreApp, account: AccountModel) {
        self.app = app
        _viewModel = StateObject(wrappedValue: StoreSectionViewModels.listings(app: app, account: account))
    }

    var body: some View {
        StoreListingsView(viewModel: viewModel, app: app)
    }
}

// MARK: - View

/// The store text of an app, one row per locale.
struct StoreListingsView<ViewModel: StoreSectionViewModelProtocol>: View where ViewModel.Record == StoreListing {

    @ObservedObject var viewModel: ViewModel
    let app: StoreApp
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        StoreSectionScreen(
            viewModel: viewModel,
            screen: .storeListings,
            title: String(localized: "Store Listing", comment: "Stores app menu: the app's store text per language."),
            emptyTitle: String(localized: "No Store Listings", comment: "Stores listings screen: the app has no store text."),
            emptyIcon: "text.alignleft",
            emptyMessage: String(localized: "This app has no store text yet.", comment: "Stores listings screen empty state."),
            footer: StoreSectionFooter.playEditNote(for: app.origin.provider)
        ) {
            ForEach(viewModel.uiState.groups) { group in
                Section {
                    ForEach(group.records) { listing in
                        buildRow(listing)
                    }
                } header: {
                    // One set: "Languages". App Store Connect apps on several
                    // platforms: one section per platform's version.
                    if let title = group.title {
                        Text(title)
                    } else {
                        Text("Languages")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func buildRow(_ listing: StoreListing) -> some View {
        StackTrackedButton(.storeListing, on: .storeListings) {
            Task {
                if let route = await viewModel.route(for: listing) { homeCoordinator.push(route) }
            }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(StoreLocale.displayName(listing.locale))
                        .font(.body)
                        .fontWeight(.medium)
                    if let title = listing.title {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text(listing.locale)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.primary)
    }
}

// MARK: - Detail

@MainActor
struct StoreListingDetailViewFactory {
    static func build(listing: StoreListing, app: StoreApp, account: AccountModel) -> some View {
        StoreListingDetailView(
            listing: listing,
            app: app,
            account: account,
            resolver: StoresLinkResolver(storage: SwiftDataStorable.shared)
        )
    }
}

/// One locale's store text, read-only. "Edit" opens where the text is edited
/// today: the App Store version, or Google Play's store listings.
struct StoreListingDetailView: View {

    let listing: StoreListing
    let app: StoreApp
    let account: AccountModel
    let resolver: StoresLinkResolver
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        List {
            buildTextSection(String(localized: "Name"), listing.title)
            buildTextSection(listing.origin.provider == .googlePlay ? String(localized: "Short Description") : String(localized: "Subtitle"), listing.subtitle)
            buildTextSection(listing.origin.provider == .googlePlay ? String(localized: "Full Description") : String(localized: "Description"), listing.description)
            buildTextSection(String(localized: "Keywords"), listing.keywords)
            buildTextSection(String(localized: "What's New"), listing.whatsNew)
            buildTextSection(String(localized: "Promotional Text"), listing.promotionalText)
            Section {
                StoreDetailRow(title: String(localized: "Marketing URL"), value: listing.marketingUrl)
                StoreDetailRow(title: String(localized: "Support URL"), value: listing.supportUrl)
                StoreDetailRow(title: String(localized: "Privacy Policy URL"), value: listing.details?.appStore?.privacyPolicyUrl)
                StoreDetailRow(title: String(localized: "Video"), value: listing.details?.googlePlay?.videoUrl)
            }
            if account.canEdit(.version) {
                Section {
                    StackTrackedButton(.editListing, on: .storeListingDetail) {
                        Task { homeCoordinator.push(await editRoute()) }
                    } label: {
                        Label(String(localized: "Edit"), systemImage: "pencil")
                    }
                }
            }
        }
        .navigationTitle(StoreLocale.displayName(listing.locale))
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.storeListingDetail)
    }

    private func editRoute() async -> HomeRoute {
        await resolver.editRoute(for: listing, app: app, account: account)
    }

    @ViewBuilder
    private func buildTextSection(_ title: String, _ text: String?) -> some View {
        if let text, !text.isEmpty {
            Section {
                Text(text)
                    .font(.subheadline)
                    .textSelection(.enabled)
            } header: {
                Text(title)
            }
        }
    }
}
