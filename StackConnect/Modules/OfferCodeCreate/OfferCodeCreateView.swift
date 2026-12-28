import SwiftUI

// MARK: - Factory

@MainActor
struct OfferCodeCreateViewFactory {
    /// The new offer form, presented as a sheet. `onCreated` gets the new
    /// offer and its subscription id; the presenter closes the sheet.
    static func build(
        appId: String,
        account: AccountModel,
        subscriptions: [OfferCodeSubscriptionModel],
        onCreated: @escaping (OfferCodeModel, String) -> Void
    ) -> some View {
        OfferCodeCreateEntryView(appId: appId, account: account, subscriptions: subscriptions, onCreated: onCreated)
    }
}

// MARK: - Entry

private struct OfferCodeCreateEntryView: View {
    @StateObject private var viewModel: OfferCodeCreateViewModel
    let onCreated: (OfferCodeModel, String) -> Void

    init(
        appId: String,
        account: AccountModel,
        subscriptions: [OfferCodeSubscriptionModel],
        onCreated: @escaping (OfferCodeModel, String) -> Void
    ) {
        _viewModel = StateObject(wrappedValue: OfferCodeCreateViewModel(
            appId: appId,
            account: account,
            subscriptions: subscriptions
        ))
        self.onCreated = onCreated
    }

    var body: some View {
        OfferCodeCreateView(viewModel: viewModel, onCreated: onCreated)
    }
}

// MARK: - View

/// "New Offer": a free offer code (plan D2, free only in v1) on one of the
/// app's subscriptions.
struct OfferCodeCreateView<ViewModel: OfferCodeCreateViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let onCreated: (OfferCodeModel, String) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let error = viewModel.uiState.error {
                    StackInlineErrorSection(
                        message: error,
                        reportContext: ErrorReportContext(screen: Self.title, account: viewModel.uiState.account)
                    )
                }
                buildSubscriptionSection()
                buildNameSection()
                buildDurationSection()
                buildEligibilitySection()
                buildStackingSection()
            }
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(.offerCodeCreate)
            .disabled(viewModel.uiState.isCreating)
            .interactiveDismissDisabled(viewModel.uiState.isCreating)
            .toolbar { buildToolbar() }
        }
        .stackFormSheet()
    }

    static var title: String {
        String(localized: "New Offer", comment: "Offer codes: title of the new offer form.")
    }

    // MARK: - Sections

    @ViewBuilder
    private func buildSubscriptionSection() -> some View {
        if viewModel.uiState.subscriptions.count > 1 {
            Section {
                Picker(String(localized: "Subscription", comment: "Offer codes: picker of the subscription the new offer is for."), selection: $viewModel.uiState.subscriptionId) {
                    ForEach(viewModel.uiState.subscriptions) { subscription in
                        Text(subscription.displayName).tag(subscription.id)
                    }
                }
            }
        } else if let subscription = viewModel.uiState.subscriptions.first {
            Section {
                LabeledContent(String(localized: "Subscription", comment: "Offer codes: picker of the subscription the new offer is for."), value: subscription.displayName)
            }
        }
    }

    private func buildNameSection() -> some View {
        Section {
            TextField(String(localized: "Offer Name", comment: "Offer codes: placeholder of the new offer's reference name."), text: $viewModel.uiState.name)
                .autocorrectionDisabled()
                .accessibilityIdentifier("offerCodeCreate.name")
        } header: {
            Text(String(localized: "Reference Name", comment: "Offer codes: header of the new offer's name field."))
        } footer: {
            if viewModel.uiState.isNameTooLong {
                Text(String(localized: "Use up to \(OfferCodeCreateUiState.nameLimit) characters.", comment: "Offer codes: the offer name is too long."))
                    .foregroundStyle(.red)
            } else {
                Text(String(localized: "Only you see this name, in App Store Connect and here.", comment: "Offer codes: footer of the new offer's name field."))
            }
        }
    }

    private func buildDurationSection() -> some View {
        Section {
            Picker(String(localized: "Duration", comment: "Offer codes: picker of how long the free offer lasts."), selection: $viewModel.uiState.duration) {
                ForEach(OfferCodeFreeDuration.allCases, id: \.self) { duration in
                    Text(duration.title).tag(duration)
                }
            }
        } header: {
            Text(OfferCodeOfferMode.freeTrial.title)
        } footer: {
            Text(String(localized: "Subscribers pay nothing during this time, then the subscription renews at its regular price. The offer is available in every country or region of the subscription.", comment: "Offer codes: footer of the free offer's duration."))
        }
    }

    private func buildEligibilitySection() -> some View {
        Section {
            ForEach(OfferCodeEligibility.allCases, id: \.self) { eligibility in
                Button {
                    viewModel.toggle(eligibility)
                } label: {
                    StackSelectableRow(
                        title: eligibility.title,
                        isSelected: viewModel.uiState.eligibilities.contains(eligibility)
                    )
                }
            }
        } header: {
            Text(String(localized: "Customer Eligibility", comment: "Offer codes: header of who can redeem the offer."))
        } footer: {
            if viewModel.uiState.eligibilities.isEmpty {
                Text(String(localized: "Choose at least one.", comment: "Offer codes: no customer eligibility is selected."))
                    .foregroundStyle(.red)
            }
        }
    }

    private func buildStackingSection() -> some View {
        Section {
            Picker(String(localized: "Introductory Offer", comment: "Offer codes: picker of how the code combines with an introductory offer."), selection: $viewModel.uiState.stacking) {
                ForEach(OfferCodeStacking.allCases, id: \.self) { stacking in
                    Text(stacking.title).tag(stacking)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } header: {
            Text(String(localized: "Introductory Offer", comment: "Offer codes: picker of how the code combines with an introductory offer."))
        } footer: {
            Text(String(localized: "For people still eligible for the subscription's introductory offer.", comment: "Offer codes: footer of the introductory offer choice."))
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .offerCodeCreate) {
                dismiss()
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if viewModel.uiState.isCreating {
                ProgressView()
            } else {
                Button(String(localized: "Create")) {
                    Task {
                        let subscriptionId = viewModel.uiState.subscriptionId
                        if let offer = await viewModel.create() {
                            onCreated(offer, subscriptionId)
                        }
                    }
                }
                .disabled(!viewModel.uiState.canCreate)
                .accessibilityIdentifier("offerCodeCreate.create")
            }
        }
    }
}
