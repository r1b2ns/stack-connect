import Foundation
@testable import StackConnect

/// Builders for normalized records used across the Normalized tests.
enum NormalizedFixtures {

    static func origin(_ accountId: String, _ externalId: String, provider: ProviderType = .firebase) -> RecordOrigin {
        RecordOrigin(accountId: accountId, provider: provider, externalId: externalId)
    }

    static func flag(
        account: String,
        key: String,
        project: String = "project-1",
        defaultValue: FlagValue? = .bool(false)
    ) -> GrowthFlag {
        GrowthFlag(
            origin: origin(account, "\(project).\(key)"),
            projectId: "\(account).\(project)",
            key: key,
            description: "Flag \(key)",
            valueType: .bool,
            defaultValue: defaultValue,
            variants: [],
            rules: [],
            isEnabled: true,
            kind: .flag,
            updatedAt: nil,
            details: .firebase(parameterGroup: nil, usesInAppDefault: false, templateVersion: "1")
        )
    }

    static func project(account: String, id: String = "project-1", name: String = "Project") -> GrowthProject {
        GrowthProject(
            origin: origin(account, id),
            name: name,
            apps: [GrowthApp(externalId: "1:123:ios:abc", name: "iOS", platform: .ios, identifier: "com.example")],
            region: nil,
            details: nil
        )
    }

    static func audience(account: String, id: String = "beta") -> Audience {
        Audience(
            origin: origin(account, "project-1.\(id)"),
            projectId: "\(account).project-1",
            name: id,
            summary: "app.version >= '2.0'",
            size: nil,
            details: .firebase(expression: "app.version >= '2.0'", tagColor: "BLUE")
        )
    }

    static func series(account: String) -> MetricSeries {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        return MetricSeries(
            origin: origin(account, "project-1.activeUsers.day"),
            projectId: "\(account).project-1",
            metric: .activeUsers,
            interval: .day,
            range: DateInterval(start: start, duration: 86_400 * 2),
            points: [MetricPoint(date: start, value: 10), MetricPoint(date: start.addingTimeInterval(86_400), value: 12)],
            details: .firebase(propertyId: "properties/1")
        )
    }
}
