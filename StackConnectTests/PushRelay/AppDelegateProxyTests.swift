import UIKit
import XCTest
@testable import StackConnect

/// Regression: the relay's silent `sync` pushes never reached
/// `AppDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:)`.
/// GoogleUtilities' app delegate proxy (turned on by Firebase Analytics)
/// isa-swizzled SwiftUI's app delegate and answered NoData itself, finding no
/// forwarding target behind `@UIApplicationDelegateAdaptor`. The proxy is
/// off in the app's Info.plist (`project.yml`).
@MainActor
final class AppDelegateProxyTests: XCTestCase {

    func testTheGoogleUtilitiesAppDelegateProxyIsOff() {
        // The unit-test host is the app: its Info.plist.
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "GoogleUtilitiesAppDelegateProxyEnabled") as? Bool, false)
    }

    func testTheAppDelegateClassIsNotSwizzled() throws {
        let delegate = try XCTUnwrap(UIApplication.shared.delegate as? NSObject)
        let className = NSStringFromClass(type(of: delegate))
        XCTAssertFalse(className.hasPrefix("GUL_"), "GoogleUtilities proxied the app delegate: \(className)")
        XCTAssertTrue(delegate.responds(to: #selector(UIApplicationDelegate.application(_:didReceiveRemoteNotification:fetchCompletionHandler:))))
    }

    /// The payload-less wake reaches the handler (a unit-test host never
    /// syncs: NoData).
    func testAppDelegateAnswersABackgroundWake() {
        let done = expectation(description: "completion")
        AppDelegate().application(UIApplication.shared) { result in
            XCTAssertEqual(result, .noData)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testAppDelegateAnswersANonSyncPushWithNoData() {
        let done = expectation(description: "completion")
        AppDelegate().application(UIApplication.shared, didReceiveRemoteNotification: ["sc": ["kind": "revenue"]]) { result in
            XCTAssertEqual(result, .noData)
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }
}
