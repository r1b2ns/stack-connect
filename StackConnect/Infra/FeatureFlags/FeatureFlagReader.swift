import SwiftUI

/// Rebuilds `content` whenever the feature flags change
/// (`FeatureFlagsStore.revision`), so a factory that picks a screen by flag
/// (`StoresScreens`, `GrowthScreens`, `CodeRepositoryDetailViewFactory`)
/// follows a Remote Config update in place. When the branch picked stays the
/// same, SwiftUI keeps the screen and its state; when it changes, the other
/// screen replaces it.
struct FeatureFlagReader<Content: View>: View {

    @ObservedObject private var store: FeatureFlagsStore
    private let content: () -> Content

    init(store: FeatureFlagsStore = .shared, @ViewBuilder content: @escaping () -> Content) {
        self.store = store
        self.content = content
    }

    var body: some View {
        content()
    }
}
