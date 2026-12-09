import Combine
import SwiftUI
import UIKit

// MARK: - Modifier

extension View {
    /// Covers this view's whole scene with the app lock: the lock screen
    /// while `AppLockController` is locked, and a privacy cover while the
    /// scene is inactive or in the background (app switcher snapshot) with
    /// the lock on. Apply once, at the root of the scene.
    func appLockCover(_ lock: AppLockController = .shared) -> some View {
        background(AppLockSceneReader(lock: lock))
    }
}

/// Finds the hosting window's scene and installs its cover window there.
private struct AppLockSceneReader: UIViewRepresentable {
    let lock: AppLockController

    func makeUIView(context: Context) -> SceneReaderView {
        let view = SceneReaderView()
        view.lock = lock
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: SceneReaderView, context: Context) {}

    final class SceneReaderView: UIView {
        var lock: AppLockController?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let scene = window?.windowScene, let lock else { return }
            AppLockSceneCover.install(in: scene, lock: lock)
        }
    }
}

// MARK: - Scene cover

/// A window of its own, one per scene, above everything the app presents.
///
/// Why a window and not a SwiftUI overlay: an overlay on the root view sits
/// *under* any presented sheet, full-screen cover, alert or popover (UIKit
/// presents them above the root view controller), so it could not hide a
/// sheet showing codes or keys. A `UIWindow` at `.alert + 1` sits above every
/// presentation of the app's main window, on every layout (tab bar, split
/// view, Mac), and leaves the presentations untouched underneath: unlocking
/// shows the screen exactly as it was.
@MainActor
final class AppLockSceneCover {

    private static var covers: [ObjectIdentifier: AppLockSceneCover] = [:]
    private static var disconnectObserver: AnyCancellable?

    /// Idempotent: one cover per scene.
    static func install(in scene: UIWindowScene, lock: AppLockController) {
        let key = ObjectIdentifier(scene)
        guard covers[key] == nil else { return }
        covers[key] = AppLockSceneCover(scene: scene, lock: lock)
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
    private let lock: AppLockController
    private let model = AppLockCoverModel()
    private var window: UIWindow?
    private var isSceneActive: Bool
    private var cancellables = Set<AnyCancellable>()

    private init(scene: UIWindowScene, lock: AppLockController) {
        self.scene = scene
        self.lock = lock
        self.isSceneActive = scene.activationState == .foregroundActive

        lock.lockStatePublisher
            .sink { [weak self] isLocked in
                MainActor.assumeIsolated { self?.update(isLocked: isLocked) }
            }
            .store(in: &cancellables)

        let center = NotificationCenter.default
        // Synchronous UIKit notifications (not `scenePhase`), so the cover is
        // up before the app switcher takes its snapshot.
        center.publisher(for: UIScene.willDeactivateNotification, object: scene)
            .merge(with: center.publisher(for: UIScene.didEnterBackgroundNotification, object: scene))
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSceneActive = false
                    self?.update()
                }
            }
            .store(in: &cancellables)
        center.publisher(for: UIScene.didActivateNotification, object: scene)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isSceneActive = true
                    self?.update()
                    self?.promptIfNeeded()
                }
            }
            .store(in: &cancellables)

        update()
        promptIfNeeded()
    }

    /// The lock screen's own prompt, once per lock and only while the scene
    /// is in front (a prompt from the background fails).
    private func promptIfNeeded() {
        guard isSceneActive, lock.isLocked else { return }
        Task { await lock.unlockAutomaticallyIfNeeded() }
    }

    /// `isLocked`: the value just published (never re-read from the lock
    /// while it is being emitted).
    private func update(isLocked: Bool? = nil) {
        apply(AppLockCoverModel.mode(
            isLocked: isLocked ?? lock.isLocked,
            isEnabled: lock.isEnabled,
            isSceneActive: isSceneActive
        ))
    }

    private func apply(_ mode: AppLockCoverModel.Mode) {
        guard mode != model.mode else { return }
        let previous = model.mode
        model.mode = mode

        switch mode {
        case .hidden:
            window?.isHidden = true
            if previous == .locked {
                // Give the keyboard focus back to the app's own window.
                scene?.windows.first { $0 !== window && !$0.isHidden && $0.windowLevel == .normal }?.makeKey()
            }
        case .privacy:
            makeWindowIfNeeded()?.isHidden = false
        case .locked:
            guard let window = makeWindowIfNeeded() else { return }
            // Key window: dismisses the keyboard of the content underneath.
            window.makeKeyAndVisible()
        }
    }

    private func makeWindowIfNeeded() -> UIWindow? {
        if let window { return window }
        guard let scene else { return nil }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .clear
        let host = UIHostingController(rootView: AppLockCoverView(model: model, lock: lock))
        host.view.backgroundColor = .clear
        // VoiceOver stays on the lock screen.
        host.view.accessibilityViewIsModal = true
        window.rootViewController = host
        self.window = window
        return window
    }
}

/// What the cover window shows.
@MainActor
final class AppLockCoverModel: ObservableObject {
    enum Mode: Equatable, Sendable {
        case hidden
        /// Inactive / background with the lock on: no content, no button.
        case privacy
        /// The lock screen.
        case locked
    }

    @Published var mode: Mode = .hidden

    /// The lock screen while locked; the privacy cover while the scene is
    /// not in front with the lock on; nothing otherwise.
    nonisolated static func mode(isLocked: Bool, isEnabled: Bool, isSceneActive: Bool) -> Mode {
        if isLocked { return .locked }
        if isEnabled, !isSceneActive { return .privacy }
        return .hidden
    }
}
