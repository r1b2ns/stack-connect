import Foundation

// MARK: - Remote Config Template

/// The full Remote Config template returned by `GET /v1/projects/{projectId}/remoteConfig`.
public struct RemoteConfigTemplate: Codable, Sendable {
    /// Remote Config conditions.
    public var conditions: [RemoteConfigCondition]?

    /// All parameters keyed by name.
    public var parameters: [String: RemoteConfigParameter]?

    /// Parameter groups keyed by group name.
    public var parameterGroups: [String: RemoteConfigParameterGroup]?

    /// Version metadata (read-only, returned by GET).
    public let version: RemoteConfigVersion?

    public init(
        conditions: [RemoteConfigCondition]? = nil,
        parameters: [String: RemoteConfigParameter]? = nil,
        parameterGroups: [String: RemoteConfigParameterGroup]? = nil,
        version: RemoteConfigVersion? = nil
    ) {
        self.conditions = conditions
        self.parameters = parameters
        self.parameterGroups = parameterGroups
        self.version = version
    }
}

// MARK: - Condition

public struct RemoteConfigCondition: Codable, Identifiable, Hashable, Sendable {
    public var name: String
    public var expression: String?
    public var tagColor: TagColor?
    public var description: String?

    public var id: String { name }

    public init(name: String, expression: String? = nil, tagColor: TagColor? = nil, description: String? = nil) {
        self.name = name
        self.expression = expression
        self.tagColor = tagColor
        self.description = description
    }

    /// The condition's color in the console. A color this version doesn't know
    /// is kept as `.unknown` and sent back unchanged, so it never fails the
    /// decoding of the whole template.
    public enum TagColor: RawRepresentable, Codable, CaseIterable, Hashable, Sendable {
        case unspecified
        case blue
        case brown
        case cyan
        case deepOrange
        case green
        case indigo
        case lime
        case orange
        case pink
        case purple
        case teal
        /// The raw API value of a color added to the API later.
        case unknown(String)

        /// The known colors (never `.unknown`).
        public static let allCases: [TagColor] = [
            .unspecified, .blue, .brown, .cyan, .deepOrange, .green, .indigo, .lime, .orange, .pink, .purple, .teal
        ]

        public init(rawValue: String) {
            self = Self.allCases.first { $0.rawValue == rawValue } ?? .unknown(rawValue)
        }

        public var rawValue: String {
            switch self {
            case .unspecified: return "CONDITION_DISPLAY_COLOR_UNSPECIFIED"
            case .blue: return "BLUE"
            case .brown: return "BROWN"
            case .cyan: return "CYAN"
            case .deepOrange: return "DEEP_ORANGE"
            case .green: return "GREEN"
            case .indigo: return "INDIGO"
            case .lime: return "LIME"
            case .orange: return "ORANGE"
            case .pink: return "PINK"
            case .purple: return "PURPLE"
            case .teal: return "TEAL"
            case .unknown(let raw): return raw
            }
        }

        public init(from decoder: Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }
}

// MARK: - Parameter

public struct RemoteConfigParameter: Codable, Hashable, Sendable {
    public var defaultValue: RemoteConfigParameterValue?
    public var conditionalValues: [String: RemoteConfigParameterValue]?
    public var description: String?
    public var valueType: ValueType?

    public init(
        defaultValue: RemoteConfigParameterValue? = nil,
        conditionalValues: [String: RemoteConfigParameterValue]? = nil,
        description: String? = nil,
        valueType: ValueType? = nil
    ) {
        self.defaultValue = defaultValue
        self.conditionalValues = conditionalValues
        self.description = description
        self.valueType = valueType
    }

    /// The parameter's data type. A type this version doesn't know is kept as
    /// `.unknown` and sent back unchanged, so it never fails the decoding of
    /// the whole template.
    public enum ValueType: RawRepresentable, Codable, CaseIterable, Hashable, Sendable {
        case string
        case number
        case boolean
        case json
        /// The raw API value of a type added to the API later (or
        /// `PARAMETER_VALUE_TYPE_UNSPECIFIED`).
        case unknown(String)

        /// The known types (never `.unknown`).
        public static let allCases: [ValueType] = [.string, .number, .boolean, .json]

        public init(rawValue: String) {
            self = Self.allCases.first { $0.rawValue == rawValue } ?? .unknown(rawValue)
        }

        public var rawValue: String {
            switch self {
            case .string: return "STRING"
            case .number: return "NUMBER"
            case .boolean: return "BOOLEAN"
            case .json: return "JSON"
            case .unknown(let raw): return raw
            }
        }

        public init(from decoder: Decoder) throws {
            self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }
    }
}

// MARK: - Parameter Value

/// A parameter's default or conditional value: exactly one of its fields is
/// set. The rollout, personalization and experiment ones are managed in the
/// Firebase console: this package only carries them, so that publishing a
/// template sends them back as they were read.
public struct RemoteConfigParameterValue: Codable, Hashable, Sendable {
    public var value: String?
    public var useInAppDefault: Bool?
    public var rolloutValue: RemoteConfigRolloutValue?
    public var personalizationValue: RemoteConfigPersonalizationValue?
    public var experimentValue: RemoteConfigExperimentValue?

    public init(
        value: String? = nil,
        useInAppDefault: Bool? = nil,
        rolloutValue: RemoteConfigRolloutValue? = nil,
        personalizationValue: RemoteConfigPersonalizationValue? = nil,
        experimentValue: RemoteConfigExperimentValue? = nil
    ) {
        self.value = value
        self.useInAppDefault = useInAppDefault
        self.rolloutValue = rolloutValue
        self.personalizationValue = personalizationValue
        self.experimentValue = experimentValue
    }
}

/// A value being rolled out to a percentage of the users.
public struct RemoteConfigRolloutValue: Codable, Hashable, Sendable {
    public var rolloutId: String?
    public var value: String?
    public var percent: Double?

    public init(rolloutId: String? = nil, value: String? = nil, percent: Double? = nil) {
        self.rolloutId = rolloutId
        self.value = value
        self.percent = percent
    }
}

/// A value picked per user by a Remote Config personalization.
public struct RemoteConfigPersonalizationValue: Codable, Hashable, Sendable {
    public var personalizationId: String?

    public init(personalizationId: String? = nil) {
        self.personalizationId = personalizationId
    }
}

/// A value served by an A/B test.
public struct RemoteConfigExperimentValue: Codable, Hashable, Sendable {
    public var experimentId: String?
    public var variantValue: [Variant]?
    /// Share of the users the experiment runs on.
    public var exposurePercent: Double?

    public init(experimentId: String? = nil, variantValue: [Variant]? = nil, exposurePercent: Double? = nil) {
        self.experimentId = experimentId
        self.variantValue = variantValue
        self.exposurePercent = exposurePercent
    }

    /// One variant: its value, or `noChange` when it keeps the current one.
    public struct Variant: Codable, Hashable, Sendable {
        public var variantId: String?
        public var value: String?
        public var noChange: Bool?

        public init(variantId: String? = nil, value: String? = nil, noChange: Bool? = nil) {
            self.variantId = variantId
            self.value = value
            self.noChange = noChange
        }
    }
}

// MARK: - Parameter Group

public struct RemoteConfigParameterGroup: Codable, Hashable, Sendable {
    public var description: String?
    public var parameters: [String: RemoteConfigParameter]?

    public init(description: String? = nil, parameters: [String: RemoteConfigParameter]? = nil) {
        self.description = description
        self.parameters = parameters
    }
}

// MARK: - Version

public struct RemoteConfigVersion: Codable, Hashable, Sendable {
    public let versionNumber: String?
    public let updateOrigin: String?
    public let updateType: String?
    public let updateUser: UpdateUser?
    public let updateTime: String?
    public let description: String?
    /// The version this one went back to; only set when `updateType` is
    /// `ROLLBACK`.
    public let rollbackSource: String?
    /// Published before version history existed, so without its metadata.
    public let isLegacy: Bool?

    public struct UpdateUser: Codable, Hashable, Sendable {
        public let email: String?
        public let name: String?
        public let imageUrl: String?
    }
}

// MARK: - List Versions Response

public struct ListRemoteConfigVersionsResponse: Decodable, Sendable {
    public let versions: [RemoteConfigVersion]?
    public let nextPageToken: String?
}

// MARK: - Rollback Request

public struct RollbackRemoteConfigRequest: Encodable {
    public let versionNumber: String

    public init(versionNumber: String) {
        self.versionNumber = versionNumber
    }

    enum CodingKeys: String, CodingKey {
        case versionNumber = "version_number"
    }
}
