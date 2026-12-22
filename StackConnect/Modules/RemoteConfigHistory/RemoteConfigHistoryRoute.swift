import SwiftUI

/// The screens a history screen opens from a button inside a card or a menu.
/// (The rows of a list are plain `StackNavigationLink`s.)
enum RemoteConfigHistoryRoute: Hashable {
    case contents(RemoteConfigVersionInfo)
    case value(RemoteConfigValueRoute)
    /// In any order: the comparison goes from the older to the newer.
    case comparison(RemoteConfigVersionInfo, RemoteConfigVersionInfo)
}

extension View {
    /// Opens `route` when it is set. Apply once, on the screen's root.
    func remoteConfigHistoryDestination(_ route: Binding<RemoteConfigHistoryRoute?>, store: RemoteConfigHistoryStore) -> some View {
        stackNavigationDestination(item: route) { RemoteConfigHistoryDestination(route: $0, store: store) }
    }
}

private struct RemoteConfigHistoryDestination: View {
    let route: RemoteConfigHistoryRoute
    let store: RemoteConfigHistoryStore

    var body: some View {
        switch route {
        case .contents(let version): RemoteConfigVersionContentsViewFactory.build(version: version, store: store)
        case .value(let value): RemoteConfigValueViewFactory.build(route: value)
        case .comparison(let first, let second): RemoteConfigComparisonViewFactory.build(first, second, store: store)
        }
    }
}
