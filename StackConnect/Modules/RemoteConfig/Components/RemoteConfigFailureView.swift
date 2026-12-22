import SwiftUI

/// A `RemoteConfigLoadFailure` with its ways out, on the Remote Config screen
/// and in its history. Fills the screen; inside a scrolling screen it is as
/// tall as its content.
struct RemoteConfigFailureView: View {

    let failure: RemoteConfigLoadFailure
    /// Title of the screen, for the error report.
    let screenTitle: String
    let project: FirebaseProjectModel
    let account: AccountModel
    let screen: AnalyticsScreen
    let onRetry: () -> Void
    /// Reads the version list again, when a version expired.
    var onReloadList: (() -> Void)?

    @EnvironmentObject private var coordinator: HomeCoordinator

    var body: some View {
        switch failure.reason {
        case .noCredentials:
            buildCard(systemImage: "key.slash", title: RemoteConfigHistoryCopy.noCredentialsTitle) {
                StackTrackedButton(String(localized: "Account Settings"), button: .accountSettings, on: screen) {
                    coordinator.navigateToAccountDetail(account)
                }
                .stackMessageCardButton(.primary)
            }
        case .rateLimited:
            buildCard(systemImage: "exclamationmark.triangle", title: RemoteConfigHistoryCopy.rateLimitedTitle) {
                StackTrackedButton(String(localized: "Retry"), button: .tryAgain, on: screen, action: onRetry)
                    .stackMessageCardButton(.primary)
            }
        case .versionExpired(let number):
            buildCard(systemImage: "clock.arrow.circlepath", title: RemoteConfigHistoryCopy.expiredTitle(number)) {
                if let onReloadList {
                    StackTrackedButton(RemoteConfigHistoryCopy.reloadList, button: .reloadList, on: screen, action: onReloadList)
                        .stackMessageCardButton(.primary)
                        .accessibilityIdentifier("remoteConfig.reloadList")
                }
            }
        case .accessDenied(let request):
            buildError { StackFirebaseErrorActions(activationURL: nil, accessRequest: request, screen: screen) }
        case .apiDisabled(let activationURL):
            buildError { StackFirebaseErrorActions(activationURL: activationURL, accessRequest: nil, screen: screen) }
        case .other:
            buildError { EmptyView() }
        }
    }

    private func buildCard(systemImage: String, title: String, @ViewBuilder actions: @escaping () -> some View) -> some View {
        StackMessageCard(systemImage: systemImage, tint: .orange, title: title, message: failure.message, actions: actions)
            .frame(maxWidth: 420)
            .padding(.horizontal)
            .frame(maxWidth: .infinity)
            .trackErrorShown(failure.message, presentation: .fullScreen, category: failure.category)
    }

    private func buildError(@ViewBuilder actions: () -> some View) -> some View {
        StackErrorContentView(message: failure.message, reportContext: reportContext, errorCategory: failure.category,
                              onRetry: onRetry, actions: actions)
    }

    private var reportContext: ErrorReportContext {
        ErrorReportContext(screen: screenTitle, account: account, appName: project.displayName, appIdentifier: project.projectId,
                           technicalDetails: failure.details)
    }
}
