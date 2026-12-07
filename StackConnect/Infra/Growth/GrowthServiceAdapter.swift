import Foundation

// MARK: - Service adapter

/// What a Growth service (Firebase today, Amplitude later) offers: one facet
/// per `GrowthCapability` it supports. Each facet fetches from the service's
/// API and normalizes the result into the shared Growth models, and writes go
/// the other way (shared model in, service call out). Screens and sync only
/// ever talk to this protocol, never to a service's API types.
///
/// Plan `unified-account-categories.md` §4. Flags and audiences share one
/// facet: on Remote Config both live in one template, read and published as a
/// whole with one concurrency token.
protocol GrowthServiceAdapter: Sendable {
    var provider: ProviderType { get }
    var projects: any GrowthProjectsAdapting { get }
    /// `nil` when the service has no flags (capability `.flags`).
    var flags: (any GrowthFlagsAdapting)? { get }
    /// `nil` when the service has no metrics (capability `.metrics`).
    var metrics: (any GrowthMetricsAdapting)? { get }
}

/// Projects and their apps (capability `.projects`).
protocol GrowthProjectsAdapting: Sendable {
    /// Every project the credentials reach, with its apps. The account's scope
    /// is applied by the caller (`GrowthScope`).
    func fetchProjects() async throws -> [GrowthProject]
}

/// Flags and audiences (capabilities `.flags` and `.audiences`).
protocol GrowthFlagsAdapting: Sendable {
    var traits: GrowthFlagsTraits { get }
    /// The project's flags, audiences and the revision they were read at.
    func fetchDocument(for project: GrowthProject) async throws -> GrowthFlagsDocument
    /// Publishes `document` (every flag and audience of the project) on top of
    /// `document.revision`. The service refuses it when the project changed
    /// since (Remote Config: the template ETag).
    /// - Returns: the document as the service stored it, with its new revision.
    func publish(_ document: GrowthFlagsDocument) async throws -> GrowthFlagsDocument
}

/// Metrics (capability `.metrics`).
protocol GrowthMetricsAdapting: Sendable {
    /// The project's series over the last `days` days.
    func fetchMetrics(for project: GrowthProject, days: Int) async throws -> [MetricSeries]
}

// MARK: - Traits

/// What a service supports for flags and audiences. The shared screens hide
/// or disable what a service can't do, the same way `CustomerReviewsTraits`
/// works for reviews.
struct GrowthFlagsTraits: Hashable, Sendable {
    /// A flag can be switched on / off (Amplitude). Remote Config: `false`,
    /// `GrowthFlag.isEnabled` is read-only there.
    var canToggleFlags: Bool
    /// Audiences can be created, edited, reordered and deleted.
    var canEditAudiences: Bool
    /// Audiences have an evaluation order the user can change.
    var hasAudienceOrder: Bool
    /// A flag or variant can fall back to the value compiled into the app.
    var supportsInAppDefault: Bool
    /// Edits are staged locally, then published together (Remote Config).
    var publishesAsDocument: Bool

    static let firebase = GrowthFlagsTraits(
        canToggleFlags: false,
        canEditAudiences: true,
        hasAudienceOrder: true,
        supportsInAppDefault: true,
        publishesAsDocument: true
    )
}

// MARK: - Errors

/// Errors the Growth adapters raise themselves (service errors pass through
/// unchanged, so the screens keep their existing messages and recovery).
enum GrowthAdapterError: Error, Equatable {
    /// The project has no analytics property to read metrics from.
    case noMetricsSource
    /// A write was attempted without a revision read from the service (or
    /// the service sent none): refresh first.
    case missingRevision
    /// The service refused a write because the data changed elsewhere since
    /// it was read: refresh (the unpublished edits are lost).
    case conflict
}

extension GrowthAdapterError {
    /// The message a failed publish shows for this error.
    var publishMessage: String? {
        switch self {
        case .missingRevision:
            return String(localized: "The current version of these flags is unknown. Refresh to get the latest, then publish again.", comment: "Growth flags publish failure: the service sent no revision (ETag) to publish on top of.")
        case .conflict:
            return String(localized: "These flags changed elsewhere. Refresh to get the latest; your edits will be lost.", comment: "Growth flags publish failure: someone else published a change since the flags were loaded.")
        case .noMetricsSource:
            return nil
        }
    }
}

// MARK: - Factory

/// Builds the adapter of an account, `nil` when its credentials are missing
/// or unusable. The one seam between the Growth screens / sync and the
/// services.
@MainActor
protocol GrowthAdapterMaking {
    func makeAdapter(for account: AccountModel) -> (any GrowthServiceAdapter)?
}
