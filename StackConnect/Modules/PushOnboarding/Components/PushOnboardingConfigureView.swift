import SwiftUI

/// "Choose what sends alerts": Settings › Push itself (`PushSettingsHubList`,
/// the same rows, counts and notices), in its own navigation stack inside
/// the flow's cover. A row pushes the same screen as in Settings › Push,
/// which turns alerts on at once; the flow's header and Done stay around it.
/// Without an account a row says "Not connected" and its screen offers to
/// connect one, as in Settings.
struct PushOnboardingConfigureView: View {

    /// No "Subscription" section here: the user just subscribed in the flow.
    static let showsSubscription = false

    @StateObject private var coordinator = PushOnboardingConfigureCoordinator()
    @StateObject private var viewModel = PushSettingsHubViewModelFactory.make(screen: .onboardingPushConfigure)

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            PushSettingsHubList(viewModel: viewModel, navigator: coordinator, showsSubscription: Self.showsSubscription)
                .accessibilityIdentifier(PushOnboardingStep.configure.accessibilityIdentifier)
                .navigationTitle(PushOnboardingCopy.configureTitle)
                .navigationBarTitleDisplayMode(.inline)
                // The flow's gray (header and Done bar) behind the rows and
                // the navigation bar; the pushed screens bring their own
                // (`PushSettingsHubDestinationView`).
                .stackGroupedBackground()
                .navigationDestination(for: PushSettingsHubDestination.self) { destination in
                    PushSettingsHubDestinationView(destination: destination)
                }
        }
    }
}
