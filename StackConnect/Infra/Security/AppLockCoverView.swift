import SwiftUI

/// The content of the app lock's cover window: the lock screen, or the
/// privacy cover (same look, no text or button) while the scene is inactive.
struct AppLockCoverView: View {

    @ObservedObject var model: AppLockCoverModel
    let lock: AppLocking

    var body: some View {
        Group {
            switch model.mode {
            case .hidden:
                Color.clear
            case .privacy:
                buildBackground()
                    .overlay { buildAppIdentity() }
            case .locked:
                AppLockScreen(lock: lock)
            }
        }
        // The cover lives outside the app's root view: same language.
        .environment(\.locale, .app)
    }
}

/// "StackConnect is locked" with its Unlock button.
private struct AppLockScreen: View {

    let lock: AppLocking
    @State private var biometry: AppLockBiometry = .faceID

    var body: some View {
        buildBackground()
            .overlay {
                VStack(spacing: 24) {
                    Spacer()
                    buildAppIdentity()
                    Text(String(localized: "StackConnect is locked", comment: "App lock screen: title shown while the app is locked."))
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                    Spacer()
                    Button {
                        Task { await lock.unlock() }
                    } label: {
                        Label(String(localized: "Unlock", comment: "App lock screen: button that asks for Face ID / Touch ID / the passcode."), systemImage: biometry.symbolName)
                            .font(.headline)
                            .frame(maxWidth: 320)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("appLock.unlock")
                }
                .padding(32)
            }
            .onAppear { biometry = lock.biometry }
            .trackScreen(.appLock)
    }
}

// MARK: - Shared pieces

private func buildBackground() -> some View {
    Rectangle()
        .fill(Color(uiColor: .systemBackground))
        .ignoresSafeArea()
}

private func buildAppIdentity() -> some View {
    VStack(spacing: 12) {
        Image("LaunchIcon")
            .resizable()
            .scaledToFit()
            .padding(14)
            .frame(width: 88, height: 88)
            .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityHidden(true)
        Text(verbatim: "StackConnect")
            .font(.headline)
            .foregroundStyle(.secondary)
    }
}
