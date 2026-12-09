import Foundation

// MARK: - Firebase Analytics Details (v1alpha)

/// Response from `GET v1alpha/projects/{projectId}/analyticsDetails`
public struct FirebaseAnalyticsDetailsResponse: Decodable {
    public let analyticsProperty: AnalyticsProperty?
    public let streamId: String?

    public struct AnalyticsProperty: Decodable {
        /// The Google Analytics property ID (numeric, e.g. "123456789")
        public let id: String?
        public let displayName: String?
    }
}

// MARK: - Analytics Data API (analyticsdata.googleapis.com)

/// Request body for `POST /v1beta/properties/{propertyId}:runReport`, and one
/// entry of a `batchRunReports` request.
///
/// A cohort report (`cohortSpec` set) must leave `dateRanges` empty: the
/// cohorts carry their own date ranges, and an empty list is not sent.
public struct RunReportRequest: Encodable {
    public let dimensions: [Dimension]?
    public let metrics: [Metric]
    public let dateRanges: [DateRange]
    public let orderBys: [OrderBy]?
    public let limit: Int?
    public let keepEmptyRows: Bool?
    public let cohortSpec: CohortSpec?

    public init(
        dimensions: [Dimension]? = nil,
        metrics: [Metric],
        dateRanges: [DateRange],
        orderBys: [OrderBy]? = nil,
        limit: Int? = nil,
        keepEmptyRows: Bool? = nil,
        cohortSpec: CohortSpec? = nil
    ) {
        self.dimensions = dimensions
        self.metrics = metrics
        self.dateRanges = dateRanges
        self.orderBys = orderBys
        self.limit = limit
        self.keepEmptyRows = keepEmptyRows
        self.cohortSpec = cohortSpec
    }

    private enum CodingKeys: String, CodingKey {
        case dimensions, metrics, dateRanges, orderBys, limit, keepEmptyRows, cohortSpec
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(dimensions, forKey: .dimensions)
        try container.encode(metrics, forKey: .metrics)
        if !dateRanges.isEmpty {
            try container.encode(dateRanges, forKey: .dateRanges)
        }
        try container.encodeIfPresent(orderBys, forKey: .orderBys)
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(keepEmptyRows, forKey: .keepEmptyRows)
        try container.encodeIfPresent(cohortSpec, forKey: .cohortSpec)
    }

    public struct Dimension: Encodable {
        public let name: String
        public init(name: String) { self.name = name }
    }

    public struct Metric: Encodable {
        public let name: String
        public init(name: String) { self.name = name }
    }

    public struct DateRange: Encodable {
        public let startDate: String
        public let endDate: String
        /// With several ranges, each row's `dateRange` dimension holds this
        /// name (`date_range_0`, `date_range_1`… when `nil`).
        public let name: String?
        public init(startDate: String, endDate: String, name: String? = nil) {
            self.startDate = startDate
            self.endDate = endDate
            self.name = name
        }
    }

    /// Order by a dimension or a metric (set one of them).
    public struct OrderBy: Encodable {
        public let dimension: DimensionOrderBy?
        public let metric: MetricOrderBy?
        public let desc: Bool?
        public init(dimension: DimensionOrderBy? = nil, metric: MetricOrderBy? = nil, desc: Bool? = nil) {
            self.dimension = dimension
            self.metric = metric
            self.desc = desc
        }
        public struct DimensionOrderBy: Encodable {
            public let dimensionName: String
            public init(dimensionName: String) { self.dimensionName = dimensionName }
        }
        public struct MetricOrderBy: Encodable {
            public let metricName: String
            public init(metricName: String) { self.metricName = metricName }
        }
    }

    /// The cohorts of a cohort report (dimensions `cohort` and
    /// `cohortNthDay` / `cohortNthWeek` / `cohortNthMonth`).
    public struct CohortSpec: Encodable {
        public let cohorts: [Cohort]
        public let cohortsRange: CohortsRange
        public let cohortReportSettings: CohortReportSettings?

        public init(cohorts: [Cohort], cohortsRange: CohortsRange, cohortReportSettings: CohortReportSettings? = nil) {
            self.cohorts = cohorts
            self.cohortsRange = cohortsRange
            self.cohortReportSettings = cohortReportSettings
        }

        public struct Cohort: Encodable {
            public let name: String
            /// Only `firstSessionDate` is supported by the API.
            public let dimension: String
            public let dateRange: DateRange
            public init(name: String, dimension: String = "firstSessionDate", dateRange: DateRange) {
                self.name = name
                self.dimension = dimension
                self.dateRange = dateRange
            }
        }

        public struct CohortsRange: Encodable {
            /// `DAILY`, `WEEKLY` or `MONTHLY`.
            public let granularity: String
            public let startOffset: Int?
            public let endOffset: Int
            public init(granularity: String, startOffset: Int? = nil, endOffset: Int) {
                self.granularity = granularity
                self.startOffset = startOffset
                self.endOffset = endOffset
            }
        }

        public struct CohortReportSettings: Encodable {
            public let accumulate: Bool
            public init(accumulate: Bool) { self.accumulate = accumulate }
        }
    }
}

/// Response from `POST /v1beta/properties/{propertyId}:runReport` (and each
/// report of `batchRunReports`).
public struct RunReportResponse: Decodable {
    public let dimensionHeaders: [DimensionHeader]?
    public let metricHeaders: [MetricHeader]?
    public let rows: [Row]?
    public let totals: [Row]?
    public let rowCount: Int?
    public let metadata: Metadata?

    public struct DimensionHeader: Decodable {
        public let name: String?
    }

    public struct MetricHeader: Decodable {
        public let name: String?
        public let type: String?
    }

    public struct Row: Decodable {
        public let dimensionValues: [DimensionValue]?
        public let metricValues: [MetricValue]?
    }

    public struct DimensionValue: Decodable {
        public let value: String?
    }

    public struct MetricValue: Decodable {
        public let value: String?
    }

    /// Report metadata: the property's currency (for revenue metrics) and time zone.
    public struct Metadata: Decodable {
        public let currencyCode: String?
        public let timeZone: String?
    }
}

// MARK: - Batch reports

/// Request body for `POST /v1beta/properties/{propertyId}:batchRunReports`
/// (up to 5 reports, answered in order).
public struct BatchRunReportsRequest: Encodable {
    public let requests: [RunReportRequest]
    public init(requests: [RunReportRequest]) {
        self.requests = requests
    }
}

/// Response from `POST /v1beta/properties/{propertyId}:batchRunReports`.
public struct BatchRunReportsResponse: Decodable {
    public let reports: [RunReportResponse]?
}

// MARK: - Realtime report

/// Request body for `POST /v1beta/properties/{propertyId}:runRealtimeReport`
/// (the last 30 minutes by default).
public struct RunRealtimeReportRequest: Encodable {
    public let dimensions: [RunReportRequest.Dimension]?
    public let metrics: [RunReportRequest.Metric]
    public let limit: Int?
    /// e.g. `["TOTAL"]` to get `totals` in the response.
    public let metricAggregations: [String]?

    public init(
        dimensions: [RunReportRequest.Dimension]? = nil,
        metrics: [RunReportRequest.Metric],
        limit: Int? = nil,
        metricAggregations: [String]? = nil
    ) {
        self.dimensions = dimensions
        self.metrics = metrics
        self.limit = limit
        self.metricAggregations = metricAggregations
    }

    private enum CodingKeys: String, CodingKey {
        case dimensions, metrics, limit, metricAggregations
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(dimensions, forKey: .dimensions)
        try container.encode(metrics, forKey: .metrics)
        try container.encodeIfPresent(limit, forKey: .limit)
        try container.encodeIfPresent(metricAggregations, forKey: .metricAggregations)
    }
}

/// Response from `POST /v1beta/properties/{propertyId}:runRealtimeReport`.
public struct RunRealtimeReportResponse: Decodable {
    public let dimensionHeaders: [RunReportResponse.DimensionHeader]?
    public let metricHeaders: [RunReportResponse.MetricHeader]?
    public let rows: [RunReportResponse.Row]?
    public let totals: [RunReportResponse.Row]?
    public let rowCount: Int?
}
