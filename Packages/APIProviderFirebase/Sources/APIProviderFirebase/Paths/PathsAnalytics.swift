import Foundation

private let analyticsDataBaseURL = URL(string: "https://analyticsdata.googleapis.com")!

// MARK: - Analytics Data API property

/// Access the Google Analytics Data API for a specific property.
public struct AnalyticsDataProperty: Sendable {
    public let path: String

    /// Run an analytics report.
    ///
    /// `POST https://analyticsdata.googleapis.com/v1beta/properties/{propertyId}:runReport`
    public func runReport(_ body: RunReportRequest) -> Request<RunReportResponse> {
        Request(
            path: path + ":runReport",
            method: "POST",
            body: body,
            id: "analyticsData_runReport",
            customBaseURL: analyticsDataBaseURL
        )
    }

    /// Run up to 5 reports in one call (each entry leaves `property` unset).
    ///
    /// `POST https://analyticsdata.googleapis.com/v1beta/properties/{propertyId}:batchRunReports`
    public func batchRunReports(_ body: BatchRunReportsRequest) -> Request<BatchRunReportsResponse> {
        Request(
            path: path + ":batchRunReports",
            method: "POST",
            body: body,
            id: "analyticsData_batchRunReports",
            customBaseURL: analyticsDataBaseURL
        )
    }

    /// Run a realtime report (events from the last 30 minutes).
    ///
    /// `POST https://analyticsdata.googleapis.com/v1beta/properties/{propertyId}:runRealtimeReport`
    public func runRealtimeReport(_ body: RunRealtimeReportRequest) -> Request<RunRealtimeReportResponse> {
        Request(
            path: path + ":runRealtimeReport",
            method: "POST",
            body: body,
            id: "analyticsData_runRealtimeReport",
            customBaseURL: analyticsDataBaseURL
        )
    }
}
