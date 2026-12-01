import Foundation
import os
import StoreKit

/// The `install_channel` user property values. Raw values are what GA4
/// stores: never rename one.
enum AnalyticsInstallChannel: String, CaseIterable, Sendable {
    /// A DEBUG build: the developer's own devices and simulators.
    case debug = "debug"
    /// A Release build signed for the sandbox: TestFlight, App Review, or a
    /// Release build run from Xcode.
    case sandbox = "sandbox"
    /// A production App Store install.
    case appStore = "app_store"
}

/// The App Store environment of this install, as StoreKit reports it.
/// Mirrors `AppStore.Environment` so the mapping is tested without StoreKit.
enum InstallStoreEnvironment: Equatable, Sendable {
    case production
    case sandbox
    /// StoreKit testing in Xcode.
    case xcode
}

/// Reads where this install came from. A seam: the system implementation
/// asks StoreKit, tests return fixed values.
protocol InstallEnvironmentReading: Sendable {
    /// The `AppTransaction` environment, `nil` when StoreKit cannot tell
    /// (no App Store data, an error, or no answer in time).
    func appTransactionEnvironment() async -> InstallStoreEnvironment?
    /// The last path component of `Bundle.main.appStoreReceiptURL`
    /// (`"sandboxReceipt"` for TestFlight / App Review), `nil` without one.
    func receiptFileName() -> String?
}

/// StoreKit's `AppTransaction`, with the receipt file name as the fallback.
struct SystemInstallEnvironmentReader: InstallEnvironmentReading {

    /// `AppTransaction.shared` may have to ask the App Store; the property
    /// must not wait on it for long.
    var timeout: Duration = .seconds(10)

    func appTransactionEnvironment() async -> InstallStoreEnvironment? {
        await Self.firstAnswer(timeout: timeout) {
            do {
                let transaction: AppTransaction
                switch try await AppTransaction.shared {
                // Unverified still carries the environment, which is all
                // this needs (nothing is unlocked from it).
                case .verified(let value), .unverified(let value, _):
                    transaction = value
                }
                return Self.environment(of: transaction.environment)
            } catch {
                Log.print.notice("[Analytics] AppTransaction unavailable: \(error.localizedDescription)")
                return nil
            }
        }
    }

    func receiptFileName() -> String? {
        Bundle.main.appStoreReceiptURL?.lastPathComponent
    }

    static func environment(of environment: AppStore.Environment) -> InstallStoreEnvironment? {
        switch environment {
        case .production: return .production
        case .sandbox:    return .sandbox
        case .xcode:      return .xcode
        default:          return nil
        }
    }

    /// `work`'s answer, or `nil` once `timeout` elapsed, whichever comes
    /// first. Unlike a task group, it never waits for a `work` that ignores
    /// cancellation.
    private static func firstAnswer(
        timeout: Duration,
        _ work: @escaping @Sendable () async -> InstallStoreEnvironment?
    ) async -> InstallStoreEnvironment? {
        let resumed = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { continuation in
            @Sendable func resume(_ value: InstallStoreEnvironment?) {
                let isFirst = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                if isFirst { continuation.resume(returning: value) }
            }
            let worker = Task { resume(await work()) }
            Task {
                try? await Task.sleep(for: timeout)
                worker.cancel()
                resume(nil)
            }
        }
    }
}

/// Sets the `install_channel` user property once per launch, through
/// `AnalyticsUserPropertySetting` (so behind the analytics opt-out: while
/// opted out the value is only kept in memory, and sent on opt-in).
@MainActor
final class InstallChannelReporter {

    static let shared = InstallChannelReporter()

    private let reader: InstallEnvironmentReading
    private let userProperties: AnalyticsUserPropertySetting
    private let isDebugBuild: Bool

    /// The detection started by `start()`. Exposed so tests can await it.
    private(set) var pendingReport: Task<Void, Never>?

    init(
        reader: InstallEnvironmentReading = SystemInstallEnvironmentReader(),
        userProperties: AnalyticsUserPropertySetting = AnalyticsService.shared,
        isDebugBuild: Bool = AnalyticsBootstrap.isDebugBuild
    ) {
        self.reader = reader
        self.userProperties = userProperties
        self.isDebugBuild = isDebugBuild
    }

    /// Detects the channel off the launch path and sets the property.
    /// Calling it again does nothing.
    func start() {
        guard pendingReport == nil else { return }
        pendingReport = Task { [weak self] in await self?.report() }
    }

    func report() async {
        let channel = await Self.detect(isDebugBuild: isDebugBuild, reader: reader)
        Log.print.info("[Analytics] Install channel: \(channel.rawValue, privacy: .public)")
        userProperties.setUserProperties([.installChannel: channel.rawValue])
    }

    /// A DEBUG build is `debug` without asking StoreKit; otherwise the
    /// `AppTransaction` environment, falling back to the receipt file name.
    static func detect(isDebugBuild: Bool, reader: InstallEnvironmentReading) async -> AnalyticsInstallChannel {
        guard !isDebugBuild else { return .debug }
        let environment = await reader.appTransactionEnvironment()
        return channel(isDebugBuild: false, environment: environment, receiptFileName: reader.receiptFileName())
    }

    /// The pure mapping. Without a StoreKit answer, only a `sandboxReceipt`
    /// marks the sandbox: anything else (no receipt URL, the Mac's
    /// `_MASReceipt/receipt`) counts as the App Store, so real users are
    /// never hidden by the filter.
    static func channel(
        isDebugBuild: Bool,
        environment: InstallStoreEnvironment?,
        receiptFileName: String?
    ) -> AnalyticsInstallChannel {
        if isDebugBuild { return .debug }
        switch environment {
        case .production?:
            return .appStore
        case .sandbox?, .xcode?:
            return .sandbox
        case nil:
            return receiptFileName == "sandboxReceipt" ? .sandbox : .appStore
        }
    }
}
