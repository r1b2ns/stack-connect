import Combine
import SwiftUI
import UIKit

// MARK: - Modifier

extension View {
    /// Covers this view's whole scene with the account deletion screen while
    /// `session` presents it: above every sheet, cover and alert of the app
    /// (a window of its own, like `appLockCover()`), below the app lock.
    /// Apply once, at the root of the scene.
    func accountDeletionCover(_ session: AccountDeletionSession = .shared) -> some View {
        background(AccountDeletionSceneReader(session: session))
    }
}

/// Finds the hosting window's scene and installs the cover window there.
private struct AccountDeletionSceneReader: UIViewRepresentable {
    let session: AccountDeletionSession

    func makeUIView(context: Context) -> SceneReaderView {
        let view = SceneReaderView()
        view.session = session
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: SceneReaderView, context: Context) {}

    final class SceneReaderView: UIView {
        var session: AccountDeletionSession?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene, let session else { return }
            AccountDeletionSceneCover.install(in: scene, session: session)
        }
    }
}

// MARK: - Scene cover

/// One window per scene at `.alert + 0.5`: above every presentation of the
/// app's main window (an overlay would sit under sheets), below the app
/// lock's window (`.alert + 1`), so locking still hides it. A window has no
/// swipe to dismiss: only the screen's own buttons close it.
@MainActor
final class AccountDeletionSceneCover {

    static let windowLevel = UIWindow.Level(rawValue: UIWindow.Level.alert.rawValue + 0.5)

    private static var covers: [ObjectIdentifier: AccountDeletionSceneCover] = [:]
    private static var disconnectObserver: AnyCancellable?

    /// Idempotent: one cover per scene.
    static func install(in scene: UIWindowScene, session: AccountDeletionSession) {
        let key = ObjectIdentifier(scene)
        guard covers[key] == nil else { return }
        covers[key] = AccountDeletionSceneCover(scene: scene, session: session)
        if disconnectObserver == nil {
            disconnectObserver = NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)
                .sink { note in
                    MainActor.assumeIsolated {
                        guard let scene = note.object as? UIScene else { return }
                        covers[ObjectIdentifier(scene)] = nil
                    }
                }
        }
    }

    private weak var scene: UIWindowScene?
    private let session: AccountDeletionSession
    private var window: UIWindow?
    private var cancellable: AnyCancellable?

    private init(scene: UIWindowScene, session: AccountDeletionSession) {
        self.scene = scene
        self.session = session
        cancellable = session.$uiState
            .map(\.isPresented)
            .removeDuplicates()
            .sink { [weak self] isPresented in
                MainActor.assumeIsolated { self?.apply(isPresented: isPresented) }
            }
    }

    private func apply(isPresented: Bool) {
        if isPresented {
            guard let window = makeWindowIfNeeded() else { return }
            // Key window: dismisses the keyboard of the content underneath.
            window.makeKeyAndVisible()
        } else if let window, !window.isHidden {
            window.isHidden = true
            // Give the keyboard focus back to the app's own window.
            scene?.windows.first { $0 !== window && !$0.isHidden && $0.windowLevel == .normal }?.makeKey()
        }
    }

    private func makeWindowIfNeeded() -> UIWindow? {
        if let window { return window }
        guard let scene else { return nil }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = Self.windowLevel
        window.backgroundColor = .clear
        let host = UIHostingController(rootView: AccountDeletionViewFactory.build(session: session))
        host.view.backgroundColor = .clear
        // VoiceOver stays on the deletion screen.
        host.view.accessibilityViewIsModal = true
        window.rootViewController = host
        self.window = window
        return window
    }
}
