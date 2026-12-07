import SwiftUI

// MARK: - Pushed screens hide the root tab bar

/// App-wide rule: the compact-width root tab bar (`RootTabView`) only shows on
/// the root screen of each tab. Every screen pushed onto a navigation stack
/// hides it, and it comes back when the stack pops to the root.
///
/// `.toolbar(.hidden, for: .tabBar)` is a preference of the screen on top of
/// the stack, so a nested push that doesn't carry it brings the tab bar back.
/// That's why every push goes through the helpers below instead of the plain
/// SwiftUI APIs:
///
/// - `stackNavigationDestination(for:)`, `(isPresented:)` and `(item:)`
///   instead of `navigationDestination`.
/// - `StackNavigationLink` instead of a destination-based `NavigationLink`.
///
/// The modifier is harmless where there is no tab bar: in sheets and in the
/// regular-width `RootSplitView`.
extension View {

    /// Marks the view as a pushed screen: hides the root tab bar while it is on
    /// top of the navigation stack.
    func stackPushedScreen() -> some View {
        toolbar(.hidden, for: .tabBar)
    }

    /// `navigationDestination(for:destination:)` whose destinations are pushed
    /// screens (no root tab bar).
    func stackNavigationDestination<D: Hashable, C: View>(
        for data: D.Type,
        @ViewBuilder destination: @escaping (D) -> C
    ) -> some View {
        navigationDestination(for: data) { value in
            destination(value).stackPushedScreen()
        }
    }

    /// `navigationDestination(isPresented:destination:)` whose destination is
    /// a pushed screen (no root tab bar).
    func stackNavigationDestination<V: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder destination: () -> V
    ) -> some View {
        navigationDestination(isPresented: isPresented) {
            destination().stackPushedScreen()
        }
    }

    /// `navigationDestination(item:destination:)` whose destination is a pushed
    /// screen (no root tab bar).
    func stackNavigationDestination<D: Hashable, C: View>(
        item: Binding<D?>,
        @ViewBuilder destination: @escaping (D) -> C
    ) -> some View {
        navigationDestination(item: item) { value in
            destination(value).stackPushedScreen()
        }
    }
}

// MARK: - Link

/// A destination-based `NavigationLink` whose destination is a pushed screen
/// (no root tab bar). Use it instead of `NavigationLink { } label: { }`.
struct StackNavigationLink<Destination: View, Label: View>: View {

    private let destination: Destination
    private let label: Label

    init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.destination = destination()
        self.label = label()
    }

    var body: some View {
        NavigationLink {
            destination.stackPushedScreen()
        } label: {
            label
        }
    }
}
