import Foundation
import StackCoreRust

/// Forwards the Rust core's HTTP debug traces (cURL + pretty-JSON request/response)
/// straight to the Xcode console. Uses `print` rather than `Log.print` (os.Logger)
/// because the unified logger truncates long messages — cURL bodies and JSON
/// responses must come through whole and unredacted for debugging.
///
/// Security: the trace carries full requests and responses, tokens included, so it
/// must never run in a Release build. `make(featureFlags:)` is the ONE gate every
/// Rust core connection goes through: it returns `nil` in Release whatever the
/// `useRustCoreDebugLogging` flag says (stored value, launch argument or the
/// Remote Config key `rust_core_debug_logging_enabled`). The initializer is
/// private, so no call site can build a logger around the gate.
final class RustCoreDebugLogger: DebugLogger {

    /// `true` only in builds compiled with `DEBUG` (the Debug configuration).
    static let isDebugBuild: Bool = {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }()

    private let sink: @Sendable (String) -> Void

    private init(sink: @escaping @Sendable (String) -> Void) {
        self.sink = sink
    }

    /// The single decision point for the Rust core HTTP trace.
    ///
    /// - Parameters:
    ///   - featureFlags: Resolves `useRustCoreDebugLogging`. Not even read in a
    ///     Release build.
    ///   - isDebugBuild: The build configuration. Defaults to the compiled one;
    ///     injected by tests only, to cover the Release path.
    ///   - sink: Where the trace goes. Defaults to the console; swapped by tests.
    /// - Returns: A logger only when the build is Debug AND the flag is ON;
    ///   otherwise `nil` (the core traces nothing, zero overhead).
    static func make(
        featureFlags: FeatureFlags,
        isDebugBuild: Bool = RustCoreDebugLogger.isDebugBuild,
        sink: @escaping @Sendable (String) -> Void = { print($0) }
    ) -> DebugLogger? {
        guard isDebugBuild else { return nil }
        guard featureFlags.isEnabled(.useRustCoreDebugLogging) else { return nil }
        return RustCoreDebugLogger(sink: sink)
    }

    func log(message: String) {
        sink(message)
    }
}
