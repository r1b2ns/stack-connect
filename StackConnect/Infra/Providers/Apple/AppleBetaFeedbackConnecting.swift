import Foundation

/// The slice of `AppleAccountConnection` the TestFlight feedback screens need:
/// whether the provider offers tester feedback, read crash / screenshot
/// feedback, a crash log, and delete one. Lets the feedback ViewModels be
/// driven by a mock in tests.
protocol AppleBetaFeedbackConnecting: Sendable {
    /// Whether the account's provider has the `betaFeedback` capability.
    func supportsBetaFeedback() -> Bool

    /// The app's feedback of `kind`, newest first, at most `limit`.
    func fetchBetaFeedback(kind: BetaFeedbackKind, appId: String, limit: Int) async throws -> [BetaFeedbackModel]

    /// The crash log of a crash feedback, or `nil` when it has none.
    func fetchCrashLog(feedbackId: String) async throws -> String?

    func deleteBetaFeedback(_ feedback: BetaFeedbackModel) async throws
}

extension AppleAccountConnection: AppleBetaFeedbackConnecting {}
