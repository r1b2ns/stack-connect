import XCTest
import StackCoreRust
@testable import StackConnect

/// Regression tests for the Rust core HTTP trace gate (`RustCoreDebugLogger.make`).
///
/// Bug: the trace (full requests/responses, tokens included) followed only the
/// `useRustCoreDebugLogging` flag, so turning its Remote Config key
/// `rust_core_debug_logging_enabled` on would have printed it to the device
/// console in Release builds. The gate now refuses it in any non-Debug build,
/// whatever the flag says.
final class RustCoreDebugLoggerGateTests: XCTestCase {

    private let remoteKey = "rust_core_debug_logging_enabled"

    /// Flags with the trace flag ON through the stored value (launch argument).
    private var storedOn: FeatureFlags { .testing([.useRustCoreDebugLogging: true]) }

    /// Flags with the trace flag ON through Remote Config only.
    private var remoteOn: FeatureFlags {
        let suite = "RustCoreDebugLoggerGateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return FeatureFlags(defaults: defaults, remoteValues: StubRemoteFeatureValues(values: [remoteKey: true]))
    }

    // MARK: - Release path

    func testReleaseBuildWithStoredFlagOnReturnsNoLoggerAndTracesNothing() {
        let traced = TraceRecorder()
        let flags = storedOn
        XCTAssertTrue(flags.isEnabled(.useRustCoreDebugLogging), "Precondition: flag is ON.")

        let logger = RustCoreDebugLogger.make(featureFlags: flags, isDebugBuild: false, sink: { traced.append($0) })
        logger?.log(message: "curl -H 'Authorization: Bearer fake-token' https://example.invalid")

        XCTAssertNil(logger, "Release must never build the HTTP trace logger.")
        XCTAssertTrue(traced.lines.isEmpty, "Release must trace nothing.")
    }

    func testReleaseBuildWithRemoteFlagOnReturnsNoLoggerAndTracesNothing() {
        let traced = TraceRecorder()
        let flags = remoteOn
        XCTAssertTrue(flags.isEnabled(.useRustCoreDebugLogging), "Precondition: remote key turns the flag ON.")

        let logger = RustCoreDebugLogger.make(featureFlags: flags, isDebugBuild: false, sink: { traced.append($0) })
        logger?.log(message: "response body")

        XCTAssertNil(logger, "The Remote Config key must have no effect in Release.")
        XCTAssertTrue(traced.lines.isEmpty)
    }

    func testReleaseBuildWithFlagOffReturnsNoLogger() {
        let flags = FeatureFlags.testing([.useRustCoreDebugLogging: false])
        XCTAssertNil(RustCoreDebugLogger.make(featureFlags: flags, isDebugBuild: false, sink: { _ in }))
    }

    // MARK: - Debug path (unchanged behaviour)

    func testDebugBuildWithFlagOnReturnsLoggerThatForwardsTheWholeMessage() {
        let traced = TraceRecorder()
        let logger = RustCoreDebugLogger.make(featureFlags: storedOn, isDebugBuild: true, sink: { traced.append($0) })

        XCTAssertNotNil(logger)
        logger?.log(message: "first line\nsecond line")
        XCTAssertEqual(traced.lines, ["first line\nsecond line"], "Debug forwards the trace whole and unchanged.")
    }

    func testDebugBuildWithRemoteFlagOnReturnsLogger() {
        XCTAssertNotNil(RustCoreDebugLogger.make(featureFlags: remoteOn, isDebugBuild: true, sink: { _ in }))
    }

    func testDebugBuildWithFlagOffReturnsNoLogger() {
        let flags = FeatureFlags.testing([.useRustCoreDebugLogging: false])
        XCTAssertNil(RustCoreDebugLogger.make(featureFlags: flags, isDebugBuild: true, sink: { _ in }))
    }

    // MARK: - Build configuration default

    func testDefaultBuildConfigurationMatchesTheCompiledOne() {
        #if DEBUG
        XCTAssertTrue(RustCoreDebugLogger.isDebugBuild)
        #else
        XCTAssertFalse(RustCoreDebugLogger.isDebugBuild)
        #endif
    }
}

/// Thread-safe collector of what the logger forwards (the sink is `@Sendable`).
private final class TraceRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var lines: [String] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    func append(_ line: String) {
        lock.lock(); defer { lock.unlock() }
        storage.append(line)
    }
}
