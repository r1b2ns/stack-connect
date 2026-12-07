import Foundation

/// A Growth project: a Firebase project (Amplitude later: one project per API
/// key). Normalized, so the Growth screens read it whatever the service.
struct GrowthProject: NormalizedRecord {
    static let storageKey = "growth.project"
    static let schemaVersion = 1

    let origin: RecordOrigin
    var name: String
    /// Firebase apps of the project; Amplitude: none or one.
    var apps: [GrowthApp]
    /// Amplitude US / EU data center; `nil` for Firebase.
    var region: String?
    var details: GrowthProjectDetails?

    var id: String { origin.qualifiedId }
}

/// An app inside a Growth project.
struct GrowthApp: Codable, Hashable, Sendable {
    /// The service's id (Firebase app id).
    let externalId: String
    var name: String
    var platform: GrowthAppPlatform
    /// Bundle ID, package name or web URL.
    var identifier: String?
}

enum GrowthAppPlatform: String, Codable, Hashable, Sendable {
    case ios
    case android
    case web
    case unknown

    /// Unknown values decode as `.unknown`, so a newer service value never
    /// drops the whole project.
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = GrowthAppPlatform(rawValue: raw) ?? .unknown
    }
}

/// What only one service knows about a project. Shown only in that service's
/// own section.
enum GrowthProjectDetails: Codable, Hashable, Sendable {
    case firebase(
        projectNumber: String?,
        state: String?,
        hostingSite: String?,
        storageBucket: String?,
        realtimeDatabaseInstance: String?,
        locationId: String?
    )
}
