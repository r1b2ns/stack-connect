import Foundation

// MARK: - Kind

/// The widgets Now can show (plan `now-tab.md` §2). The first five are
/// Today's sections; the others are declared now and offered once their
/// task builds them (`isAvailable`).
enum NowWidgetKind: String, Codable, CaseIterable, Hashable, Sendable {
    // The current sections.
    case live, attention, numbers, activity, reviews
    // Stores.
    case releaseRadar, ratings, betaFeedback, expirations
    // Code & CI/CD.
    case pipelinesHealth, pullRequests
    // Growth and projects.
    case realtime, stability, remoteConfig, projectSpotlight

    /// Built and offered on Now and in the Widgets gallery. Every kind is
    /// built (Phase D done); a kind added later stays off here until its
    /// task builds it.
    var isAvailable: Bool {
        switch self {
        case .live, .attention, .numbers, .activity, .reviews,
             .releaseRadar, .ratings, .betaFeedback, .expirations, .pipelinesHealth, .pullRequests,
             .realtime, .stability, .remoteConfig, .projectSpotlight:
            return true
        }
    }

    /// The account types that feed the kind: without one of them the Widgets
    /// gallery offers to connect one instead of Add (Q5). Empty for the kinds
    /// any account feeds.
    var accountTypes: Set<ProviderType> {
        switch self {
        case .releaseRadar, .ratings:               return [.apple, .googlePlay]
        case .betaFeedback, .expirations:           return [.apple]
        case .realtime, .stability, .remoteConfig:  return [.firebase]
        case .pipelinesHealth, .pullRequests:       return [.github, .gitlab, .azureDevOps]
        case .live, .attention, .numbers, .activity, .reviews, .projectSpotlight:
            return []
        }
    }

    /// The kinds that are offered now, in declaration order.
    static var available: [NowWidgetKind] {
        allCases.filter(\.isAvailable)
    }

    /// The Today section the kind shows, for the five current kinds.
    var section: TodaySection? {
        switch self {
        case .live:      return .live
        case .attention: return .attention
        case .numbers:   return .numbers
        case .activity:  return .activity
        case .reviews:   return .reviews
        case .releaseRadar, .ratings, .betaFeedback, .expirations, .pipelinesHealth, .pullRequests,
             .realtime, .stability, .remoteConfig, .projectSpotlight:
            return nil
        }
    }

    /// The kind that shows `section`.
    init(section: TodaySection) {
        switch section {
        case .live:      self = .live
        case .attention: self = .attention
        case .numbers:   self = .numbers
        case .activity:  self = .activity
        case .reviews:   self = .reviews
        }
    }

    /// Kinds that read one Firebase project or one project: they pin it
    /// (`NowWidgetConfiguration.target`) and may appear once per target.
    var pinsTarget: Bool {
        switch self {
        case .realtime, .stability, .remoteConfig, .projectSpotlight: return true
        default:                                                      return false
        }
    }

    /// List widgets show at most `NowWidgetLayout.listItemLimit` items, then
    /// "See all" (§1). Summary widgets have no "See all".
    var isList: Bool {
        switch self {
        case .live, .attention, .activity, .reviews, .releaseRadar, .pipelinesHealth, .pullRequests,
             .betaFeedback, .expirations:
            return true
        // Remote Config shows one template in short: no list.
        case .numbers, .ratings, .realtime, .stability, .remoteConfig, .projectSpotlight:
            return false
        }
    }

    /// The `kind` analytics value (a fixed value, the raw value in snake case).
    var analyticsValue: String {
        switch self {
        case .live:             return "live"
        case .attention:        return "attention"
        case .numbers:          return "numbers"
        case .activity:         return "activity"
        case .reviews:          return "reviews"
        case .releaseRadar:     return "release_radar"
        case .ratings:          return "ratings"
        case .betaFeedback:     return "beta_feedback"
        case .expirations:      return "expirations"
        case .pipelinesHealth:  return "pipelines_health"
        case .pullRequests:     return "pull_requests"
        case .realtime:         return "realtime"
        case .stability:        return "stability"
        case .remoteConfig:     return "remote_config"
        case .projectSpotlight: return "project_spotlight"
        }
    }
}

// MARK: - Target

/// What a target-pinning widget reads.
enum NowWidgetTarget: Codable, Hashable, Sendable {
    /// One Firebase project of one account (realtime, stability, Remote
    /// Config).
    case firebaseProject(accountId: String, projectId: String)
    /// One StackConnect project (project spotlight).
    case project(id: UUID)
}

// MARK: - Configuration

/// One widget on Now.
struct NowWidgetConfiguration: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let kind: NowWidgetKind
    /// Kinds that read one Firebase project or one project pin it here; nil
    /// otherwise.
    var target: NowWidgetTarget?

    init(id: UUID = UUID(), kind: NowWidgetKind, target: NowWidgetTarget? = nil) {
        self.id = id
        self.kind = kind
        self.target = kind.pinsTarget ? target : nil
    }

    /// Two configurations with the same identity can't both be on Now: one
    /// per kind, or one per kind and target for the target-pinning kinds.
    var uniquenessKey: String {
        guard kind.pinsTarget, let target else { return kind.rawValue }
        switch target {
        case .firebaseProject(let accountId, let projectId): return "\(kind.rawValue)|firebase|\(accountId)|\(projectId)"
        case .project(let id):                               return "\(kind.rawValue)|project|\(id.uuidString)"
        }
    }
}

// MARK: - Layout

/// Now's widgets in screen order (plan `now-tab.md` §2). Saved by
/// `NowWidgetLayoutStore` under `now.widgetLayout`.
struct NowWidgetLayout: Hashable, Sendable {

    static let currentVersion = 1
    /// The most items a list widget shows on Now (decided 2026-12-17).
    static let listItemLimit = 4
    /// First launch, for everyone (Q1, Q8 default).
    static let defaultKinds: [NowWidgetKind] = [.live, .attention, .numbers, .activity, .reviews]

    var version: Int
    /// Order on screen. Live is an ordinary entry: it can be moved or
    /// removed, and no kind is duplicated (one per kind, except the kinds
    /// that pin a target: one per target).
    private(set) var widgets: [NowWidgetConfiguration]

    init(version: Int = NowWidgetLayout.currentVersion, widgets: [NowWidgetConfiguration]) {
        self.version = version
        self.widgets = Self.unique(widgets)
    }

    /// The layout of a first launch (fresh ids).
    static func makeDefault() -> NowWidgetLayout {
        NowWidgetLayout(widgets: defaultKinds.map { NowWidgetConfiguration(kind: $0) })
    }

    var kinds: [NowWidgetKind] { widgets.map(\.kind) }

    func contains(_ kind: NowWidgetKind) -> Bool {
        widgets.contains { $0.kind == kind }
    }

    // MARK: Changes

    /// Appends a widget. `false` (nothing changes) when the same widget is
    /// already on Now.
    @discardableResult
    mutating func add(_ kind: NowWidgetKind, target: NowWidgetTarget? = nil) -> Bool {
        let configuration = NowWidgetConfiguration(kind: kind, target: target)
        guard !widgets.contains(where: { $0.uniquenessKey == configuration.uniquenessKey }) else { return false }
        widgets.append(configuration)
        return true
    }

    /// Removes the widget `id`. `false` when it isn't on Now.
    @discardableResult
    mutating func remove(id: UUID) -> Bool {
        guard let index = widgets.firstIndex(where: { $0.id == id }) else { return false }
        widgets.remove(at: index)
        return true
    }

    /// Moves the widget `id` so it ends at `index` (clamped). `false` when it
    /// isn't on Now or doesn't move.
    @discardableResult
    mutating func move(id: UUID, to index: Int) -> Bool {
        guard let from = widgets.firstIndex(where: { $0.id == id }) else { return false }
        let to = min(max(index, 0), widgets.count - 1)
        guard from != to else { return false }
        let widget = widgets.remove(at: from)
        widgets.insert(widget, at: to)
        return true
    }

    // MARK: Rules

    /// The first of each widget stays (one per kind, or per kind and target).
    private static func unique(_ widgets: [NowWidgetConfiguration]) -> [NowWidgetConfiguration] {
        var seenKeys = Set<String>()
        var seenIds = Set<UUID>()
        return widgets.filter { seenKeys.insert($0.uniquenessKey).inserted && seenIds.insert($0.id).inserted }
    }
}

// MARK: - Codable

extension NowWidgetLayout: Codable {

    private enum CodingKeys: String, CodingKey {
        case version, widgets
    }

    /// Unknown kinds (a layout saved by a newer version, then a downgrade)
    /// are dropped; the rest of the layout is kept. Duplicates are dropped.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decodeIfPresent(Int.self, forKey: .version) ?? Self.currentVersion
        let entries = try container.decodeIfPresent([LossyConfiguration].self, forKey: .widgets) ?? []
        self.init(version: version, widgets: entries.compactMap(\.value))
        migrate()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(version, forKey: .version)
        try container.encode(widgets, forKey: .widgets)
    }

    /// Brings an older layout to `currentVersion`. Version 1 is the first.
    private mutating func migrate() {
        version = Self.currentVersion
    }

    /// One saved widget, or nil when it can't be read (an unknown kind).
    private struct LossyConfiguration: Decodable {
        let value: NowWidgetConfiguration?

        init(from decoder: Decoder) throws {
            value = try? NowWidgetConfiguration(from: decoder)
        }
    }
}

// MARK: - Analytics

/// The `total` of `now_widget_see_all`: a widget's item count, bucketed
/// (fixed values, plan `now-tab.md` §5).
enum NowWidgetTotalBucket: String, CaseIterable, Sendable {
    case upTo4 = "1-4"
    case from5To20 = "5-20"
    case over20 = "21+"

    init(total: Int) {
        switch total {
        case ...4:   self = .upTo4
        case 5...20: self = .from5To20
        default:     self = .over20
        }
    }
}
