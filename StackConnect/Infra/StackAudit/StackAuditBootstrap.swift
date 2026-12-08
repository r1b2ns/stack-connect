#if DEBUG
import Foundation
@preconcurrency import StackAudit
import StackProtocols

// MARK: - Start policy

/// When the StackAudit debug inspector may run. Pure, so it is unit tested
/// without starting anything.
///
/// - Fake data mode: never. Its network guard (`FakeNetworkURLProtocol`) is
///   registered on `URLSession.shared` only. `StackAuditURLProtocol`,
///   registered after it, is asked first and re-runs every request through
///   its own ephemeral session, which does not contain the guard: demo
///   sessions would reach the real network.
/// - Unit-test host: never, so the swizzled session configurations, shake
///   handler and recorded events never leak into a test run.
enum StackAuditStartPolicy {
    static func shouldStart(isFakeDataMode: Bool, isUnitTestHost: Bool) -> Bool {
        !isFakeDataMode && !isUnitTestHost
    }
}

// MARK: - Secrets

/// Names masked on top of StackAudit's default list (`Authorization`,
/// `Cookie`, `X-Api-Key`, `password`, `token`, `access_token`,
/// `refresh_token`, `id_token`, `client_secret`, `api_key`, …). Mirrors what
/// `NetworkAuditSecretMasker` treats as secrets for StackConnect's backends.
/// StackAudit matches names without case and treats `-` and `_` the same,
/// so camelCase spellings are listed too.
enum StackAuditSecretNames {

    /// Firebase installation auth, App Check, Apple ID (iris) session headers.
    static let headers = [
        "X-Goog-Api-Key",
        "X-Goog-Firebase-Installations-Auth",
        "X-Firebase-AppCheck",
        "X-Apple-ID-Session-Id",
        "X-Apple-Session-Token",
        "scnt"
    ]

    /// Google service-account token exchange (`assertion`: a JWT signed with
    /// the account's private key), OAuth PKCE, private key material of a
    /// service-account JSON or an App Store Connect `.p8`, and signed URLs.
    static let fields = [
        "assertion",
        "client_assertion",
        "code_verifier",
        "codeVerifier",
        "subject_token",
        "private_key",
        "privateKey",
        "private_key_pem",
        "privateKeyPem",
        "p8",
        "session_token",
        "sessionToken",
        "auth_token",
        "authToken",
        "X-Goog-Signature"
    ]
}

// MARK: - Bootstrap

/// Starts StackAudit (DEBUG builds only): URLSession capture, secrets masked
/// on the device, viewer open to anyone holding the debug build, shake to open.
///
/// Coexists with the app's own network audit (`NetworkAuditURLProtocol`,
/// installed just before it in `StackConnectApp.init`). Both swizzle
/// `URLSessionConfiguration.default` / `.ephemeral`; StackAudit, installed
/// last, wraps the network audit's getter, so a session built from those
/// configurations gets `[StackAuditURLProtocol, NetworkAuditURLProtocol, …]`.
/// A request is captured by StackAudit, re-run through its private session
/// (which drops its own protocol), recorded by the network audit, forwarded
/// through the network audit's private session (which drops its own protocol
/// and in which StackAudit's handled marker stops it) and sent once. Each
/// protocol marks what it forwards, so nothing is recorded twice or loops.
enum StackAuditBootstrap {

    /// `true` once `start` ran this launch. Written once, on the main thread,
    /// at launch; read from any thread (analytics providers).
    nonisolated(unsafe) private(set) static var isRunning = false

    @MainActor
    static func start(isFakeDataMode: Bool, isUnitTestHost: Bool) {
        guard !isRunning else { return }
        guard StackAuditStartPolicy.shouldStart(isFakeDataMode: isFakeDataMode, isUnitTestHost: isUnitTestHost) else {
            Log.print.info("[StackAudit] Not started (fake data mode: \(isFakeDataMode), unit-test host: \(isUnitTestHost))")
            return
        }
        startCapture()
    }

    /// Starts StackAudit without asking `StackAuditStartPolicy`. The app goes
    /// through `start(isFakeDataMode:isUnitTestHost:)`; only the opt-in
    /// capture-chain test calls this directly.
    @MainActor
    static func startCapture() {
        guard !isRunning else { return }
        StackAudit.start {
            $0.secrets = .mask(extraHeaders: StackAuditSecretNames.headers, extraFields: StackAuditSecretNames.fields)
            $0.access = .open
            $0.shakeToOpen = true
        }
        isRunning = true
        FeatureFlags.readAuditor = StackAuditFeatureFlagAuditor()
        Log.print.info("[StackAudit] Started: shake the device or use Settings › Developer Tools to open it")
    }

    /// Opens the viewer. `false` when StackAudit is not running.
    @MainActor
    @discardableResult
    static func show() -> Bool {
        guard isRunning else { return false }
        return StackAudit.show()
    }
}

// MARK: - Analytics

/// Copies every analytics event to StackAudit (Requests › Analytics), as the
/// payload Firebase receives (`FirebaseAnalyticsPayload`: sanitized names,
/// truncated values). A provider of `AnalyticsService`, so it sits behind the
/// same opt-out gate as Firebase. Records nothing while StackAudit is not
/// running (fake data mode, unit-test host).
struct StackAuditAnalyticsProvider: AnalyticsProvider {

    static let providerName = "firebase"

    func send(_ event: AnalyticsEvent) {
        guard StackAuditBootstrap.isRunning,
              let payload = FirebaseAnalyticsPayload.make(from: event) else { return }
        StackAuditAnalytics.record(provider: Self.providerName, name: payload.name, params: payload.parameters)
    }

    func flush() async {}

    func reset() {}

    func setUserProperty(_ value: String?, forName name: String) {}
}

// MARK: - Feature flags

/// Shows every `FeatureFlags` read in StackAudit (Feature flags) and lets the
/// viewer override it. The value the app resolved (stored > remote > session
/// > compiled-in default) is StackAudit's default; an override set in the
/// viewer wins over it and applies from the next read.
///
/// `@unchecked Sendable`: `StackAuditFlags` keeps its state in Kotlin atomics
/// and is safe to read from any thread.
final class StackAuditFeatureFlagAuditor: FeatureFlagReadAuditing, @unchecked Sendable {

    private struct NoRemoteValues: StackAuditFlagProvider {
        func value(forKey key: String) -> Any? { nil }
    }

    private let flags = StackAuditFlags(provider: NoRemoteValues(), name: "feature_flags")

    func audit(_ flag: FeatureFlag, resolved: Bool) -> Bool {
        flags.bool(flag.rawValue, default: resolved)
    }
}
#endif
