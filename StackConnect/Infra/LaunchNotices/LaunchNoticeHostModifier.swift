import SwiftUI

extension View {
    /// The single root presenter of the launch notices: one `.sheet` and one
    /// `.fullScreenCover` driven by `LaunchNoticeCenter.current`, and the
    /// inputs the center needs (scene phase, app lock). Apply once, on the
    /// root view, below the app lock and account deletion covers.
    ///
    /// - Parameter isSuppressed: holds every notice back (the DEBUG fake data
    ///   mode's push pages shown on their own).
    func launchNoticeHost(center: LaunchNoticeCenter = .shared, isSuppressed: Bool = false) -> some View {
        modifier(LaunchNoticeHostModifier(center: center, isSuppressed: isSuppressed))
    }
}

private struct LaunchNoticeHostModifier: ViewModifier {

    @ObservedObject var center: LaunchNoticeCenter
    let isSuppressed: Bool

    @ObservedObject private var appLock = AppLockController.shared
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: isSuppressed, initial: true) { _, suppressed in
                center.setSuppressed(suppressed)
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active: center.sceneDidBecomeActive()
                case .background: center.sceneDidEnterBackground()
                default: center.sceneDidBecomeInactive()
                }
            }
            .onChange(of: appLock.isLocked) { _, _ in
                center.inputsDidChange()
            }
            .fullScreenCover(item: binding(for: .fullScreenCover)) { notice in
                center.view(for: notice)
            }
            .sheet(item: binding(for: .sheet)) { notice in
                center.view(for: notice)
            }
    }

    /// The current notice when it uses `presentation`; a swipe down (only
    /// notices that allow it) ends it as `.dismissed`.
    private func binding(for presentation: LaunchNoticePresentation) -> Binding<LaunchNotice?> {
        Binding(
            get: {
                guard let notice = center.current, notice.presentation == presentation else { return nil }
                return notice
            },
            set: { newValue in
                guard newValue == nil, let notice = center.current, notice.presentation == presentation else { return }
                center.finish(notice, outcome: .dismissed)
            }
        )
    }
}
