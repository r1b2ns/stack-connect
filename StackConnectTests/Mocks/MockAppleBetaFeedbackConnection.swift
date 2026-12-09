import Foundation
@testable import StackConnect

/// In-memory `AppleBetaFeedbackConnecting`: serves `feedback` of each kind,
/// newest first, crash logs by id, and records every call.
final class MockAppleBetaFeedbackConnection: AppleBetaFeedbackConnecting, @unchecked Sendable {

    struct FetchRequest: Equatable {
        let kind: BetaFeedbackKind
        let appId: String
        let limit: Int
    }

    /// Answer of `supportsBetaFeedback()`.
    var supportsFeedback = true
    /// Every feedback the "server" holds (both kinds).
    var feedback: [BetaFeedbackModel] = []
    /// Crash logs by feedback id.
    var crashLogs: [String: String] = [:]
    /// Thrown by `fetchBetaFeedback` when set.
    var fetchError: Error?
    /// Thrown by `fetchCrashLog` when set.
    var crashLogError: Error?
    /// Thrown by `deleteBetaFeedback` when set.
    var deleteError: Error?

    private let lock = NSLock()
    private var _fetchRequests: [FetchRequest] = []
    private var _crashLogRequests: [String] = []
    private var _deletedIds: [String] = []

    var fetchRequests: [FetchRequest] { lock.withLock { _fetchRequests } }
    var crashLogRequests: [String] { lock.withLock { _crashLogRequests } }
    var deletedIds: [String] { lock.withLock { _deletedIds } }

    func supportsBetaFeedback() -> Bool { supportsFeedback }

    func fetchBetaFeedback(kind: BetaFeedbackKind, appId: String, limit: Int) async throws -> [BetaFeedbackModel] {
        lock.withLock { _fetchRequests.append(FetchRequest(kind: kind, appId: appId, limit: limit)) }
        if let fetchError { throw fetchError }
        let items = feedback
            .filter { $0.kind == kind }
            .sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
        return Array(items.prefix(limit))
    }

    func fetchCrashLog(feedbackId: String) async throws -> String? {
        lock.withLock { _crashLogRequests.append(feedbackId) }
        if let crashLogError { throw crashLogError }
        return crashLogs[feedbackId]
    }

    func deleteBetaFeedback(_ model: BetaFeedbackModel) async throws {
        lock.withLock { _deletedIds.append(model.id) }
        if let deleteError { throw deleteError }
        feedback.removeAll { $0.id == model.id }
    }
}

extension BetaFeedbackModel {

    /// A feedback for tests: only what the screens read is set.
    static func stub(
        id: String,
        kind: BetaFeedbackKind = .crash,
        hoursAgo: Double = 0,
        comment: String? = "It crashed",
        firstName: String? = "Maya",
        lastName: String? = "Lindqvist",
        email: String? = "maya@example.com",
        deviceModel: String? = "iPhone 16",
        osVersion: String? = "26.1",
        buildNumber: String? = "1232",
        screenshots: [BetaFeedbackScreenshotModel] = []
    ) -> BetaFeedbackModel {
        BetaFeedbackModel(
            id: id,
            kind: kind,
            createdDate: Date(timeIntervalSince1970: 1_800_000_000 - hoursAgo * 3_600),
            comment: comment,
            email: email,
            testerFirstName: firstName,
            testerLastName: lastName,
            deviceModel: deviceModel,
            osVersion: osVersion,
            deviceFamily: "IPHONE",
            devicePlatform: "IOS",
            appPlatform: "IOS",
            locale: "en_US",
            timeZone: "Europe/Berlin",
            architecture: "arm64e",
            connectionType: "WIFI",
            pairedAppleWatch: nil,
            batteryPercentage: 80,
            appUptimeInMilliseconds: 120_000,
            diskBytesAvailable: 50_000_000_000,
            diskBytesTotal: 128_000_000_000,
            screenWidthInPoints: 393,
            screenHeightInPoints: 852,
            buildBundleId: "com.example.app",
            buildId: "build-\(buildNumber ?? "")",
            buildNumber: buildNumber,
            buildUploadedDate: nil,
            screenshots: screenshots
        )
    }
}
