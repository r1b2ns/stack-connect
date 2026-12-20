import SwiftUI

// MARK: - Factory

@MainActor
struct AccountExpirySheetViewFactory {
    /// The sheet of `subject`; `onClose` is the launch notice's.
    static func build(subject: AccountExpirySubject, isForced: Bool, onClose: @escaping () -> Void) -> some View {
        AccountExpirySheetEntry(subject: subject, isForced: isForced, onClose: onClose)
    }
}

/// What `AccountExpiryLaunchNotice` draws (registered in
/// `StackConnectApp.registerLaunchNotices`).
@MainActor
final class AccountExpirySheetViewBuilder: AccountExpirySheetViewBuilding {
    func makeAccountExpirySheet(subject: AccountExpirySubject, isForced: Bool,
                                onClose: @escaping () -> Void) -> AnyView {
        AnyView(AccountExpirySheetViewFactory.build(subject: subject, isForced: isForced, onClose: onClose))
    }
}

// MARK: - Entry

private struct AccountExpirySheetEntry: View {
    @StateObject private var coordinator: AccountExpirySheetCoordinator
    @StateObject private var viewModel: AccountExpirySheetViewModel

    init(subject: AccountExpirySubject, isForced: Bool, onClose: @escaping () -> Void) {
        let coordinator = AccountExpirySheetCoordinator()
        _coordinator = StateObject(wrappedValue: coordinator)
        _viewModel = StateObject(wrappedValue: AccountExpirySheetViewModel(
            subject: subject,
            router: coordinator,
            isForced: isForced,
            onClose: onClose
        ))
    }

    var body: some View {
        AccountExpirySheetView(viewModel: viewModel)
    }
}

// MARK: - View

/// An imported account that expired or expires within a day: two steps on
/// `StackTwoStepSheet`, the support sheets' look, presented by the launch
/// notice center as a sheet that can't be swiped away.
///
/// Identifiers: `accountExpirySheet.sheet`, `accountExpirySheet.counter`,
/// `accountExpirySheet.step.<n>`, `accountExpirySheet.dot.<n>`,
/// `accountExpirySheet.primary`, `accountExpirySheet.secondary` (Not Now,
/// step 2 only).
struct AccountExpirySheetView<ViewModel: AccountExpirySheetViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    var body: some View {
        let uiState = viewModel.uiState
        let content = uiState.content
        StackTwoStepSheet(
            step: uiState.step,
            stepCount: AccountExpirySheetUiState.stepCount,
            stepLabel: uiState.stepLabel,
            content: .init(systemImage: uiState.kind.systemImage, eyebrow: content.eyebrow,
                           title: content.title, message: content.message),
            iconColor: uiState.kind.iconColor,
            primaryTitle: uiState.primaryTitle,
            secondaryTitle: uiState.secondaryTitle,
            identifierPrefix: "accountExpirySheet",
            onSelectStep: { step in
                withAnimation(.snappy) { viewModel.selectStep(step) }
            },
            onPrimary: {
                Task {
                    await viewModel.primaryTapped()
                }
            },
            onSecondary: viewModel.notNowTapped
        )
        .animation(.snappy, value: uiState.step)
        .onAppear(perform: viewModel.onAppear)
    }
}

// MARK: - Kind styling

extension AccountExpiryKind {

    /// The SF Symbol of the sheet's icon tile.
    var systemImage: String {
        switch self {
        case .expired:      return "clock.badge.xmark"
        case .expiringSoon: return "clock.badge.exclamationmark"
        }
    }

    /// The icon tile's color.
    var iconColor: Color {
        switch self {
        case .expired:      return .red
        case .expiringSoon: return .orange
        }
    }
}
