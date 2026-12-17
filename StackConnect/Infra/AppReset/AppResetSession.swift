import Combine
import Foundation

/// Tells the app its data was reset (Settings › "Delete All Accounts").
@MainActor
protocol AppSessionResetting: AnyObject {
    func didResetAppData()
}

/// The app-wide session the root view is built for. A factory reset starts
/// a new one: the root (`AppRootViewFactory`) is keyed by `generation`, so
/// every coordinator, navigation stack and view model is created again,
/// on the first tab, reading the now empty stores — the zero state of a
/// fresh install.
@MainActor
final class AppResetSession: ObservableObject, AppSessionResetting {

    static let shared = AppResetSession()

    @Published private(set) var generation = 0

    func didResetAppData() {
        generation += 1
        Log.print.notice("[AppReset] New app session: the UI starts over")
    }
}
