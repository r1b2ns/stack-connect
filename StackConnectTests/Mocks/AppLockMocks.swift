import Combine
import Foundation
@testable import StackConnect

/// Face ID / passcode stand-in with a scripted answer.
final class MockDeviceOwnerAuthenticator: DeviceOwnerAuthenticating, @unchecked Sendable {
    var succeeds: Bool
    var biometry: AppLockBiometry
    private(set) var reasons: [String] = []
    /// Called inside `authenticate`, before it answers (to check re-entrancy).
    var onAuthenticate: (() async -> Void)?

    init(succeeds: Bool = true, biometry: AppLockBiometry = .faceID) {
        self.succeeds = succeeds
        self.biometry = biometry
    }

    /// `false`: no passcode on the device (the lock can't be turned on).
    var canAuthenticate = true
    /// What a declined prompt reports through `authenticateWithOutcome`.
    var declinedOutcome: DeviceOwnerAuthenticationOutcome = .cancelled

    func authenticate(reason: String) async -> Bool {
        reasons.append(reason)
        await onAuthenticate?()
        return succeeds
    }

    func authenticateWithOutcome(reason: String) async -> DeviceOwnerAuthenticationOutcome {
        await authenticate(reason: reason) ? .success : declinedOutcome
    }
}

@MainActor
final class MockAppLock: AppLocking {
    @Published var isLocked: Bool
    var isEnabled = false
    var biometry: AppLockBiometry = .faceID
    var unlockSucceeds = true
    private(set) var unlockCallCount = 0
    private(set) var automaticUnlockCallCount = 0
    private(set) var settingChangeCount = 0

    init(isLocked: Bool = false) {
        self.isLocked = isLocked
    }

    var lockStatePublisher: AnyPublisher<Bool, Never> {
        $isLocked.removeDuplicates().eraseToAnyPublisher()
    }

    func unlock() async -> Bool {
        unlockCallCount += 1
        if unlockSucceeds { isLocked = false }
        return unlockSucceeds
    }

    func unlockAutomaticallyIfNeeded() async {
        automaticUnlockCallCount += 1
    }

    func settingDidChange() {
        settingChangeCount += 1
    }
}
