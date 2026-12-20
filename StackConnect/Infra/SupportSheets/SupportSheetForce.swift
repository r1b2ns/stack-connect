import Foundation

/// DEBUG launch argument `-SupportSheetForce <kind>` (a `SupportSheetKind`
/// raw value: `openSource`, `gitHubStar`, `appStoreRating`, `pushPlan`,
/// `tipJar`): shows that sheet as soon as the launch notice center is ready
/// at launch (no sync needed), fake data mode included, ignoring the gate, the flag and the
/// kind's eligibility, and without writing the real preferences
/// (`SupportSheetScheduler`). Same approach as `-TipJarCardForce`.
enum SupportSheetForce {

    nonisolated static let argumentKey = "SupportSheetForce"

    /// The kind named after `-SupportSheetForce` in `arguments`; the last
    /// occurrence wins, like the `UserDefaults` argument domain. Unknown or
    /// missing values force nothing.
    nonisolated static func forcedKind(arguments: [String]) -> SupportSheetKind? {
        var result: SupportSheetKind?
        for (index, argument) in arguments.enumerated() where argument == "-\(argumentKey)" {
            let valueIndex = arguments.index(after: index)
            guard valueIndex < arguments.endIndex else {
                result = nil
                continue
            }
            result = SupportSheetKind(rawValue: arguments[valueIndex])
        }
        return result
    }

    /// The force argument only exists in DEBUG builds.
    nonisolated static var forcedKindForCurrentProcess: SupportSheetKind? {
        #if DEBUG
        return forcedKind(arguments: ProcessInfo.processInfo.arguments)
        #else
        return nil
        #endif
    }
}
