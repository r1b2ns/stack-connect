import Foundation

// MARK: - Output

/// Why an item is suggested for a project (plan `projects.md` §6).
enum ProjectSuggestionReason: Hashable, Sendable {
    /// The item the suggestions start from.
    case origin
    /// Same bundle ID / package name, in another store or account.
    case samePackage
    /// A Firebase project registers the app's bundle ID / package name (or
    /// the app is registered in the same Firebase project as the origin).
    case bundleRegisteredInFirebase
    /// A variant of the same app (`.hml`, `.staging`, `.beta`…): the user
    /// may keep it in a separate project, so it is suggested unchecked.
    case variantOfSameApp
    /// Only the names match: a weak match, suggested unchecked.
    case similarName
    /// A repository named like the app (or like its bundle ID's last
    /// component). Checked only when its name is the app's name exactly.
    case repositoryName
}

/// One suggested item, with why it is suggested and whether it starts checked.
struct SuggestedLink: Identifiable, Hashable {
    let item: LinkedItemRef
    let title: String
    /// Bundle ID, package name, project ID or repository path.
    let detail: String?
    let iconURL: URL?
    let reason: ProjectSuggestionReason
    /// Exact matches start checked; variants and name-only matches don't.
    let isPreselected: Bool

    var id: LinkedItemRef { item }

    /// The reason as a caption under the item.
    var reasonCaption: String {
        switch reason {
        case .origin:
            return String(localized: "The app you started from", comment: "Project suggestions: caption of the app the project starts from.")
        case .samePackage:
            return String(localized: "Same bundle ID or package name", comment: "Project suggestions: caption of an app with the same bundle ID / package name in another store or account.")
        case .bundleRegisteredInFirebase:
            if item.service == .firebase {
                return String(localized: "Bundle ID registered in this Firebase project", comment: "Project suggestions: caption of a Firebase project that registers the app's bundle ID or package name.")
            }
            return String(localized: "Registered in the same Firebase project", comment: "Project suggestions: caption of an app registered in the same Firebase project as the app the project starts from.")
        case .variantOfSameApp:
            return String(localized: "Looks like a variant (staging, beta…), check it", comment: "Project suggestions: caption of a variant of the same app (e.g. a homologation build), suggested unchecked.")
        case .similarName:
            return String(localized: "Similar name, check it", comment: "Project suggestions: caption of an item whose name only looks like the app's, suggested unchecked.")
        case .repositoryName:
            if isPreselected {
                return String(localized: "Repository named like the app", comment: "Project suggestions: caption of a repository whose name is the app's name, suggested checked.")
            }
            return String(localized: "Repository with a similar name, check it", comment: "Project suggestions: caption of a repository whose name only looks like the app's (or its bundle ID), suggested unchecked.")
        }
    }
}

/// Items that look like one product, none of them in a project yet: the
/// "apps without a project" card of the projects list. `links` starts with
/// `origin`, the app the group is anchored on (its reasons are relative to it).
struct SuggestionGroup: Identifiable, Hashable {
    let origin: SuggestedLink
    /// Every item of the group, `origin` first.
    let links: [SuggestedLink]

    var id: LinkedItemRef { origin.item }

    /// The suggested project name: the origin app's name.
    var name: String { origin.title }

    /// The services of the group, each once, in `ProjectLinkService` order.
    var services: [ProjectLinkService] {
        let services = Set(links.compactMap(\.item.service))
        return ProjectLinkService.allCases.filter(services.contains)
    }

    var preselectedItems: [LinkedItemRef] {
        links.filter(\.isPreselected).map(\.item)
    }

    /// The items' names, each distinct name once (case-insensitive, first
    /// spelling kept), joined by " · ": the same app on both stores and in
    /// Firebase reads "Mosaic Notes", not "Mosaic Notes · Mosaic Notes".
    var linkSummary: String {
        var seen = Set<String>()
        return links.map(\.title)
            .filter { seen.insert($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).inserted }
            .joined(separator: " · ")
    }
}

// MARK: - Input

/// Everything the engine matches over, as plain values. Loading it (storage,
/// Firebase apps live) is the caller's job: the engine never does I/O.
struct ProjectSuggestionInventory: Hashable {

    struct GooglePlayApp: Hashable {
        let accountId: String
        let app: GooglePlayAppItem
    }

    /// A source repository of a code host account (its stored list).
    struct Repository: Hashable {
        let accountId: String
        let host: CodeHostKind
        /// Full path, e.g. "owner/name".
        let path: String
        /// Display name; the last path component when empty.
        var name: String = ""
    }

    var appStoreApps: [AppModel] = []
    var googlePlayApps: [GooglePlayApp] = []
    /// Firebase projects with their apps' bundle IDs / package names when
    /// known (projects without apps only match by name).
    var firebaseProjects: [FirebaseCatalogProject] = []
    var repositories: [Repository] = []

    static let empty = ProjectSuggestionInventory()

    /// Replaces an account's Firebase projects with `projects` (a live list),
    /// keeping the apps already known for a project when `projects` has none.
    mutating func setFirebaseProjects(_ projects: [FirebaseCatalogProject], accountId: String) {
        let knownApps = Dictionary(
            firebaseProjects.filter { $0.accountId == accountId }.map { ($0.projectId, $0.apps) },
            uniquingKeysWith: { first, _ in first }
        )
        let merged = projects.map { project in
            var project = project
            if project.apps.isEmpty { project.apps = knownApps[project.projectId] ?? [] }
            return project
        }
        firebaseProjects = firebaseProjects.filter { $0.accountId != accountId } + merged
    }

    /// Sets the apps of one Firebase project (loaded live).
    mutating func setFirebaseApps(_ apps: [FirebaseCatalogApp], accountId: String, projectId: String) {
        guard let index = firebaseProjects.firstIndex(where: { $0.accountId == accountId && $0.projectId == projectId }) else { return }
        firebaseProjects[index].apps = apps
    }

    /// Whether there is an App Store or Google Play app to start from.
    var hasStoreApps: Bool {
        !appStoreApps.isEmpty || !googlePlayApps.isEmpty
    }
}

// MARK: - Engine

/// Finds the same product across the user's accounts (plan `projects.md` §6).
/// A pure, synchronous function over a `ProjectSuggestionInventory`.
///
/// - **Exact matches** (checked): the same normalized bundle ID / package
///   name in another store or account (`.samePackage`); a Firebase project
///   that registers it, and the apps registered in that same Firebase
///   project, e.g. the Android package of an iOS app
///   (`.bundleRegisteredInFirebase`).
/// - **Variants** (unchecked): identifiers equal once a known variant suffix
///   (`.hml`, `.staging`, `.dev`…) is stripped (`.variantOfSameApp`).
/// - **Names** (unchecked): normalized names equal, or one contains the
///   other at word boundaries when the shorter has at least 4 characters
///   (`.similarName`).
/// - **Repositories** (`.repositoryName`): a repository whose name, without
///   separators and case, is the origin app's name ("stack-connect" for
///   "StackConnect") is checked; one whose name is similar to the app's
///   name, or to its bundle ID / package name's last component
///   ("trailhead-ios" for "com.acme.trailhead"), is suggested unchecked.
enum ProjectSuggestionEngine {

    /// Last identifier components that mark a variant of an app.
    static let variantSuffixes: Set<String> = [
        "hml", "homolog", "staging", "stg", "dev", "debug", "beta", "qa", "test", "sandbox"
    ]

    /// The shortest name (characters, spaces included) that may match as part
    /// of a longer one.
    static let minimumContainedNameLength = 4

    /// Words a repository name adds to the app's name for a platform
    /// ("trailheadios", "StackConnectAndroid").
    static let repositoryPlatformSuffixes: Set<String> = [
        "ios", "android", "app", "apps", "mobile", "swift", "kotlin", "flutter"
    ]

    // MARK: Wizard

    /// What to link with `item` (the app a new project starts from): `item`
    /// first (`.origin`), then the exact matches, the variants and the
    /// name-only matches; by service, then title, within each. Empty when
    /// `item` is not in `inventory`.
    static func suggestions(startingFrom item: LinkedItemRef, in inventory: ProjectSuggestionInventory) -> [SuggestedLink] {
        let entries = makeEntries(inventory)
        guard let origin = entries.first(where: { $0.item == item }) else { return [] }
        return suggestions(from: origin, among: entries)
    }

    // MARK: Projects list

    /// Groups of store apps that belong to no project and match an item of at
    /// least one other service (each code host's repositories count as a
    /// service). Items already in a project are left out (a
    /// Firebase project counts as linked when one of its apps is). Each group
    /// is anchored on an App Store app first, then a Google Play app,
    /// non-variants first; an item belongs to one group at most. Sorted by
    /// name.
    static func unlinkedGroups(in inventory: ProjectSuggestionInventory, existingProjects: [ProjectModel]) -> [SuggestionGroup] {
        let linked = linkedItems(of: existingProjects)
        let entries = makeEntries(inventory).filter { !linked.contains($0.item) }
        let seeds = entries
            .filter { $0.kind == .appStore || $0.kind == .googlePlay }
            .sorted { lhs, rhs in
                if lhs.kind != rhs.kind { return lhs.kind.rawValue < rhs.kind.rawValue }
                if lhs.isVariant != rhs.isVariant { return !lhs.isVariant }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }

        var assigned = Set<LinkedItemRef>()
        var groups: [SuggestionGroup] = []
        for seed in seeds where !assigned.contains(seed.item) {
            let available = entries.filter { !assigned.contains($0.item) }
            let links = suggestions(from: seed, among: available)
            let services = Set(links.compactMap(\.item.service))
            guard services.count >= 2, let origin = links.first else { continue }
            assigned.formUnion(links.map(\.item))
            groups.append(SuggestionGroup(origin: origin, links: links))
        }
        return groups.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: Normalization

    /// Lowercased and trimmed.
    static func normalizedIdentifier(_ identifier: String) -> String {
        identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The normalized identifier without its variant suffixes
    /// ("com.acme.app.hml" → "com.acme.app"). At least two components are
    /// kept, so "com.test" stays as is.
    static func baseIdentifier(_ identifier: String) -> String {
        var components = normalizedIdentifier(identifier).split(separator: ".", omittingEmptySubsequences: false)
        while components.count > 2, let last = components.last, variantSuffixes.contains(String(last)) {
            components.removeLast()
        }
        return components.joined(separator: ".")
    }

    /// Case- and diacritic-insensitive words ("Clínica Vida" → ["clinica", "vida"]).
    static func nameWords(_ name: String) -> [String] {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// Equal words, or the shorter name's words appear in a row in the longer
    /// one when the shorter is at least `minimumContainedNameLength` long.
    static func namesAreSimilar(_ lhs: String, _ rhs: String) -> Bool {
        wordsAreSimilar(nameWords(lhs), nameWords(rhs))
    }

    /// A name without separators, case or diacritics ("Stack-Connect" →
    /// "stackconnect").
    static func compactName(_ name: String) -> String {
        nameWords(name).joined()
    }

    /// How a repository matches an app.
    enum RepositoryMatch: Equatable {
        /// The repository's name is the app's name (`compactName`).
        case exact
        /// The names are similar, or the repository is named like the last
        /// component of the app's bundle ID / package name.
        case similar
    }

    /// How a repository called `repositoryNames` (its name and its path's
    /// last component) matches the app `appName` with `identifiers`
    /// (bundle IDs / package names); `nil` when it doesn't.
    static func repositoryMatch(repositoryNames: [String], appName: String, identifiers: Set<String>) -> RepositoryMatch? {
        let names = repositoryNames.filter { !compactName($0).isEmpty }
        guard !names.isEmpty else { return nil }
        let appWords = nameWords(appName)
        let appKey = appWords.joined()
        if !appKey.isEmpty, names.contains(where: { compactName($0) == appKey }) {
            return .exact
        }
        // The bundle IDs' last components, without variant suffixes.
        let identifierWords = identifiers.compactMap { identifier -> [String]? in
            guard let last = baseIdentifier(identifier).split(separator: ".").last else { return nil }
            let words = nameWords(String(last))
            return words.joined().count >= minimumContainedNameLength ? words : nil
        }
        for name in names {
            let words = nameWords(name)
            let key = words.joined()
            if wordsAreSimilar(words, appWords) || isPlatformVariant(key, of: appKey) { return .similar }
            for candidate in identifierWords {
                let candidateKey = candidate.joined()
                if key == candidateKey || wordsAreSimilar(words, candidate) || isPlatformVariant(key, of: candidateKey) {
                    return .similar
                }
            }
        }
        return nil
    }

    /// "trailheadios" is "trailhead" plus a platform word.
    private static func isPlatformVariant(_ key: String, of base: String) -> Bool {
        guard base.count >= minimumContainedNameLength, key.hasPrefix(base) else { return false }
        return repositoryPlatformSuffixes.contains(String(key.dropFirst(base.count)))
    }

    // MARK: - Matching

    private static func suggestions(from origin: Entry, among entries: [Entry]) -> [SuggestedLink] {
        let others = entries.filter { $0.item != origin.item }

        // Exact matches, closed over Firebase: a Firebase project registering
        // the origin's id brings the other apps it registers (an iOS app's
        // Android package), but never a variant of the origin.
        var exactIds = origin.identifiers
        var exact: [LinkedItemRef: ProjectSuggestionReason] = [:]
        var changed = true
        while changed {
            changed = false
            for entry in others where exact[entry.item] == nil && !entry.identifiers.isDisjoint(with: exactIds) {
                let isDirect = !entry.identifiers.isDisjoint(with: origin.identifiers)
                let viaFirebase = origin.kind == .firebase || entry.kind == .firebase || !isDirect
                exact[entry.item] = viaFirebase ? .bundleRegisteredInFirebase : .samePackage
                let added = entry.identifiers.filter { id in
                    origin.identifiers.contains(id) || !origin.bases.contains(baseIdentifier(id))
                }
                if !added.isSubset(of: exactIds) {
                    exactIds.formUnion(added)
                    changed = true
                }
            }
        }

        var exactLinks: [SuggestedLink] = []
        var variantLinks: [SuggestedLink] = []
        var nameLinks: [SuggestedLink] = []
        for entry in others {
            if entry.kind == .repository {
                // Repositories have no bundle ID: matched by name only.
                let names = [entry.title, entry.detail.flatMap { $0.split(separator: "/").last.map(String.init) }].compactMap { $0 }
                switch repositoryMatch(repositoryNames: names, appName: origin.name, identifiers: origin.identifiers) {
                case .exact?:   exactLinks.append(entry.link(reason: .repositoryName, isPreselected: true))
                case .similar?: nameLinks.append(entry.link(reason: .repositoryName, isPreselected: false))
                case nil:       break
                }
            } else if let reason = exact[entry.item] {
                exactLinks.append(entry.link(reason: reason, isPreselected: true))
            } else if !entry.bases.isDisjoint(with: origin.bases) {
                variantLinks.append(entry.link(reason: .variantOfSameApp, isPreselected: false))
            } else if wordsAreSimilar(entry.nameWords, origin.nameWords) {
                nameLinks.append(entry.link(reason: .similarName, isPreselected: false))
            }
        }

        let originLink = origin.link(reason: .origin, isPreselected: true)
        return [originLink] + sorted(exactLinks) + sorted(variantLinks) + sorted(nameLinks)
    }

    private static func wordsAreSimilar(_ lhs: [String], _ rhs: [String]) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        if lhs == rhs { return true }
        let (shorter, longer) = lhs.count <= rhs.count ? (lhs, rhs) : (rhs, lhs)
        guard shorter.joined(separator: " ").count >= minimumContainedNameLength, shorter.count < longer.count else {
            return false
        }
        for start in 0...(longer.count - shorter.count) where Array(longer[start..<(start + shorter.count)]) == shorter {
            return true
        }
        return false
    }

    private static func sorted(_ links: [SuggestedLink]) -> [SuggestedLink] {
        links.sorted { lhs, rhs in
            let lhsOrder = serviceOrder(lhs.item.service)
            let rhsOrder = serviceOrder(rhs.item.service)
            if lhsOrder != rhsOrder { return lhsOrder < rhsOrder }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private static func serviceOrder(_ service: ProjectLinkService?) -> Int {
        guard let service else { return Int.max }
        return ProjectLinkService.allCases.firstIndex(of: service) ?? Int.max
    }

    /// Items in a project; a Firebase project counts as linked when one of
    /// its apps is.
    private static func linkedItems(of projects: [ProjectModel]) -> Set<LinkedItemRef> {
        var items = Set<LinkedItemRef>()
        for link in projects.flatMap(\.links) {
            items.insert(link.item)
            if case .firebaseApp(let accountId, let projectId, _) = link.item {
                items.insert(.firebaseProject(accountId: accountId, projectId: projectId))
            }
        }
        return items
    }

    // MARK: - Entries

    /// One matchable item, whatever its service.
    private struct Entry {
        enum Kind: Int {
            case appStore, googlePlay, firebase, repository
        }

        let kind: Kind
        let item: LinkedItemRef
        let title: String
        let detail: String?
        let iconURL: URL?
        /// Normalized bundle IDs / package names (a Firebase project: those
        /// of its apps).
        let identifiers: Set<String>
        let bases: Set<String>
        let nameWords: [String]
        /// The name matched against (a Play app's title, not its display name).
        let name: String

        init(kind: Kind, item: LinkedItemRef, title: String, detail: String?, iconURL: URL?, identifiers: [String], name: String) {
            self.kind = kind
            self.name = name
            self.item = item
            self.title = title
            self.detail = detail
            self.iconURL = iconURL
            let normalized = Set(identifiers.map(ProjectSuggestionEngine.normalizedIdentifier).filter { !$0.isEmpty && !$0.contains("/") })
            self.identifiers = normalized
            self.bases = Set(normalized.map(ProjectSuggestionEngine.baseIdentifier))
            self.nameWords = ProjectSuggestionEngine.nameWords(name)
        }

        /// A store app whose identifier carries a variant suffix.
        var isVariant: Bool { identifiers != bases }

        func link(reason: ProjectSuggestionReason, isPreselected: Bool) -> SuggestedLink {
            SuggestedLink(item: item, title: title, detail: detail, iconURL: iconURL, reason: reason, isPreselected: isPreselected)
        }
    }

    private static func makeEntries(_ inventory: ProjectSuggestionInventory) -> [Entry] {
        var entries: [Entry] = []
        for app in inventory.appStoreApps {
            entries.append(Entry(
                kind: .appStore,
                item: .appStoreApp(accountId: app.accountId, appId: app.id),
                title: app.name,
                detail: app.bundleId,
                iconURL: app.iconUrl.flatMap(URL.init(string:)),
                identifiers: [app.bundleId],
                name: app.name
            ))
        }
        for play in inventory.googlePlayApps {
            entries.append(Entry(
                kind: .googlePlay,
                item: .googlePlayApp(accountId: play.accountId, packageName: play.app.packageName),
                title: play.app.displayName,
                detail: play.app.packageName,
                iconURL: play.app.iconURL,
                identifiers: [play.app.packageName],
                name: play.app.title ?? ""
            ))
        }
        for project in inventory.firebaseProjects {
            entries.append(Entry(
                kind: .firebase,
                item: .firebaseProject(accountId: project.accountId, projectId: project.projectId),
                title: project.displayName,
                detail: project.projectId,
                iconURL: nil,
                identifiers: project.apps.compactMap(\.identifier),
                name: project.displayName
            ))
        }
        for repository in inventory.repositories {
            let name = repository.name.isEmpty
                ? String(repository.path.split(separator: "/").last ?? Substring(repository.path))
                : repository.name
            entries.append(Entry(
                kind: .repository,
                item: .repository(accountId: repository.accountId, host: repository.host, path: repository.path),
                title: name,
                detail: repository.path,
                iconURL: nil,
                identifiers: [],
                name: name
            ))
        }
        // Several accounts may hold the same item reference only once.
        var seen = Set<LinkedItemRef>()
        return entries.filter { seen.insert($0.item).inserted }
    }
}
