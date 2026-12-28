import SwiftUI

// MARK: - Factory

@MainActor
struct OfferCodeDetailViewFactory {
    static func build(
        offer: OfferCodeModel,
        subscription: OfferCodeSubscriptionModel,
        appId: String,
        account: AccountModel
    ) -> some View {
        OfferCodeDetailEntryView(offer: offer, subscription: subscription, appId: appId, account: account)
    }
}

// MARK: - Entry

private struct OfferCodeDetailEntryView: View {
    @StateObject private var viewModel: OfferCodeDetailViewModel

    init(offer: OfferCodeModel, subscription: OfferCodeSubscriptionModel, appId: String, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: OfferCodeDetailViewModel(
            offer: offer,
            subscription: subscription,
            appId: appId,
            account: account
        ))
    }

    var body: some View {
        OfferCodeDetailView(viewModel: viewModel)
    }
}

// MARK: - View

/// One subscription offer: what it gives, its custom codes (one code many
/// people can redeem, for a public post) and its one-time-use batches (one
/// code per friend, plan D8). Every
/// deactivation is irreversible and confirmed first (D9).
struct OfferCodeDetailView<ViewModel: OfferCodeDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.analytics) private var analytics

    private let screen = AnalyticsScreen.offerCodeDetail

    var body: some View {
        buildContent()
            .navigationTitle(viewModel.uiState.offer.displayName)
            .trackScreen(screen)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                if !viewModel.uiState.hasLoaded {
                    await viewModel.load()
                }
            }
            .refreshable { await viewModel.refresh() }
            .disabled(viewModel.uiState.isDeactivating)
            .overlay {
                if viewModel.uiState.preparingShareBatchId != nil || viewModel.uiState.isDeactivating {
                    StackFeedbackSharePreparingView()
                }
            }
            .stackConfirmationAlert(
                presenting: viewModel.uiState.pendingDeactivation,
                confirmation: \.confirmation,
                isPresented: Binding(
                    get: { viewModel.uiState.pendingDeactivation != nil },
                    set: { if !$0 { viewModel.uiState.pendingDeactivation = nil } }
                )
            ) { target in
                Task { await viewModel.deactivate(target) }
            }
            .stackErrorAlert(
                String(localized: "Couldn't Deactivate", comment: "Offer codes: title of the alert when a deactivation failed."),
                error: $viewModel.uiState.actionError,
                on: screen
            )
            .stackErrorAlert(
                String(localized: "Share Failed", comment: "TestFlight feedback: title of the alert shown when preparing a share (zip or screenshot) failed."),
                error: $viewModel.uiState.shareError,
                on: screen
            )
            .stackShareSheet(
                item: $viewModel.uiState.shareItem,
                activityItems: { [$0.fileURL] },
                onCompletion: { _ in viewModel.shareDidFinish() }
            )
            .sheet(isPresented: $viewModel.uiState.showCustomCodeForm) {
                OfferCodeCustomCodeFormSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $viewModel.uiState.showBatchForm) {
                OfferCodeBatchFormSheet(viewModel: viewModel)
            }
            .toast(message: $viewModel.uiState.toastMessage)
    }

    // MARK: - Content

    private func buildContent() -> some View {
        List {
            buildOfferSection()
            if let error = viewModel.uiState.error {
                StackInlineErrorSection(
                    message: error,
                    reportContext: ErrorReportContext(screen: viewModel.uiState.offer.displayName, account: viewModel.uiState.account)
                )
            }
            buildCustomCodesSection()
            buildBatchesSection()
            buildDeactivateOfferSection()
        }
    }

    // MARK: - Offer

    private func buildOfferSection() -> some View {
        let offer = viewModel.uiState.offer
        return Section {
            LabeledContent(String(localized: "Subscription", comment: "Offer codes: picker of the subscription the new offer is for."), value: viewModel.uiState.subscription.displayName)
            if let summary = offer.summary {
                LabeledContent(String(localized: "Offer", comment: "Offer codes: label of the offer's type and duration in the offer detail."), value: summary)
            }
            if let eligibility = offer.eligibilitySummary {
                LabeledContent(String(localized: "Customer Eligibility", comment: "Offer codes: header of who can redeem the offer."), value: eligibility)
            }
            if let stacking = offer.offerEligibility {
                LabeledContent(String(localized: "Introductory Offer", comment: "Offer codes: picker of how the code combines with an introductory offer."), value: stacking.title)
            }
            LabeledContent(String(localized: "Status", comment: "Offer codes: label of whether the offer is active.")) {
                StackToneBadge(title: StackActivatableRow.stateTitle(isActive: offer.isActive), tone: offer.isActive ? .positive : .neutral)
            }
            if let count = OfferCodesCopy.codeCount(of: offer) {
                LabeledContent(String(localized: "Codes", comment: "Offer codes: label of how many codes the offer has."), value: count)
            }
        }
    }

    // MARK: - Custom codes

    private func buildCustomCodesSection() -> some View {
        Section {
            if viewModel.uiState.isLoading && !viewModel.uiState.hasLoaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if viewModel.uiState.customCodes.isEmpty {
                Text(String(localized: "No custom codes yet", comment: "Offer codes: placeholder when the offer has no custom codes."))
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.uiState.customCodes) { code in
                buildCustomCodeRow(code)
            }
            if viewModel.uiState.canAddCodes {
                StackTrackedButton(.newCustomCode, on: screen) {
                    viewModel.presentCustomCodeForm()
                } label: {
                    Label(String(localized: "New Custom Code", comment: "Offer codes: button that opens the custom code form."), systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("offerCodeDetail.newCustomCode")
            }
        } header: {
            Text(String(localized: "Custom Codes", comment: "Offer codes: section of readable codes that can be redeemed several times."))
        } footer: {
            Text(String(localized: "One code you choose. Many people can use it, up to its limit. Good for a public post. Anyone who has the code can redeem it.", comment: "Offer codes: footer of the custom codes section."))
        }
    }

    private func buildCustomCodeRow(_ code: OfferCodeCustomCodeModel) -> some View {
        let shareText = viewModel.shareText(for: code)
        return HStack(spacing: 12) {
            StackActivatableRow(
                title: code.code ?? code.id,
                details: OfferCodeDetailCopy.details(of: code),
                isActive: code.isActive,
                isMonospaced: true
            )
            if code.isActive, let shareText {
                ShareLink(item: shareText) {
                    Image(systemName: "square.and.arrow.up")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Share"))
                .simultaneousGesture(TapGesture().onEnded {
                    analytics.track(.buttonTap(.shareOfferCode, on: screen))
                })
            }
        }
        .contextMenu {
            if let value = code.code {
                Button {
                    UIPasteboard.general.string = value
                } label: {
                    Label(String(localized: "Copy"), systemImage: "doc.on.doc")
                }
            }
            if code.isActive, let shareText {
                ShareLink(item: shareText) {
                    Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                }
            }
            if code.isActive && viewModel.uiState.canManage {
                buildDeactivateButton(.customCode(code))
            }
        }
        .swipeActions(edge: .trailing) {
            if code.isActive && viewModel.uiState.canManage {
                buildDeactivateButton(.customCode(code))
                    .tint(.red)
            }
        }
    }

    // MARK: - Batches

    private func buildBatchesSection() -> some View {
        Section {
            if viewModel.uiState.hasLoaded && viewModel.uiState.batches.isEmpty {
                Text(String(localized: "No one-time codes yet", comment: "Offer codes: placeholder when the offer has no one-time-use code batches."))
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.uiState.batches) { batch in
                buildBatchRow(batch)
            }
            if viewModel.uiState.canAddCodes {
                StackTrackedButton(.generateOneTimeCodes, on: screen) {
                    viewModel.presentBatchForm()
                } label: {
                    Label(String(localized: "Generate One-Time Codes", comment: "Offer codes: button that opens the one-time-use batch form."), systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("offerCodeDetail.generateCodes")
            }
        } header: {
            Text(String(localized: "One-Time Codes", comment: "Offer codes: section of batches of codes that each work once."))
        } footer: {
            Text(OfferCodeDetailCopy.batchLimits)
        }
    }

    private func buildBatchRow(_ batch: OfferCodeBatchModel) -> some View {
        Button {
            Task { await viewModel.shareBatch(batch) }
        } label: {
            HStack(spacing: 12) {
                StackActivatableRow(
                    title: OfferCodeDetailCopy.batchTitle(batch),
                    details: OfferCodeDetailCopy.details(of: batch),
                    isActive: batch.isActive
                )
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityHint(Text(String(localized: "Shares the codes as a CSV file", comment: "Offer codes: VoiceOver hint of a batch row.")))
        .swipeActions(edge: .trailing) {
            if batch.isActive && viewModel.uiState.canManage {
                buildDeactivateButton(.batch(batch))
                    .tint(.red)
            }
        }
        .contextMenu {
            Button {
                Task { await viewModel.shareBatch(batch) }
            } label: {
                Label(String(localized: "Share Codes (.csv)", comment: "Offer codes: shares the codes of a batch as a CSV file."), systemImage: "tablecells")
            }
            if batch.isActive && viewModel.uiState.canManage {
                buildDeactivateButton(.batch(batch))
            }
        }
    }

    // MARK: - Deactivate

    @ViewBuilder
    private func buildDeactivateOfferSection() -> some View {
        if viewModel.uiState.offer.isActive && viewModel.uiState.canManage {
            Section {
                StackTrackedButton(.deactivate, on: screen, role: .destructive) {
                    viewModel.requestDeactivation(.offer(viewModel.uiState.offer))
                } label: {
                    Text(String(localized: "Deactivate Offer", comment: "Offer codes: button that deactivates the offer and every code of it."))
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("offerCodeDetail.deactivateOffer")
            } footer: {
                Text(String(localized: "Deactivating can't be undone.", comment: "Offer codes: footer under Deactivate Offer."))
            }
        }
    }

    private func buildDeactivateButton(_ target: OfferCodeDeactivation) -> some View {
        StackTrackedButton(.deactivate, on: screen, role: .destructive) {
            viewModel.requestDeactivation(target)
        } label: {
            Label(String(localized: "Deactivate", comment: "Offer codes: button that deactivates an offer, a custom code or a batch."), systemImage: "nosign")
        }
    }
}

// MARK: - Copy

enum OfferCodeDetailCopy {

    /// "Each code works once. Best for giving one to each friend. App Store
    /// Connect generates 500 to 25,000 codes per batch."
    static var batchLimits: String {
        let range = OfferCodeBatchDraft.productionRange
        return String(
            localized: "Each code works once. Best for giving one to each friend. App Store Connect generates \(range.lowerBound.formatted()) to \(range.upperBound.formatted()) codes per batch.",
            comment: "Offer codes: footer of the one-time codes section. Arguments: the smallest and largest batch."
        )
    }

    /// "Codes can expire up to 6 months after they are created."
    static var expirationLimit: String {
        String(
            localized: "Codes can expire up to \(OfferCodeExpirationLimit.months) months after they are created.",
            comment: "Offer codes: footer of an expiration date picker. Argument: the number of months (6)."
        )
    }

    /// "500 codes" (or "Codes" while App Store Connect hasn't said).
    static func batchTitle(_ batch: OfferCodeBatchModel) -> String {
        guard let count = batch.numberOfCodes else {
            return String(localized: "Codes", comment: "Offer codes: label of how many codes the offer has.")
        }
        return String(localized: "\(count) codes", comment: "Offer codes: how many codes an offer has (custom code redemptions and one-time-use codes).")
    }

    static func details(of batch: OfferCodeBatchModel) -> [String] {
        var lines: [String] = []
        lines.append(expiration(batch.expirationDate))
        if let created = batch.createdDate {
            lines.append(String(localized: "Created \(created.formatted(date: .abbreviated, time: .omitted))", comment: "Offer codes: when a custom code or a batch was created."))
        }
        if batch.environment == .sandbox {
            lines.append(String(localized: "Sandbox", comment: "Offer codes: a batch of codes for sandbox testing only."))
        }
        return lines
    }

    static func details(of code: OfferCodeCustomCodeModel) -> [String] {
        var lines: [String] = []
        if let limit = code.numberOfCodes {
            lines.append(String(localized: "Up to \(limit) redemptions", comment: "Offer codes: how many times a custom code can be redeemed."))
        }
        lines.append(expiration(code.expirationDate))
        return lines
    }

    /// "Expires Jan 31, 2027" or "No expiration". Expirations are calendar
    /// days, parsed in UTC, so they are shown in UTC (the same day).
    static func expiration(_ date: Date?) -> String {
        guard let date else {
            return String(localized: "No expiration", comment: "Offer codes: a custom code without an expiration date.")
        }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        style.timeZone = .gmt
        return String(localized: "Expires \(date.formatted(style))", comment: "Offer codes: when a custom code or a batch expires.")
    }
}
