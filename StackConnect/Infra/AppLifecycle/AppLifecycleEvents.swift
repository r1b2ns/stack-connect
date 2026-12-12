import Combine
import Foundation
import UIKit

/// App lifecycle events a ViewModel can react to without importing UIKit.
enum AppLifecycleEvents {

    /// A scene of the app went to the background (the app switcher, the
    /// Home screen, another app in front).
    static var didEnterBackground: AnyPublisher<Void, Never> {
        NotificationCenter.default.publisher(for: UIScene.didEnterBackgroundNotification)
            .map { _ in () }
            .eraseToAnyPublisher()
    }
}
