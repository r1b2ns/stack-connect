import SwiftUI

// MARK: - Custom code

/// "New Custom Code": the code people type, how many times it can be
/// redeemed and an optional expiration. Draft and request live in the
/// offer detail's ViewModel.
struct OfferCodeCustomCodeFormSheet<ViewModel: OfferCodeDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private let screen = AnalyticsScreen.offerCodeCustomCodeCreate

    var body: some View {
        let draft = viewModel.uiState.customCodeDraft
        NavigationStack {
            Form {
                if let error = viewModel.uiState.customCodeError {
                    StackInlineErrorSection(
                        message: error,
                        reportContext: ErrorReportContext(screen: Self.title, account: viewModel.uiState.account)
                    )
                }
                Section {
                    TextField(String(localized: "Code", comment: "Offer codes: placeholder of the custom code field."), text: $viewModel.uiState.customCodeDraft.code)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("offerCodeCustomCode.code")
                } header: {
                    Text(String(localized: "Code", comment: "Offer codes: placeholder of the custom code field."))
                } footer: {
                    if !draft.code.isEmpty && !draft.isCodeValid {
                        Text(String(localized: "Use letters and numbers only, up to \(OfferCodeCustomCodeDraft.codeLimit) characters.", comment: "Offer codes: the custom code has characters App Store Connect doesn't accept."))
                            .foregroundStyle(.red)
                    } else {
                        Text(String(localized: "People enter this code on the App Store. It can't be changed later.", comment: "Offer codes: footer of the custom code field."))
                    }
                }

                Section {
                    StackNumberFieldRow(
                        title: String(localized: "Redemption Limit", comment: "Offer codes: how many times a custom code can be redeemed."),
                        value: $viewModel.uiState.customCodeDraft.redemptionLimit,
                        range: OfferCodeCustomCodeDraft.redemptionRange,
                        accessibilityIdentifier: "offerCodeCustomCode.limit"
                    )
                } footer: {
                    if draft.isRedemptionLimitValid {
                        Text(String(localized: "How many people can redeem this code.", comment: "Offer codes: footer of the redemption limit."))
                    } else {
                        Text(StackNumberFieldRow.rangeMessage(OfferCodeCustomCodeDraft.redemptionRange))
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Toggle(String(localized: "Expiration Date", comment: "Offer codes: toggle and picker of when a code expires."), isOn: $viewModel.uiState.customCodeDraft.hasExpiration)
                    if draft.hasExpiration {
                        DatePicker(
                            String(localized: "Expires", comment: "Offer codes: date picker of when a code expires."),
                            selection: $viewModel.uiState.customCodeDraft.expirationDate,
                            in: draft.expirationRange,
                            displayedComponents: .date
                        )
                    }
                } footer: {
                    Text(OfferCodeDetailCopy.expirationLimit)
                }
            }
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(screen)
            .disabled(viewModel.uiState.isCreatingCustomCode)
            .interactiveDismissDisabled(viewModel.uiState.isCreatingCustomCode)
            .toolbar {
                OfferCodeFormToolbar(
                    screen: screen,
                    isWorking: viewModel.uiState.isCreatingCustomCode,
                    canConfirm: draft.isValid,
                    confirmIdentifier: "offerCodeCustomCode.create",
                    onCancel: { viewModel.uiState.showCustomCodeForm = false },
                    onConfirm: { Task { _ = await viewModel.createCustomCode() } }
                )
            }
        }
        .stackFormSheet()
    }

    /// Short, so it fits between Cancel and Create in every language; the
    /// button that opens the sheet keeps "New Custom Code".
    static var title: String {
        String(localized: "Custom Code", comment: "Offer codes: title of the new custom code sheet (short: shown between Cancel and Create).")
    }
}

// MARK: - One-time-use batch

/// "Generate One-Time Codes": how many codes (500–25,000 in production,
/// plan D8) and when they expire.
struct OfferCodeBatchFormSheet<ViewModel: OfferCodeDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    private let screen = AnalyticsScreen.offerCodeBatchCreate

    var body: some View {
        let draft = viewModel.uiState.batchDraft
        let range = OfferCodeBatchDraft.productionRange
        NavigationStack {
            Form {
                if let error = viewModel.uiState.batchError {
                    StackInlineErrorSection(
                        message: error,
                        reportContext: ErrorReportContext(screen: Self.title, account: viewModel.uiState.account)
                    )
                }
                Section {
                    StackNumberFieldRow(
                        title: String(localized: "Number of Codes", comment: "Offer codes: how many one-time-use codes to generate."),
                        value: $viewModel.uiState.batchDraft.numberOfCodes,
                        range: range,
                        accessibilityIdentifier: "offerCodeBatch.count"
                    )
                    DatePicker(
                        String(localized: "Expires", comment: "Offer codes: date picker of when a code expires."),
                        selection: $viewModel.uiState.batchDraft.expirationDate,
                        in: draft.expirationRange,
                        displayedComponents: .date
                    )
                } footer: {
                    if draft.isCountValid {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(OfferCodeDetailCopy.batchLimits)
                            Text(OfferCodeDetailCopy.expirationLimit)
                        }
                    } else {
                        Text(StackNumberFieldRow.rangeMessage(range))
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(Self.title)
            .navigationBarTitleDisplayMode(.inline)
            .trackScreen(screen)
            .disabled(viewModel.uiState.isCreatingBatch)
            .interactiveDismissDisabled(viewModel.uiState.isCreatingBatch)
            .toolbar {
                OfferCodeFormToolbar(
                    screen: screen,
                    isWorking: viewModel.uiState.isCreatingBatch,
                    canConfirm: draft.isValid,
                    confirmIdentifier: "offerCodeBatch.create",
                    onCancel: { viewModel.uiState.showBatchForm = false },
                    onConfirm: { Task { _ = await viewModel.createBatch() } }
                )
            }
        }
        .stackFormSheet()
    }

    /// Short, so it fits between Cancel and Create in every language; the
    /// button that opens the sheet keeps "Generate One-Time Codes".
    static var title: String {
        String(localized: "One-Time Codes", comment: "Offer codes: section of batches of codes that each work once.")
    }
}

// MARK: - Toolbar

/// Cancel and Create of the code forms.
private struct OfferCodeFormToolbar: ToolbarContent {
    let screen: AnalyticsScreen
    let isWorking: Bool
    let canConfirm: Bool
    let confirmIdentifier: String
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: screen) {
                onCancel()
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            if isWorking {
                ProgressView()
            } else {
                Button(String(localized: "Create"), action: onConfirm)
                    .disabled(!canConfirm)
                    .accessibilityIdentifier(confirmIdentifier)
            }
        }
    }
}
