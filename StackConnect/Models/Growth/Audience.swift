import Foundation

/// A targetable audience: a Remote Config condition (Amplitude later: a
/// cohort).
struct Audience: NormalizedRecord {
    static let storageKey = "growth.audience"
    static let schemaVersion = 1

    let origin: RecordOrigin
    /// `GrowthProject.id` of the project the audience belongs to.
    let projectId: String
    var name: String
    /// The definition, readable (Remote Config condition expression, cohort
    /// definition).
    var summary: String
    /// Amplitude cohort size; `nil` for Remote Config.
    var size: Int?
    var details: AudienceDetails?
    /// The user's note about the audience (Remote Config condition
    /// description, cohort description).
    var description: String? = nil
    /// Position in the service's evaluation order, 0 first (Remote Config
    /// condition order: the first matching condition wins). `nil` when the
    /// service has no order (cohorts).
    var evaluationOrder: Int? = nil

    var id: String { origin.qualifiedId }
}

enum AudienceDetails: Codable, Hashable, Sendable {
    case firebase(expression: String, tagColor: String?)
}
