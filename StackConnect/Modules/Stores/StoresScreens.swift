import SwiftUI

/// The `accountCategories` gate of the store app lists: while the flag is ON
/// an App Store Connect or Google Play account opens the unified Stores
/// screens (`StoreAppList` → `StoreAppDetail` → sections); while it is OFF
/// every store screen is the one it always was. The only place that decides
/// it, so the routes stay the same either way. Live: a Remote Config change
/// of the flag swaps an open app list (`FeatureFlagReader`).
@MainActor
enum StoresScreens {

    /// Which screens a store account opens.
    enum Variant: Equatable {
        /// The per-store modules (`AppList`, `GooglePlayAppList`, …).
        case perStore
        /// The Stores modules (`StoreAppList`, `StoreAppDetail`, …).
        case stores
    }

    static func variant(_ featureFlags: FeatureFlags = .shared) -> Variant {
        featureFlags.isEnabled(.accountCategories) ? .stores : .perStore
    }

    /// The app list of a store account: the iPhone stack (`HomeRoute.appList`,
    /// `.googlePlayAppList`) and the split view's middle column.
    ///
    /// - Parameter showsUsersTab: `false` in the split view, where App Store
    ///   Connect's Users is its own sidebar item. Google Play always keeps its
    ///   Users tab, as today.
    static func buildAppList(account: AccountModel, showsUsersTab: Bool = true, featureFlags: FeatureFlags = .shared) -> some View {
        FeatureFlagReader {
            buildAppListContent(account: account, showsUsersTab: showsUsersTab, featureFlags: featureFlags)
        }
    }

    @ViewBuilder
    private static func buildAppListContent(account: AccountModel, showsUsersTab: Bool, featureFlags: FeatureFlags) -> some View {
        switch (variant(featureFlags), account.providerType) {
        case (.stores, .apple), (.stores, .googlePlay):
            StoreAppListViewFactory.build(account: account, showsUsersTab: account.providerType == .googlePlay || showsUsersTab)
        case (_, .googlePlay):
            GooglePlayAppListViewFactory.build(account: account)
        case (_, .firebase):
            GrowthScreens.buildProjectList(account: account, featureFlags: featureFlags)
        case (.perStore, .apple):
            AppListViewFactory.build(account: account, showsUsersTab: showsUsersTab)
        case (_, .github), (_, .gitlab), (_, .azureDevOps):
            CodeRepositoryListViewFactory.build(account: account)
        }
    }
}

// MARK: - App detail menu

/// One row of the Stores app detail menu, built from the service's
/// `StoreCapability` set and the account's rules.
enum StoreMenuSection: String, CaseIterable, Identifiable, Hashable {
    case releases
    case builds
    case testers
    case listings
    case reviews
    case team

    var id: String { rawValue }

    var capability: StoreCapability {
        switch self {
        case .releases: return .releases
        case .builds: return .builds
        case .testers: return .testers
        case .listings: return .listings
        case .reviews: return .reviews
        case .team: return .team
        }
    }

    /// The account rule that shows the section on `provider`.
    func resource(for provider: ProviderType) -> AccountRuleResource {
        switch self {
        case .releases, .listings: return .version
        case .builds, .testers: return provider == .apple ? .testFlight : .version
        case .reviews: return .review
        case .team: return .users
        }
    }

    /// The sections the service supports and the account may view, in the
    /// default order.
    static func sections(for account: AccountModel) -> [StoreMenuSection] {
        let capabilities = ServiceRegistry.descriptor(for: account.providerType).capabilities
        return allCases.filter { section in
            capabilities.supports(section.capability) && account.canView(section.resource(for: account.providerType))
        }
    }

    var title: String {
        switch self {
        case .releases: return String(localized: "Releases", comment: "Stores app menu: the app's releases (App Store versions, Google Play track releases).")
        case .builds: return String(localized: "Builds", comment: "Stores app menu: the app's uploaded builds (App Store builds, Google Play app bundles).")
        case .testers: return String(localized: "Testers", comment: "Stores app menu: the app's tester groups (TestFlight groups, Google Play testing tracks).")
        case .listings: return String(localized: "Store Listing", comment: "Stores app menu: the app's store text per language.")
        case .reviews: return String(localized: "Ratings and Reviews")
        case .team: return String(localized: "Team", comment: "Stores app menu: the account's users who reach the app.")
        }
    }

    var icon: String {
        switch self {
        case .releases: return "shippingbox.fill"
        case .builds: return "hammer.fill"
        case .testers: return "person.2.fill"
        case .listings: return "text.alignleft"
        case .reviews: return "star.bubble.fill"
        case .team: return "person.3.fill"
        }
    }

    var color: Color {
        switch self {
        case .releases: return .green
        case .builds: return .orange
        case .testers: return .teal
        case .listings: return .blue
        case .reviews: return .yellow
        case .team: return .indigo
        }
    }

    var analyticsButton: AnalyticsButton {
        switch self {
        case .releases: return .releases
        case .builds: return .builds
        case .testers: return .testers
        case .listings: return .storeListings
        case .reviews: return .ratingsReviews
        case .team: return .team
        }
    }
}

// MARK: - Store-only links

/// A store-only section of the app detail, opened in the store's existing
/// module (where its writes live).
enum StoreLink: String, CaseIterable, Identifiable, Hashable {
    // App Store Connect
    case appStoreConnectPage
    case testFlight
    case appInformation
    case appPrivacy
    case appAccessibility
    case history
    case submissions
    case analytics
    case certificates
    case identifiers
    case profiles
    case devices
    // Google Play
    case googlePlayPage
    case tracks
    case appDetails

    var id: String { rawValue }

    /// The links of `account`'s store, filtered by its capabilities and rules.
    static func links(for account: AccountModel) -> [StoreLink] {
        let descriptor = ServiceRegistry.descriptor(for: account.providerType)
        switch account.providerType {
        case .apple:
            var links: [StoreLink] = [.appStoreConnectPage]
            if account.canView(.testFlight) { links.append(.testFlight) }
            links += [.appInformation, .appPrivacy, .appAccessibility]
            if account.canView(.version) { links += [.history, .submissions] }
            if descriptor.supports(.analytics), account.canView(.analytics) { links.append(.analytics) }
            if descriptor.supports(.signing), account.ruleResources.contains(.provisioning), account.canView(.provisioning) {
                links += [.certificates, .identifiers, .profiles, .devices]
            }
            return links
        case .googlePlay:
            var links: [StoreLink] = [.googlePlayPage]
            if account.canView(.version) { links.append(.tracks) }
            links.append(.appDetails)
            return links
        case .firebase, .github, .gitlab, .azureDevOps:
            return []
        }
    }

    /// Signing rows are account-wide: shown in their own section.
    var isSigning: Bool {
        [.certificates, .identifiers, .profiles, .devices].contains(self)
    }

    var title: String {
        switch self {
        case .appStoreConnectPage: return String(localized: "App Store Connect Page", comment: "Stores app detail: opens the full App Store Connect app screen (versions, submission, phased release).")
        case .testFlight: return String(localized: "TestFlight")
        case .appInformation: return String(localized: "App Information")
        case .appPrivacy: return String(localized: "App Privacy")
        case .appAccessibility: return String(localized: "Accessibility")
        case .history: return String(localized: "History")
        case .submissions: return String(localized: "Submissions")
        case .analytics: return String(localized: "Analytics")
        case .certificates: return String(localized: "Certificates")
        case .identifiers: return String(localized: "Identifiers")
        case .profiles: return String(localized: "Profiles")
        case .devices: return String(localized: "Devices")
        case .googlePlayPage: return String(localized: "Google Play Page", comment: "Stores app detail: opens the full Google Play app screen (new release, rollout, promote).")
        case .tracks: return String(localized: "Tracks & Releases")
        case .appDetails: return String(localized: "App Details")
        }
    }

    var icon: String {
        switch self {
        case .appStoreConnectPage: return "apple.logo"
        case .testFlight: return "airplane"
        case .appInformation: return "info.circle.fill"
        case .appPrivacy: return "hand.raised.fill"
        case .appAccessibility: return "accessibility"
        case .history: return "clock.arrow.circlepath"
        case .submissions: return "paperplane.fill"
        case .analytics: return "chart.bar.fill"
        case .certificates: return "checkmark.seal.fill"
        case .identifiers: return "tag.fill"
        case .profiles: return "doc.badge.gearshape.fill"
        case .devices: return "iphone"
        case .googlePlayPage: return "play.fill"
        case .tracks: return "road.lanes"
        case .appDetails: return "info.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .appStoreConnectPage: return .blue
        case .testFlight: return .cyan
        case .appInformation, .appDetails: return .gray
        case .appPrivacy: return .indigo
        case .appAccessibility: return .blue
        case .history: return .brown
        case .submissions: return .purple
        case .analytics: return .pink
        case .certificates: return .green
        case .identifiers: return .orange
        case .profiles: return .purple
        case .devices: return .gray
        case .googlePlayPage: return .green
        case .tracks: return .green
        }
    }

    var analyticsButton: AnalyticsButton {
        switch self {
        case .appStoreConnectPage, .googlePlayPage: return .storePage
        case .testFlight: return .testFlight
        case .appInformation: return .appInformation
        case .appPrivacy: return .appPrivacy
        case .appAccessibility: return .appAccessibility
        case .history: return .history
        case .submissions: return .submissions
        case .analytics: return .analytics
        case .certificates: return .certificates
        case .identifiers: return .identifiers
        case .profiles: return .profiles
        case .devices: return .devices
        case .tracks: return .tracks
        case .appDetails: return .appDetails
        }
    }
}

// MARK: - Presentation

extension ReleaseStatus {

    var displayName: String {
        switch self {
        case .draft: return String(localized: "Draft", comment: "Store release status.")
        case .readyToSubmit: return String(localized: "Ready to Submit", comment: "Store release status.")
        case .inReview: return String(localized: "In Review", comment: "Store release status.")
        case .rejected: return String(localized: "Rejected", comment: "Store release status.")
        case .approvedNotLive: return String(localized: "Approved, Not Live", comment: "Store release status: approved by the store but not released yet.")
        case .rollingOut: return String(localized: "Rolling Out", comment: "Store release status: a staged rollout or phased release is running.")
        case .halted: return String(localized: "Halted", comment: "Store release status: a staged rollout or phased release is paused.")
        case .live: return String(localized: "Live", comment: "Store release status: available to everyone.")
        case .replaced: return String(localized: "Replaced", comment: "Store release status: a newer release took its place.")
        case .removed: return String(localized: "Removed", comment: "Store release status: removed from sale.")
        case .unknown: return String(localized: "Unknown", comment: "Store release status the app doesn't know.")
        }
    }

    /// The color the rest of the app gives the same state (App Store
    /// `AppStoreState.color`, Google Play `GooglePlayReleaseLifecycleState.color`,
    /// the phased-release line), so a state has one color everywhere: in
    /// review orange, approved yellow, live green.
    var color: Color {
        switch self {
        case .live, .rollingOut: return .green
        case .inReview: return .orange
        case .readyToSubmit: return .blue
        case .approvedNotLive: return .yellow
        case .draft: return .gray
        case .halted: return .orange
        case .rejected: return .red
        case .removed, .replaced: return .gray
        case .unknown: return .secondary
        }
    }

    /// Lower is more urgent: what an app row shows when it has several.
    var urgency: Int {
        switch self {
        case .rejected: return 0
        case .halted: return 1
        case .inReview: return 2
        case .readyToSubmit: return 3
        case .approvedNotLive: return 4
        case .rollingOut: return 5
        case .draft: return 6
        case .live: return 7
        case .unknown: return 8
        case .replaced: return 9
        case .removed: return 10
        }
    }
}

extension TestingLevel {
    var displayName: String {
        switch self {
        case .internal: return String(localized: "Internal", comment: "Tester group level: the team only.")
        case .closed: return String(localized: "Closed", comment: "Tester group level: invited testers only.")
        case .open: return String(localized: "Open", comment: "Tester group level: anyone with the link or opt-in.")
        case .unknown: return String(localized: "Unknown", comment: "Store release status the app doesn't know.")
        }
    }

    var color: Color {
        switch self {
        case .internal: return .indigo
        case .closed: return .orange
        case .open: return .green
        case .unknown: return .gray
        }
    }
}

extension ReleaseChannel {
    var displayName: String {
        switch self {
        case .production: return String(localized: "Production", comment: "Release channel: the public store release.")
        // The store's track names, localized as the Google Play screens show
        // them ("internal" → "Internal testing"); a custom track keeps its name.
        case .testing(_, let name): return GooglePlayTrackKind(track: name).displayName
        }
    }
}

extension BuildState {
    var displayName: String {
        switch self {
        case .processing: return String(localized: "Processing", comment: "Build state.")
        case .valid: return String(localized: "Ready", comment: "Build state: processed and usable.")
        case .invalid: return String(localized: "Invalid", comment: "Build state.")
        case .failed: return String(localized: "Failed", comment: "Build state.")
        case .expired: return String(localized: "Expired", comment: "Build state.")
        case .unknown: return String(localized: "Unknown", comment: "Store release status the app doesn't know.")
        }
    }

    var color: Color {
        switch self {
        case .valid: return .green
        case .processing: return .blue
        case .invalid, .failed: return .red
        case .expired, .unknown: return .gray
        }
    }
}

extension TeamRole {
    var displayName: String {
        switch self {
        case .accountHolder: return String(localized: "Account Holder")
        case .admin: return String(localized: "Admin")
        case .appManager: return String(localized: "App Manager")
        case .developer: return String(localized: "Developer")
        case .marketing: return String(localized: "Marketing")
        case .finance: return String(localized: "Finance")
        case .sales: return String(localized: "Sales")
        case .support: return String(localized: "Customer Support")
        case .reports: return String(localized: "Access to Reports")
        case .unknown: return String(localized: "Unknown", comment: "Store release status the app doesn't know.")
        }
    }
}

extension MemberState {
    var displayName: String {
        switch self {
        case .active: return String(localized: "Active")
        case .invited: return String(localized: "Invited", comment: "Team member state: invitation sent, not accepted yet.")
        case .expired: return String(localized: "Expired", comment: "Build state.")
        case .unknown: return String(localized: "Unknown", comment: "Store release status the app doesn't know.")
        }
    }

    var color: Color {
        switch self {
        case .active: return .green
        case .invited: return .blue
        case .expired: return .orange
        case .unknown: return .gray
        }
    }
}

extension StorePlatform {
    var displayName: String {
        switch self {
        case .ios: return "iOS"
        case .macOS: return "macOS"
        case .tvOS: return "tvOS"
        case .visionOS: return "visionOS"
        case .android: return "Android"
        case .wearOS: return "Wear OS"
        case .androidTv: return "Android TV"
        case .unknown: return String(localized: "Unknown", comment: "Store release status the app doesn't know.")
        }
    }
}

extension StoreAppRowLine.Tone {
    var color: Color {
        switch self {
        case .release(let status): return status.color
        case .appStore(let color): return color.swiftUIColor
        case .googlePlay(let state): return state.color
        case .phased(let isPaused): return isPaused ? .orange : .green
        }
    }
}

extension StorePlatform {
    /// The trailing glyph of a status line, as the per-store lists draw it.
    var rowGlyph: StackPlatformGlyph? {
        switch self {
        case .ios: return .system("iphone")
        case .macOS: return .system("desktopcomputer")
        case .tvOS: return .system("appletv")
        case .visionOS: return .system("visionpro")
        case .android, .wearOS, .androidTv: return .android
        case .unknown: return nil
        }
    }
}

extension StoreApp {
    var descriptor: ServiceDescriptor {
        ServiceRegistry.descriptor(for: origin.provider)
    }
}

extension Rollout {
    /// "20%" of the users, `nil` without a fraction.
    var percentText: String? {
        fraction.map { $0.formatted(.percent.precision(.fractionLength(0...1))) }
    }
}
