import Foundation

/// A remote flag or experiment: a Remote Config parameter (Amplitude later:
/// an Experiment flag). Named `GrowthFlag` because `FeatureFlag` is the app's
/// own flag enum.
struct GrowthFlag: NormalizedRecord {
    static let storageKey = "growth.flag"
    static let schemaVersion = 1

    let origin: RecordOrigin
    /// `GrowthProject.id` of the project the flag belongs to.
    let projectId: String
    var key: String
    var description: String?
    var valueType: FlagValueType
    var defaultValue: FlagValue?
    /// Remote Config conditional values / Amplitude variants.
    var variants: [FlagVariant]
    /// Audience → variant, in evaluation order (Remote Config condition order
    /// / Amplitude segments).
    var rules: [FlagRule]
    /// Remote Config: always `true` (read-only there); Amplitude: on / off.
    var isEnabled: Bool
    var kind: FlagKind
    var updatedAt: Date?
    var details: GrowthFlagDetails?
    /// Set (with no `defaultValue`) when the service itself manages the
    /// default value: read-only in the app, published back as read. `nil` in
    /// a flag cached before the field existed.
    var managedDefaultValue: FlagManagedValue? = nil

    var id: String { origin.qualifiedId }
}

enum FlagValueType: String, Codable, Hashable, Sendable {
    case bool
    case string
    case number
    case json
}

/// A flag value, typed.
enum FlagValue: Codable, Hashable, Sendable {
    case bool(Bool)
    case string(String)
    case number(Double)
    /// Raw JSON text.
    case json(String)
}

struct FlagVariant: Codable, Hashable, Sendable {
    let key: String
    var name: String?
    var value: FlagValue?
    /// Set (with no `value`) when the service itself manages the variant's
    /// value: read-only in the app, published back as read. `nil` in a
    /// variant cached before the field existed.
    var managedValue: FlagManagedValue? = nil
}

/// A value the service manages (Remote Config: a rollout, a personalization
/// or an A/B test, edited in the Firebase console). It carries everything
/// needed to publish it back unchanged.
enum FlagManagedValue: Codable, Hashable, Sendable {
    case rollout(id: String?, value: String?, percent: Double?)
    case personalization(id: String?)
    case experiment(id: String?, variants: [ExperimentVariant]?, exposurePercent: Double?)

    struct ExperimentVariant: Codable, Hashable, Sendable {
        var id: String?
        var value: String?
        var noChange: Bool?
    }
}

struct FlagRule: Codable, Hashable, Sendable {
    /// `Audience.id` of the audience the rule targets.
    let audienceId: String
    /// `FlagVariant.key` served to that audience.
    let variantKey: String
    /// 0…1, when the service rolls the variant out to a share of the audience.
    var rolloutFraction: Double?
}

enum FlagKind: String, Codable, Hashable, Sendable {
    case flag
    case experiment
}

enum GrowthFlagDetails: Codable, Hashable, Sendable {
    /// - rawValueType: the parameter's `valueType` as read
    ///   (`FirebaseGrowthMapper.unspecifiedValueType` when the template has
    ///   none), so a publish writes it back untouched; `nil` for a flag that
    ///   was never read (new, or cached before the field existed).
    /// - hasDefaultValue: `false` when the parameter has no default value at
    ///   all (neither a value nor the in-app default), so editing it doesn't
    ///   add one; `nil` when unknown.
    case firebase(
        parameterGroup: String?,
        usesInAppDefault: Bool,
        templateVersion: String?,
        rawValueType: String? = nil,
        hasDefaultValue: Bool? = nil
    )
}
