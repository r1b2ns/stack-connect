import Foundation
import APIProviderFirebase
import StackProtocols

// MARK: - Input

/// One item the suggestions may group: an App Store Connect or Google Play
/// app, a Firebase project or a code host repository of the user's accounts.
struct ProjectSuggestionCandidate: Hashable, Sendable {
    let item: StackProjectItem
    let title: String
    /// Bundle ID, package name, project ID or repository path.
    let detail: String?
    let iconURL: URL?
    /// The identifiers the item answers to: an app's bundle ID or package
    /// name; for a Firebase project, those of the apps registered in it.
    let identifiers: [String]

    var provider: ProviderType? { item.provider }

    init(item: StackProjectItem, title: String, detail: String? = nil, iconURL: URL? = nil, identifiers: [String] = []) {
        self.item = item
        self.title = title
        self.detail = detail
        self.iconURL = iconURL
        self.identifiers = identifiers
    }
}

// MARK: - Output

/// Why an item is in a suggestion, shown as a chip next to it.
enum ProjectSuggestionReason: String, Hashable, Sendable {
    /// An App Store Connect app whose bundle ID another item shares.
    case sameBundleId
    /// A Google Play app whose package name another item shares.
    case samePackage
    /// A Firebase project with one of the product's bundle IDs registered.
    case bundleIdRegistered
    /// Only the name matches (repositories, Firebase projects without apps).
    case similarName
    /// A staging / homolog / dev variant of the product: suggested unchecked,
    /// since the user may keep it in a project of its own.
    case variant

    var title: String {
        switch self {
        case .sameBundleId:
            return String(localized: "Same bundle ID", comment: "Project suggestion chip: the App Store app shares its bundle ID with other items of the product.")
        case .samePackage:
            return String(localized: "Same package", comment: "Project suggestion chip: the Google Play app shares its package name with other items of the product.")
        case .bundleIdRegistered:
            return String(localized: "Bundle ID registered", comment: "Project suggestion chip: the product's bundle ID is registered in this Firebase project.")
        case .similarName:
            return String(localized: "Similar name", comment: "Project suggestion chip: the item only matches the product by its name.")
        case .variant:
            return String(localized: "Variant, check it", comment: "Project suggestion chip: a staging or dev variant of the product, suggested unchecked.")
        }
    }

    /// Weak matches are suggested unchecked.
    var isWeak: Bool { self == .variant }
}

struct ProjectSuggestionMember: Hashable, Sendable {
    let candidate: ProjectSuggestionCandidate
    let reason: ProjectSuggestionReason

    /// Checked when the project starts from the suggestion.
    var isPreselected: Bool { !reason.isWeak }
}

/// The same product found across the user's accounts.
struct ProjectSuggestion: Identifiable, Hashable, Sendable {
    /// Stable for the same members.
    let id: String
    /// The product's name: its app's name when it has one.
    let name: String
    /// By store section (App Store Connect, Google Play, Firebase, Code), then name.
    let members: [ProjectSuggestionMember]

    var items: [StackProjectItem] { members.map(\.candidate.item) }

    /// What a project started from the suggestion links at first.
    var preselectedItems: [StackProjectItem] {
        members.filter(\.isPreselected).map(\.candidate.item)
    }

    func reason(for item: StackProjectItem) -> ProjectSuggestionReason? {
        members.first { $0.candidate.item == item }?.reason
    }
}

// MARK: - Engine

/// Finds the same product across the user's accounts (plan `projects.md` §6).
/// A pure function of its input, no I/O.
///
/// - Match keys: bundle ID / package name (an app's own, the apps registered
///   in a Firebase project), normalized; then the name.
/// - Variants: suffixes such as `.hml`, `-staging`, `.dev`, `.beta` strip to
///   the same base, so variants are found too, suggested unchecked.
/// - Items already linked to a project are left out.
/// - A suggestion has at least two items.
enum ProjectSuggestionEngine {

    /// Suffix tokens of a staging / test build of the same product.
    static let variantTokens: Set<String> = [
        "hml", "homolog", "homologacao", "homologation", "staging", "stage", "stg", "dev", "develop",
        "development", "debug", "beta", "alpha", "qa", "test", "testing", "uat", "sandbox", "preview", "internal"
    ]

    /// Tokens that name a platform or a part of the product, not the product
    /// itself: `checkout-ios`, `checkout-api` and `Checkout` are one product.
    static let platformTokens: Set<String> = [
        "ios", "android", "app", "apps", "mobile", "api", "web", "client", "server", "backend", "frontend",
        "prod", "production", "firebase", "project"
    ]

    /// Name keys shorter than this match too much to mean anything.
    static let minimumNameKeyLength = 3

    static func suggestions(
        from candidates: [ProjectSuggestionCandidate],
        excluding usedItems: Set<StackProjectItem> = []
    ) -> [ProjectSuggestion] {
        let nodes = deduplicated(candidates.filter { !usedItems.contains($0.item) && !$0.item.isUnknown })
            .map(Node.init)
        guard nodes.count >= 2 else { return [] }

        var unionFind = UnionFind(count: nodes.count)
        var byIdentifier: [String: Int] = [:]
        var byName: [String: Int] = [:]
        for (index, node) in nodes.enumerated() {
            for key in node.identifierBases {
                if let other = byIdentifier[key] { unionFind.union(index, other) } else { byIdentifier[key] = index }
            }
            for key in node.nameKeys {
                if let other = byName[key] { unionFind.union(index, other) } else { byName[key] = index }
            }
        }

        var groups: [Int: [Int]] = [:]
        for index in nodes.indices {
            groups[unionFind.find(index), default: []].append(index)
        }
        return groups.values
            .filter { $0.count >= 2 }
            .map { suggestion(of: $0.map { nodes[$0] }) }
            .sorted { lhs, rhs in
                switch lhs.name.localizedStandardCompare(rhs.name) {
                case .orderedAscending: return true
                case .orderedDescending: return false
                case .orderedSame: return lhs.id < rhs.id
                }
            }
    }

    // MARK: Candidates

    /// The candidates of an inventory: every linkable item of every account
    /// (archived apps and repositories left out, as the picker does).
    /// `firebaseIdentifiers`: the bundle IDs / package names registered in
    /// each Firebase project, when they could be read.
    static func candidates(
        from inventory: StackProjectInventory,
        firebaseIdentifiers: [StackProjectItem: [String]] = [:]
    ) -> [ProjectSuggestionCandidate] {
        inventory.candidateSections().flatMap { section in
            section.candidates.map { candidate in
                let identifiers: [String]
                switch candidate.item {
                case .appStoreApp, .googlePlayApp:
                    identifiers = candidate.detail.map { [$0] } ?? []
                case .firebaseProject:
                    identifiers = firebaseIdentifiers[candidate.item] ?? []
                case .repository, .unknown:
                    identifiers = []
                }
                return ProjectSuggestionCandidate(item: candidate.item, title: candidate.title, detail: candidate.detail,
                                                  iconURL: candidate.iconURL, identifiers: identifiers)
            }
        }
    }

    // MARK: Keys

    /// `com.acme.checkout.hml` → (`com.acme.checkout`, variant). Platform
    /// suffixes (`.ios`, `.android`) are dropped too, without making a variant.
    static func identifierBase(_ identifier: String) -> (base: String, isVariant: Bool)? {
        var tokens = tokenize(identifier)
        var isVariant = false
        while let last = tokens.last, tokens.count > 1 {
            if variantTokens.contains(last) {
                isVariant = true
            } else if !["ios", "android", "app", "mobile"].contains(last) {
                break
            }
            tokens.removeLast()
        }
        guard !tokens.isEmpty else { return nil }
        return (tokens.joined(separator: "."), isVariant)
    }

    /// `checkout-hml` → (`checkout`, variant); `Checkout iOS` → (`checkout`, no).
    /// `nil` when nothing meaningful is left.
    static func nameKey(_ name: String) -> (key: String, isVariant: Bool)? {
        let tokens = tokenize(name)
        let isVariant = tokens.contains(where: variantTokens.contains)
        let key = tokens
            .filter { !variantTokens.contains($0) && !platformTokens.contains($0) }
            .joined()
        guard key.count >= minimumNameKeyLength else { return nil }
        return (key, isVariant)
    }

    /// Lowercased, accents folded, split on anything but letters and digits.
    private static func tokenize(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    // MARK: Grouping

    private struct Node {
        let candidate: ProjectSuggestionCandidate
        /// The identifier bases the node answers to.
        let identifierBases: Set<String>
        let nameKeys: Set<String>
        /// The item is a staging / dev variant of its product.
        let isVariant: Bool

        init(_ candidate: ProjectSuggestionCandidate) {
            self.candidate = candidate
            let bases = candidate.identifiers.compactMap(ProjectSuggestionEngine.identifierBase)
            identifierBases = Set(bases.map { $0.base })

            var names: [(key: String, isVariant: Bool)] = []
            if let title = ProjectSuggestionEngine.nameKey(candidate.title) { names.append(title) }
            switch candidate.item {
            case .appStoreApp, .googlePlayApp:
                // The bundle ID's last meaningful part: `com.acme.checkout` → "checkout".
                for base in bases {
                    if let last = base.base.split(separator: ".").last, let key = ProjectSuggestionEngine.nameKey(String(last)) {
                        names.append(key)
                    }
                }
            case .firebaseProject:
                if let detail = candidate.detail, let key = ProjectSuggestionEngine.nameKey(detail) { names.append(key) }
            case .repository, .unknown:
                break
            }
            nameKeys = Set(names.map { $0.key })

            switch candidate.item {
            case .appStoreApp, .googlePlayApp:
                isVariant = bases.contains { $0.isVariant } || names.first?.isVariant == true
            case .firebaseProject:
                let registeredVariant = !bases.isEmpty && bases.allSatisfy { $0.isVariant }
                isVariant = registeredVariant || names.contains { $0.isVariant }
            case .repository, .unknown:
                isVariant = names.first?.isVariant == true
            }
        }
    }

    private static func suggestion(of nodes: [Node]) -> ProjectSuggestion {
        // A group made only of variants is the product itself.
        let hasMain = nodes.contains { !$0.isVariant }
        let appBases = nodes
            .filter { node in
                if case .appStoreApp = node.candidate.item { return true }
                if case .googlePlayApp = node.candidate.item { return true }
                return false
            }
        let members = nodes.map { node -> ProjectSuggestionMember in
            let others = nodes.filter { $0.candidate.item != node.candidate.item }
            let sharesIdentifier = others.contains { !$0.identifierBases.isDisjoint(with: node.identifierBases) }
            let reason: ProjectSuggestionReason
            if node.isVariant && hasMain {
                reason = .variant
            } else {
                switch node.candidate.item {
                case .appStoreApp:
                    reason = sharesIdentifier ? .sameBundleId : .similarName
                case .googlePlayApp:
                    reason = sharesIdentifier ? .samePackage : .similarName
                case .firebaseProject:
                    let registered = appBases.contains { !$0.identifierBases.isDisjoint(with: node.identifierBases) }
                    reason = registered ? .bundleIdRegistered : .similarName
                case .repository, .unknown:
                    reason = .similarName
                }
            }
            return ProjectSuggestionMember(candidate: node.candidate, reason: reason)
        }
        .sorted(by: memberOrder)

        let named = members.first { !$0.reason.isWeak } ?? members[0]
        return ProjectSuggestion(
            id: members.map { itemKey($0.candidate.item) }.sorted().joined(separator: "|"),
            name: named.candidate.title,
            members: members
        )
    }

    private static func memberOrder(_ lhs: ProjectSuggestionMember, _ rhs: ProjectSuggestionMember) -> Bool {
        let left = sectionOrder(lhs.candidate.provider)
        let right = sectionOrder(rhs.candidate.provider)
        if left != right { return left < right }
        return lhs.candidate.title.localizedStandardCompare(rhs.candidate.title) == .orderedAscending
    }

    /// App Store Connect, Google Play, Firebase, then the code hosts.
    static func sectionOrder(_ provider: ProviderType?) -> Int {
        switch provider {
        case .apple?:       return 0
        case .googlePlay?:  return 1
        case .firebase?:    return 2
        case .github?:      return 3
        case .gitlab?:      return 4
        case .azureDevOps?: return 5
        case nil:           return 6
        }
    }

    private static func itemKey(_ item: StackProjectItem) -> String {
        switch item {
        case .appStoreApp(let account, let id):        return "asc:\(account):\(id)"
        case .googlePlayApp(let account, let package): return "gp:\(account):\(package)"
        case .firebaseProject(let account, let id):    return "fb:\(account):\(id)"
        case .repository(let account, let host, let path): return "repo:\(account):\(host.rawValue):\(path)"
        case .unknown:                                 return "unknown"
        }
    }

    private static func deduplicated(_ candidates: [ProjectSuggestionCandidate]) -> [ProjectSuggestionCandidate] {
        var seen = Set<StackProjectItem>()
        return candidates.filter { seen.insert($0.item).inserted }
    }

    private struct UnionFind {
        private var parent: [Int]

        init(count: Int) {
            parent = Array(0..<count)
        }

        mutating func find(_ index: Int) -> Int {
            var root = index
            while parent[root] != root { root = parent[root] }
            var current = index
            while parent[current] != root {
                let next = parent[current]
                parent[current] = root
                current = next
            }
            return root
        }

        mutating func union(_ lhs: Int, _ rhs: Int) {
            let left = find(lhs)
            let right = find(rhs)
            if left != right { parent[max(left, right)] = min(left, right) }
        }
    }
}

// MARK: - Firebase registered apps (live)

/// The bundle IDs and package names registered in Firebase projects, for the
/// "Bundle ID registered" match. Firebase apps are not persisted, so they are
/// read once when the suggestions are built.
@MainActor
protocol ProjectSuggestionFirebaseAppsLoading {
    func identifiers(of projects: [StackProjectItem], accounts: [AccountModel]) async -> [StackProjectItem: [String]]
}

@MainActor
final class LiveProjectSuggestionFirebaseAppsLoader: ProjectSuggestionFirebaseAppsLoading {

    /// At most this many projects are read: suggestions are a hint, not a scan.
    static let maximumProjects = 12

    private let keychain: KeyStorable
    private let googleAuth: any GoogleAuthServicing

    init(keychain: KeyStorable = KeychainStorable.shared, googleAuth: (any GoogleAuthServicing)? = nil) {
        self.keychain = keychain
        self.googleAuth = googleAuth ?? GoogleAuthService.shared
    }

    func identifiers(of projects: [StackProjectItem], accounts: [AccountModel]) async -> [StackProjectItem: [String]] {
        let accountsById = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var requests: [(StackProjectItem, APIProviderFirebase, String)] = []
        for item in projects.prefix(Self.maximumProjects) {
            guard case .firebaseProject(let accountId, let projectId) = item,
                  accountsById[accountId]?.providerType == .firebase,
                  let credentials: FirebaseCredentials = keychain.object(forKey: "credentials.\(accountId)"),
                  let provider = BackendEnvironment.firebaseProviders.makeProvider(credentials: credentials, tokens: googleAuth)
            else { continue }
            requests.append((item, provider, projectId))
        }
        var result: [StackProjectItem: [String]] = [:]
        await withTaskGroup(of: (StackProjectItem, [String]).self) { group in
            for (item, provider, projectId) in requests {
                group.addTask {
                    let apps = await FirebaseProjectAppsService.fetchApps(provider: provider, projectId: projectId).apps
                    return (item, apps.compactMap { $0.bundleId ?? $0.packageName })
                }
            }
            for await (item, identifiers) in group where !identifiers.isEmpty {
                result[item] = identifiers
            }
        }
        Log.print.info("[Projects] Read the registered apps of \(result.count) Firebase projects for suggestions")
        return result
    }
}
