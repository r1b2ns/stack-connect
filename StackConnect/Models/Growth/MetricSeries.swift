import Foundation

/// One metric over a date range (Firebase Analytics dashboard; Amplitude
/// later: Dashboard REST API).
struct MetricSeries: NormalizedRecord {
    static let storageKey = "growth.metric"
    static let schemaVersion = 1

    let origin: RecordOrigin
    /// `GrowthProject.id` of the project the series belongs to.
    let projectId: String
    var metric: GrowthMetric
    var interval: MetricInterval
    var range: DateInterval
    var points: [MetricPoint]
    var details: MetricSeriesDetails?

    var id: String { origin.qualifiedId }
}

enum GrowthMetric: Codable, Hashable, Sendable {
    case activeUsers
    case newUsers
    case sessions
    case events(name: String)
    case revenue
}

enum MetricInterval: String, Codable, Hashable, Sendable {
    case day
    case week
    case month
}

struct MetricPoint: Codable, Hashable, Sendable {
    let date: Date
    let value: Double
}

enum MetricSeriesDetails: Codable, Hashable, Sendable {
    case firebase(propertyId: String?)
}
