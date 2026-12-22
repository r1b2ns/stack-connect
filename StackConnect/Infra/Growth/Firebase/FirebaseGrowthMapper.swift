import Foundation
import APIProviderFirebase

/// Pure mapping between Firebase API types and the shared Growth models, in
/// both directions. No network, no state: unit tested on its own.
///
/// | Firebase | Growth |
/// |---|---|
/// | project + its iOS / Android / Web apps | `GrowthProject` / `GrowthApp` |
/// | Remote Config parameter | `GrowthFlag` (variants + rules in condition order) |
/// | Remote Config condition | `Audience` |
/// | template version / ETag, parameter groups | `GrowthFlagsRevision` |
/// | Analytics `runReport` (DAU, 7-day, 28-day) | `MetricSeries` |
enum FirebaseGrowthMapper {

    // MARK: - Projects

    static func project(_ project: FirebaseProject, apps: [GrowthApp], accountId: String) -> GrowthProject {
        let projectId = project.projectId ?? project.id
        return GrowthProject(
            origin: RecordOrigin(accountId: accountId, provider: .firebase, externalId: projectId),
            name: project.displayName ?? project.projectId ?? "–",
            apps: apps.sorted { lhs, rhs in
                if lhs.platform.sortOrder != rhs.platform.sortOrder { return lhs.platform.sortOrder < rhs.platform.sortOrder }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            },
            region: nil,
            details: .firebase(
                projectNumber: project.projectNumber,
                state: project.state?.rawValue,
                hostingSite: project.resources?.hostingSite,
                storageBucket: project.resources?.storageBucket,
                realtimeDatabaseInstance: project.resources?.realtimeDatabaseInstance,
                locationId: project.resources?.locationId
            )
        )
    }

    static func app(_ app: IosApp) -> GrowthApp {
        GrowthApp(externalId: app.appId ?? app.id, name: app.displayName ?? app.bundleId ?? "–", platform: .ios, identifier: app.bundleId)
    }

    static func app(_ app: AndroidApp) -> GrowthApp {
        GrowthApp(externalId: app.appId ?? app.id, name: app.displayName ?? app.packageName ?? "–", platform: .android, identifier: app.packageName)
    }

    static func app(_ app: WebApp) -> GrowthApp {
        GrowthApp(externalId: app.appId ?? app.id, name: app.displayName ?? "–", platform: .web, identifier: app.appUrls?.first)
    }

    // MARK: - Remote Config → Growth

    /// The flags, audiences and revision of `template`, read with `etag`.
    static func document(template: RemoteConfigTemplate, etag: String, project: GrowthProject) -> GrowthFlagsDocument {
        let skeleton = GrowthFlagsDocument(project: project, flags: [], audiences: [], revision: nil)
        let conditions = template.conditions ?? []
        let audiences = conditions.enumerated().map { index, condition in
            audience(condition, at: index, in: skeleton)
        }
        let revision = self.revision(template: template, etag: etag)
        let order = Dictionary(conditions.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { first, _ in first })
        let flags = RemoteConfigTemplateService.entries(of: template).map { entry in
            flag(entry, conditionOrder: order, version: revision.version, in: skeleton)
        }
        return GrowthFlagsDocument(project: project, flags: flags, audiences: audiences, revision: revision)
    }

    static func audience(_ condition: RemoteConfigCondition, at index: Int, in document: GrowthFlagsDocument) -> Audience {
        Audience(
            origin: document.audienceOrigin(name: condition.name),
            projectId: document.projectId,
            name: condition.name,
            summary: condition.expression ?? "",
            size: nil,
            details: .firebase(expression: condition.expression ?? "", tagColor: condition.tagColor?.rawValue),
            description: condition.description,
            evaluationOrder: index
        )
    }

    /// `conditionOrder`: condition name → its index in the template. The rules
    /// follow it; a value for an unknown condition is kept as a variant and
    /// ruled last, so nothing is lost on a round trip.
    static func flag(
        _ entry: RemoteConfigTemplateService.Entry,
        conditionOrder: [String: Int],
        version: String?,
        in document: GrowthFlagsDocument
    ) -> GrowthFlag {
        let parameter = entry.parameter
        let type = valueType(parameter.valueType)
        let usesInAppDefault = parameter.defaultValue?.useInAppDefault == true
        let conditional = (parameter.conditionalValues ?? [:]).sorted { lhs, rhs in
            let left = conditionOrder[lhs.key] ?? .max
            let right = conditionOrder[rhs.key] ?? .max
            return left != right ? left < right : lhs.key < rhs.key
        }
        let variants = conditional.map { name, value in
            FlagVariant(key: name, name: nil, value: flagValue(value, type: type), managedValue: managedValue(value))
        }
        let rules = conditional.map { name, _ in
            FlagRule(audienceId: document.audienceId(name: name), variantKey: name, rolloutFraction: nil)
        }
        let hasDefaultValue = parameter.defaultValue != nil
        return GrowthFlag(
            origin: document.flagOrigin(key: entry.name),
            projectId: document.projectId,
            key: entry.name,
            description: parameter.description,
            valueType: type,
            defaultValue: usesInAppDefault ? nil : parameter.defaultValue?.value.map { FlagValue(text: $0, as: type) },
            variants: variants,
            rules: rules,
            isEnabled: true,
            kind: .flag,
            updatedAt: nil,
            details: .firebase(
                parameterGroup: entry.group,
                usesInAppDefault: usesInAppDefault,
                templateVersion: version,
                rawValueType: parameter.valueType?.rawValue ?? unspecifiedValueType,
                hasDefaultValue: hasDefaultValue
            ),
            managedDefaultValue: parameter.defaultValue.flatMap(managedValue)
        )
    }

    static func revision(template: RemoteConfigTemplate, etag: String) -> GrowthFlagsRevision {
        let groups = RemoteConfigTemplateService.groups(of: template)
        let version = template.version
        return GrowthFlagsRevision(
            token: etag,
            version: version?.versionNumber,
            updatedBy: version?.updateUser?.email ?? version?.updateUser?.name,
            updatedAt: version?.updateTime.flatMap(date(fromRFC3339:)),
            details: .firebase(parameterGroups: groups)
        )
    }

    /// The `rawValueType` of a parameter whose template sets no `valueType`
    /// (Remote Config reads it as a string).
    static let unspecifiedValueType = "PARAMETER_VALUE_TYPE_UNSPECIFIED"

    static func valueType(_ type: RemoteConfigParameter.ValueType?) -> FlagValueType {
        switch type {
        case .boolean: return .bool
        case .number: return .number
        case .json: return .json
        case .string, .unknown, nil: return .string
        }
    }

    /// `nil` for a value served from the app's own default, or managed by
    /// Firebase (`managedValue`).
    private static func flagValue(_ value: RemoteConfigParameterValue, type: FlagValueType) -> FlagValue? {
        if value.useInAppDefault == true || managedValue(value) != nil { return nil }
        return FlagValue(text: value.value ?? "", as: type)
    }

    /// The rollout, personalization or experiment behind `value`; `nil` for a
    /// value the user sets.
    static func managedValue(_ value: RemoteConfigParameterValue) -> FlagManagedValue? {
        if let rollout = value.rolloutValue {
            return .rollout(id: rollout.rolloutId, value: rollout.value, percent: rollout.percent)
        }
        if let personalization = value.personalizationValue {
            return .personalization(id: personalization.personalizationId)
        }
        if let experiment = value.experimentValue {
            return .experiment(
                id: experiment.experimentId,
                variants: experiment.variantValue?.map { .init(id: $0.variantId, value: $0.value, noChange: $0.noChange) },
                exposurePercent: experiment.exposurePercent
            )
        }
        return nil
    }

    /// The Remote Config value of a managed value, as it was read.
    static func parameterValue(_ managed: FlagManagedValue) -> RemoteConfigParameterValue {
        switch managed {
        case .rollout(let id, let value, let percent):
            return RemoteConfigParameterValue(rolloutValue: .init(rolloutId: id, value: value, percent: percent))
        case .personalization(let id):
            return RemoteConfigParameterValue(personalizationValue: .init(personalizationId: id))
        case .experiment(let id, let variants, let exposurePercent):
            return RemoteConfigParameterValue(experimentValue: .init(
                experimentId: id,
                variantValue: variants?.map { .init(variantId: $0.id, value: $0.value, noChange: $0.noChange) },
                exposurePercent: exposurePercent
            ))
        }
    }

    // MARK: - Growth → Remote Config

    /// The template to publish for `document`. Audiences become conditions
    /// in evaluation order, flags become parameters (in their group when
    /// they have one), and every group of the revision is kept.
    static func template(from document: GrowthFlagsDocument) -> RemoteConfigTemplate {
        let conditions = document.audiences.map(condition(from:))
        let entries = document.flags.map { flag in
            RemoteConfigTemplateService.Entry(name: flag.key, parameter: parameter(from: flag), group: flag.parameterGroup)
        }
        let groups: [GrowthParameterGroup]
        if case .firebase(let parameterGroups)? = document.revision?.details {
            groups = parameterGroups
        } else {
            groups = []
        }
        return RemoteConfigTemplateService.template(entries: entries, conditions: conditions, groups: groups)
    }

    static func condition(from audience: Audience) -> RemoteConfigCondition {
        let tagColor: RemoteConfigCondition.TagColor?
        if case .firebase(_, let color)? = audience.details {
            tagColor = color.flatMap(RemoteConfigCondition.TagColor.init(rawValue:))
        } else {
            tagColor = nil
        }
        let description = audience.description.flatMap { $0.isEmpty ? nil : $0 }
        return RemoteConfigCondition(
            name: audience.name,
            expression: audience.summary.isEmpty ? nil : audience.summary,
            tagColor: tagColor,
            description: description
        )
    }

    static func parameter(from flag: GrowthFlag) -> RemoteConfigParameter {
        let defaultValue: RemoteConfigParameterValue?
        if let managed = flag.managedDefaultValue {
            defaultValue = parameterValue(managed)
        } else if flag.usesInAppDefault {
            defaultValue = RemoteConfigParameterValue(useInAppDefault: true)
        } else {
            defaultValue = flag.defaultValue.map { RemoteConfigParameterValue(value: $0.text) }
        }
        var conditional: [String: RemoteConfigParameterValue] = [:]
        for variant in flag.variants {
            conditional[variant.key] = variant.managedValue.map(parameterValue)
                ?? variant.value.map { RemoteConfigParameterValue(value: $0.text) }
                ?? RemoteConfigParameterValue(useInAppDefault: true)
        }
        let description = flag.description.flatMap { $0.isEmpty ? nil : $0 }
        return RemoteConfigParameter(
            defaultValue: defaultValue,
            conditionalValues: conditional.isEmpty ? nil : conditional,
            description: description,
            valueType: publishedValueType(of: flag)
        )
    }

    /// The `valueType` written for `flag`: the one read from the template
    /// (none at all when it had none) while the user kept the type, else the
    /// type the user picked.
    static func publishedValueType(of flag: GrowthFlag) -> RemoteConfigParameter.ValueType? {
        if let raw = flag.firebaseRawValueType {
            let read = raw == unspecifiedValueType ? nil : RemoteConfigParameter.ValueType(rawValue: raw)
            if (read != nil || raw == unspecifiedValueType), valueType(read) == flag.valueType {
                return read
            }
        }
        return valueType(flag.valueType)
    }

    static func valueType(_ type: FlagValueType) -> RemoteConfigParameter.ValueType {
        switch type {
        case .bool: return .boolean
        case .number: return .number
        case .json: return .json
        case .string: return .string
        }
    }

    // MARK: - Analytics

    /// Active users per day over the report's dates: three series, the daily
    /// count (`.day`), the 7-day (`.week`) and the 28-day (`.month`) active
    /// users. Empty when the report has no row.
    static func activeUsersSeries(_ report: RunReportResponse, project: GrowthProject, propertyId: String) -> [MetricSeries] {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)

        var points: [MetricInterval: [MetricPoint]] = [:]
        let intervals: [MetricInterval] = [.day, .week, .month]
        for row in report.rows ?? [] {
            guard let text = row.dimensionValues?.first?.value, let date = formatter.date(from: text) else { continue }
            let values = row.metricValues ?? []
            for (index, interval) in intervals.enumerated() {
                let value = Double(values[safe: index]?.value ?? "0") ?? 0
                points[interval, default: []].append(MetricPoint(date: date, value: value))
            }
        }
        let dates = points.values.flatMap { $0.map(\.date) }
        guard let first = dates.min(), let last = dates.max() else { return [] }
        let range = DateInterval(start: first, end: last.addingTimeInterval(86_400))

        return intervals.map { interval in
            MetricSeries(
                origin: RecordOrigin(
                    accountId: project.origin.accountId,
                    provider: project.origin.provider,
                    externalId: "\(project.origin.externalId).activeUsers.\(interval.rawValue)"
                ),
                projectId: project.id,
                metric: .activeUsers,
                interval: interval,
                range: range,
                points: (points[interval] ?? []).sorted { $0.date < $1.date },
                details: .firebase(propertyId: propertyId)
            )
        }
    }

    // MARK: - Helpers

    static func date(fromRFC3339 text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

// MARK: - Firebase details helpers

extension GrowthFlag {

    /// Remote Config: the default value is the one compiled into the app.
    var usesInAppDefault: Bool {
        get {
            if case .firebase(_, let usesInAppDefault, _, _, _)? = details { return usesInAppDefault }
            return false
        }
        set {
            if case .firebase(let group, _, let version, let rawType, let hasDefault)? = details {
                details = .firebase(parameterGroup: group, usesInAppDefault: newValue, templateVersion: version, rawValueType: rawType, hasDefaultValue: hasDefault)
            } else if origin.provider == .firebase {
                details = .firebase(parameterGroup: nil, usesInAppDefault: newValue, templateVersion: nil)
            }
        }
    }

    /// Remote Config: the parameter group that owns the flag.
    var parameterGroup: String? {
        if case .firebase(let group, _, _, _, _)? = details { return group }
        return nil
    }

    /// Remote Config: the parameter's `valueType` as read (see
    /// `GrowthFlagDetails.firebase`).
    var firebaseRawValueType: String? {
        if case .firebase(_, _, _, let raw, _)? = details { return raw }
        return nil
    }

    /// Remote Config: the parameter was read without any default value.
    var hasNoDefaultValue: Bool {
        if case .firebase(_, let usesInAppDefault, _, _, let hasDefault)? = details, let hasDefault {
            return !hasDefault && !usesInAppDefault
        }
        return false
    }
}

extension Audience {

    /// Remote Config: the condition's tag color (raw API value).
    var firebaseTagColor: String? {
        if case .firebase(_, let color)? = details { return color }
        return nil
    }
}

extension GrowthAppPlatform {
    var sortOrder: Int {
        switch self {
        case .ios: return 0
        case .android: return 1
        case .web: return 2
        case .unknown: return 3
        }
    }
}
