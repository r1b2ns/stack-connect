#if DEBUG
import SwiftUI
import UIKit

/// DEBUG-only launch switch of the UI tests: `-UITestsDisableAnimations YES`
/// (launch argument, `UserDefaults` argument-domain syntax) turns animations
/// off so XCUITest never waits for a push, a sheet or a fade to settle.
///
/// - UIKit: `UIView.setAnimationsEnabled(false)` (navigation pushes, sheet
///   and alert presentations driven by UIKit).
/// - Core Animation: every window's layer runs `layerSpeed` times faster
///   (what UIKit still animates, the system's own transitions).
/// - SwiftUI: the root transaction drops its animation
///   (`View.uiTestAnimationsDisabled()`), so `withAnimation` and implicit
///   `.animation` changes apply at once.
///
/// Compiled out of Release. Every UI test launch passes it through
/// `XCUIApplication.launchForUITests()` (StackConnectUITests).
enum UITestAnimations {

    static let argumentKey = "UITestsDisableAnimations"

    /// Core Animation speed of every window while animations are off.
    static let layerSpeed: Float = 100

    /// Whether this process was launched with the switch ON.
    static let isDisabledForCurrentProcess = isDisabled(arguments: ProcessInfo.processInfo.arguments)

    /// `-UITestsDisableAnimations <value>` in `arguments`: `YES` / `true` / `1`
    /// turn it ON, anything else (or no value, or no argument) leaves it OFF.
    /// The last occurrence wins, like the argument domain.
    static func isDisabled(arguments: [String]) -> Bool {
        var result = false
        for (index, argument) in arguments.enumerated() where argument == "-\(argumentKey)" {
            let valueIndex = arguments.index(after: index)
            guard valueIndex < arguments.endIndex else { continue }
            switch arguments[valueIndex].trimmingCharacters(in: .whitespaces).lowercased() {
            case "yes", "true", "1": result = true
            default: result = false
            }
        }
        return result
    }

    /// Kept alive for the process: speeds up every window that becomes visible.
    @MainActor private static var windowObserver: NSObjectProtocol?

    /// Turns animations off when the switch is ON; nothing otherwise. Call
    /// once, at launch, before the first window shows.
    @MainActor
    static func installIfRequested() {
        guard isDisabledForCurrentProcess, windowObserver == nil else { return }
        UIView.setAnimationsEnabled(false)
        windowObserver = NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeVisibleNotification,
            object: nil,
            queue: .main
        ) { notification in
            let window = notification.object as? UIWindow
            MainActor.assumeIsolated {
                window?.layer.speed = layerSpeed
            }
        }
        Log.print.info("[UITests] Animations disabled")
    }
}

extension View {
    /// The UI tests' `-UITestsDisableAnimations YES`: no SwiftUI animation
    /// under this view. Identity otherwise.
    @ViewBuilder
    func uiTestAnimationsDisabled() -> some View {
        if UITestAnimations.isDisabledForCurrentProcess {
            transaction { transaction in
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        } else {
            self
        }
    }
}
#endif
