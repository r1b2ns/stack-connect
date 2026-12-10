import SwiftUI
import APIProviderFirebase

/// The `accountCategories` gate of the Firebase entry points: while the flag
/// is ON a Firebase account opens the unified Growth screens (cached,
/// offline-first); while it is OFF every Firebase screen is the one it always
/// was. The only place that decides it, so the routes stay the same either way.
/// Live: a Remote Config change of the flag swaps an open screen
/// (`FeatureFlagReader`).
@MainActor
enum GrowthScreens {

    /// Which screens a Firebase account opens.
    enum Variant: Equatable {
        /// The Firebase modules (`FirebaseProjectList`, `RemoteConfig`, …).
        case firebase
        /// The Growth modules (`GrowthProjectList`, `GrowthFlags`, …).
        case growth
    }

    static func variant(_ featureFlags: FeatureFlags = .shared) -> Variant {
        featureFlags.isEnabled(.accountCategories) ? .growth : .firebase
    }

    /// The project list of a Firebase account.
    static func buildProjectList(account: AccountModel, featureFlags: FeatureFlags = .shared) -> some View {
        FeatureFlagReader {
            switch variant(featureFlags) {
            case .growth:
                GrowthProjectListViewFactory.build(account: account)
            case .firebase:
                FirebaseProjectListViewFactory.build(account: account)
            }
        }
    }

    /// The Remote Config deep link (App Shortcut): the project's flags while
    /// the flag is ON.
    static func buildRemoteConfig(project: FirebaseProjectModel, account: AccountModel, featureFlags: FeatureFlags = .shared) -> some View {
        FeatureFlagReader {
            switch variant(featureFlags) {
            case .growth:
                GrowthFlagsViewFactory.build(project: GrowthProject(firebase: project, accountId: account.id), account: account)
            case .firebase:
                RemoteConfigViewFactory.build(project: project, account: account)
            }
        }
    }
}

// MARK: - Menu sections

/// One row of the Growth project detail menu. Built from the service's
/// `GrowthCapability` set (`.projects` gives Apps).
enum GrowthMenuSection: String, CaseIterable, Identifiable, Hashable {
    case apps
    case flags
    case audiences
    case metrics
    case messaging

    var id: String { rawValue }

    /// The capability that shows the section.
    var capability: GrowthCapability {
        switch self {
        case .apps: return .projects
        case .flags: return .flags
        case .audiences: return .audiences
        case .metrics: return .metrics
        case .messaging: return .messaging
        }
    }

    /// The sections `capabilities` supports, in the default order.
    static func sections(for capabilities: ServiceCapabilities) -> [GrowthMenuSection] {
        allCases.filter { capabilities.supports($0.capability) }
    }

    /// The sections of the Firebase project screen's menu items
    /// (`FirebaseMenuItem.id`), in their order: Remote Config became Flags
    /// then Audiences, the Analytics dashboard Metrics. Unknown ids dropped.
    static func sections(fromFirebaseMenuItems items: [String]) -> [GrowthMenuSection] {
        var result: [GrowthMenuSection] = []
        for item in items {
            let mapped: [GrowthMenuSection]
            switch item {
            case "apps": mapped = [.apps]
            case "remoteConfig": mapped = [.flags, .audiences]
            case "messaging": mapped = [.messaging]
            case "analyticsDashboard": mapped = [.metrics]
            default: mapped = []
            }
            result += mapped.filter { !result.contains($0) }
        }
        return result
    }

    /// `stored` (raw values, the user's order) applied to `available`:
    /// unknown values are dropped, and sections missing from `stored` follow
    /// in their default order.
    static func ordered(_ available: [GrowthMenuSection], by stored: [String]?) -> [GrowthMenuSection] {
        guard let stored else { return available }
        let ordered = stored.compactMap(GrowthMenuSection.init(rawValue:)).filter(available.contains)
        return ordered + available.filter { !ordered.contains($0) }
    }

    var title: String {
        switch self {
        case .apps: return String(localized: "Apps")
        case .flags: return String(localized: "Flags", comment: "Growth project menu: the project's remote flags (Firebase Remote Config parameters).")
        case .audiences: return String(localized: "Audiences", comment: "Growth project menu: the project's audiences (Firebase Remote Config conditions).")
        case .metrics: return String(localized: "Metrics", comment: "Growth project menu: the project's usage metrics (active users).")
        case .messaging: return String(localized: "Messaging")
        }
    }

    var icon: String {
        switch self {
        case .apps: return "app.fill"
        case .flags: return "slider.horizontal.3"
        case .audiences: return "person.3.fill"
        case .metrics: return "chart.bar.fill"
        case .messaging: return "bell.fill"
        }
    }

    var color: Color {
        switch self {
        case .apps: return .blue
        case .flags: return .green
        case .audiences: return .indigo
        case .metrics: return .cyan
        case .messaging: return .purple
        }
    }

    var analyticsButton: AnalyticsButton {
        switch self {
        case .apps: return .apps
        case .flags: return .flags
        case .audiences: return .audiences
        case .metrics: return .metrics
        case .messaging: return .messaging
        }
    }
}

// MARK: - Firebase bridges

extension FirebaseProjectModel {

    /// The Firebase project of a Growth project, for the Firebase-only
    /// modules (Apps, Messaging). `nil` for another service's project.
    init?(growth project: GrowthProject) {
        guard project.origin.provider == .firebase else { return nil }
        var details: (number: String?, state: String?, hosting: String?, bucket: String?, database: String?, location: String?)
        if case .firebase(let number, let state, let hosting, let bucket, let database, let location)? = project.details {
            details = (number, state, hosting, bucket, database, location)
        }
        self.init(
            id: project.origin.externalId,
            displayName: project.name,
            projectId: project.origin.externalId,
            projectNumber: details.number,
            state: details.state,
            hostingSite: details.hosting,
            storageBucket: details.bucket,
            realtimeDatabaseInstance: details.database,
            locationId: details.location
        )
    }
}

extension GrowthProject {

    /// A Growth project for a Firebase project known only by id (the Remote
    /// Config deep link), with no apps yet.
    init(firebase project: FirebaseProjectModel, accountId: String) {
        self.init(
            origin: RecordOrigin(accountId: accountId, provider: .firebase, externalId: project.projectId),
            name: project.displayName,
            apps: [],
            region: nil,
            details: .firebase(
                projectNumber: project.projectNumber,
                state: project.state,
                hostingSite: project.hostingSite,
                storageBucket: project.storageBucket,
                realtimeDatabaseInstance: project.realtimeDatabaseInstance,
                locationId: project.locationId
            )
        )
    }

    /// Firebase: the project's state (`ACTIVE`, `DELETED`).
    var firebaseState: String? {
        if case .firebase(_, let state, _, _, _, _)? = details { return state }
        return nil
    }

    /// Firebase: the default resource location.
    var firebaseLocation: String? {
        if case .firebase(_, _, _, _, _, let location)? = details { return location }
        return nil
    }

    /// Firebase: the default Cloud Storage bucket.
    var firebaseStorageBucket: String? {
        if case .firebase(_, _, _, let bucket, _, _)? = details { return bucket }
        return nil
    }

    var descriptor: ServiceDescriptor {
        ServiceRegistry.descriptor(for: origin.provider)
    }
}

// MARK: - Flag value types

extension FlagValueType {

    static let editable: [FlagValueType] = [.string, .number, .bool, .json]

    /// The type names Remote Config shows, untranslated like the Remote
    /// Config screen.
    var displayName: String {
        switch self {
        case .string: return "String"
        case .number: return "Number"
        case .bool: return "Boolean"
        case .json: return "JSON"
        }
    }

    var iconName: String {
        switch self {
        case .string: return "textformat"
        case .number: return "number"
        case .bool: return "togglepower"
        case .json: return "curlybraces"
        }
    }

    var color: Color {
        switch self {
        case .string: return .blue
        case .number: return .orange
        case .bool: return .green
        case .json: return .purple
        }
    }
}

extension Audience {

    /// The tag color, gray when the service has none.
    var tagSwiftUIColor: Color {
        firebaseTagColor.flatMap(RemoteConfigCondition.TagColor.init(rawValue:)).swiftUIColor
    }
}
