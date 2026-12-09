import Foundation

/// A project: the pieces of one product, from any account, in one place
/// (plan `projects.md` §4). Holds references only (`ProjectLink`); the data
/// keeps coming from each account's own sync. Stored locally through
/// `PersistentStorable` under `storageId` (no iCloud).
struct ProjectModel: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var colorKey: ProjectColor
    var icon: ProjectIcon
    /// Any number of items per service, in the order they were linked. The
    /// same `LinkedItemRef` appears at most once (`ProjectStore` dedupes).
    var links: [ProjectLink]
    /// The project's dashboard (phase 2). Empty until then.
    var dashboard: [HomeWidgetConfiguration]
    /// Position in the projects list (ascending).
    var sortIndex: Int
    let createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        colorKey: ProjectColor = .blue,
        icon: ProjectIcon = .initials,
        links: [ProjectLink] = [],
        dashboard: [HomeWidgetConfiguration] = [],
        sortIndex: Int = 0,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.colorKey = colorKey
        self.icon = icon
        self.links = links
        self.dashboard = dashboard
        self.sortIndex = sortIndex
        self.createdAt = createdAt
    }

    // MARK: Storage

    /// Storage id of a project (`project.<uuid>`), following the dotted ids
    /// of the other stored documents (`version.<id>`, `googleplay-apps.<id>`).
    static func storageId(for id: UUID) -> String {
        "project.\(id.uuidString)"
    }

    var storageId: String { Self.storageId(for: id) }

    // MARK: Derived

    /// Up to two letters for the icon: the first letter of the first two
    /// words ("Clínica Vida" → "CV"), or the first two letters of a single
    /// word ("Stack" → "ST").
    var initials: String {
        Self.initials(of: name)
    }

    static func initials(of name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
        let letters: String
        if words.count >= 2 {
            letters = words.prefix(2).compactMap(\.first).map(String.init).joined()
        } else if let word = words.first {
            letters = String(word.prefix(2))
        } else {
            letters = ""
        }
        return letters.uppercased()
    }

    func contains(_ item: LinkedItemRef) -> Bool {
        links.contains { $0.item == item }
    }

    /// The services of the links, each once, in `ProjectLinkService` order.
    /// Unknown links are left out.
    var linkedServices: [ProjectLinkService] {
        let services = Set(links.compactMap(\.item.service))
        return ProjectLinkService.allCases.filter(services.contains)
    }

    /// The links a user can see (unknown ones are kept but never shown).
    var visibleLinks: [ProjectLink] {
        links.filter { $0.item.service != nil }
    }
}

// MARK: - Codable

extension ProjectModel {

    private enum CodingKeys: String, CodingKey {
        case id, name, colorKey, icon, links, dashboard, sortIndex, createdAt
    }

    /// Lenient where a newer version may write something this one doesn't
    /// know: an unknown icon falls back to the initials, a missing dashboard
    /// or sort index to their defaults. The project itself is never lost.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        colorKey = (try? container.decodeIfPresent(ProjectColor.self, forKey: .colorKey)) ?? .blue
        icon = (try? container.decodeIfPresent(ProjectIcon.self, forKey: .icon)) ?? .initials
        links = try container.decodeIfPresent([ProjectLink].self, forKey: .links) ?? []
        dashboard = (try? container.decodeIfPresent([HomeWidgetConfiguration].self, forKey: .dashboard)) ?? []
        sortIndex = try container.decodeIfPresent(Int.self, forKey: .sortIndex) ?? 0
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .distantPast
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(colorKey, forKey: .colorKey)
        try container.encode(icon, forKey: .icon)
        try container.encode(links, forKey: .links)
        try container.encode(dashboard, forKey: .dashboard)
        try container.encode(sortIndex, forKey: .sortIndex)
        try container.encode(createdAt, forKey: .createdAt)
    }
}

// MARK: - Link

/// One item of a project: a reference plus an optional label.
struct ProjectLink: Codable, Identifiable, Hashable {
    let id: UUID
    var item: LinkedItemRef
    /// Optional label, e.g. "Clínica Vida" for one app of a white-label product.
    var nickname: String?

    init(id: UUID = UUID(), item: LinkedItemRef, nickname: String? = nil) {
        self.id = id
        self.item = item
        self.nickname = nickname
    }
}

// MARK: - Icon

/// What the project's icon shows.
enum ProjectIcon: Codable, Hashable {
    /// The project's initials on its color.
    case initials
    /// The icon of one of its linked apps (phase 2 lets the user pick it).
    case linkedApp(linkId: UUID)
}
