import Foundation

struct AppModel: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let bundleId: String
    var platform: String?
    let accountId: String
    var iconUrl: String?
    var appStoreState: AppStoreState?
    var versionString: String?
    var lastModifiedDate: Date?
    var isArchived: Bool
    var isFavorite: Bool
    var hasReviewPending: Bool
    /// Latest version state per platform (an App Store app can ship iOS, tvOS,
    /// macOS, etc. under one record). `appStoreState`/`platform` above hold the
    /// most-recent version overall; this captures each platform individually.
    var platformVersions: [AppPlatformVersion]?
    /// Versions eligible for the "Awaiting Release" bucket (state
    /// `pendingDeveloperRelease`, `accepted` or `readyForSale`), each with its
    /// version id.
    /// Unlike `platformVersions` (latest per platform), this retains a live
    /// `readyForSale` version that is still phasing even after a newer version
    /// has moved to `prepareForSubmission`, so an in-progress phased rollout keeps
    /// showing until it fully completes. `nil` for data persisted before this
    /// field existed (callers fall back to `platformVersions`).
    var awaitingVersions: [AppPlatformVersion]?

    init(
        id: String,
        name: String,
        bundleId: String,
        platform: String? = nil,
        accountId: String,
        iconUrl: String? = nil,
        appStoreState: AppStoreState? = nil,
        versionString: String? = nil,
        lastModifiedDate: Date? = nil,
        isArchived: Bool = false,
        isFavorite: Bool = false,
        hasReviewPending: Bool = false,
        platformVersions: [AppPlatformVersion]? = nil,
        awaitingVersions: [AppPlatformVersion]? = nil
    ) {
        self.id = id
        self.name = name
        self.bundleId = bundleId
        self.platform = platform
        self.accountId = accountId
        self.iconUrl = iconUrl
        self.appStoreState = appStoreState
        self.versionString = versionString
        self.lastModifiedDate = lastModifiedDate
        self.isArchived = isArchived
        self.isFavorite = isFavorite
        self.hasReviewPending = hasReviewPending
        self.platformVersions = platformVersions
        self.awaitingVersions = awaitingVersions
    }
}

// MARK: - Per-platform version

struct AppPlatformVersion: Codable, Hashable {
    let platform: String
    var appStoreState: AppStoreState?
    var versionString: String?
    /// The App Store version id for this platform. Optional for backward
    /// compatibility with data persisted before this field existed (old JSON
    /// simply decodes it as `nil`). Used to fetch/look up the per-version phased
    /// release so each platform's phased state is tracked independently.
    var id: String?
    /// Per-platform app icon URL, resolved from the platform's most-recent build
    /// during sync; nil for single-platform apps or when unavailable.
    var iconUrl: String?

    init(
        platform: String,
        appStoreState: AppStoreState? = nil,
        versionString: String? = nil,
        id: String? = nil,
        iconUrl: String? = nil
    ) {
        self.platform = platform
        self.appStoreState = appStoreState
        self.versionString = versionString
        self.id = id
        self.iconUrl = iconUrl
    }
}

// MARK: - AppStoreState

enum AppStoreState: String, Codable, Hashable {
    case accepted = "ACCEPTED"
    case developerRemovedFromSale = "DEVELOPER_REMOVED_FROM_SALE"
    case developerRejected = "DEVELOPER_REJECTED"
    case inReview = "IN_REVIEW"
    case invalidBinary = "INVALID_BINARY"
    case metadataRejected = "METADATA_REJECTED"
    case pendingAppleRelease = "PENDING_APPLE_RELEASE"
    case pendingContract = "PENDING_CONTRACT"
    case pendingDeveloperRelease = "PENDING_DEVELOPER_RELEASE"
    case prepareForSubmission = "PREPARE_FOR_SUBMISSION"
    case preorderReadyForSale = "PREORDER_READY_FOR_SALE"
    case processingForAppStore = "PROCESSING_FOR_APP_STORE"
    case readyForReview = "READY_FOR_REVIEW"
    case readyForSale = "READY_FOR_SALE"
    case rejected = "REJECTED"
    case removedFromSale = "REMOVED_FROM_SALE"
    case waitingForExportCompliance = "WAITING_FOR_EXPORT_COMPLIANCE"
    case waitingForReview = "WAITING_FOR_REVIEW"
    case replacedWithNewVersion = "REPLACED_WITH_NEW_VERSION"
    case notApplicable = "NOT_APPLICABLE"

    var displayName: String {
        switch self {
        case .accepted:                  return String(localized: "Accepted")
        case .developerRemovedFromSale:  return String(localized: "Removed from Sale")
        case .developerRejected:         return String(localized: "Developer Rejected")
        case .inReview:                  return String(localized: "In Review")
        case .invalidBinary:             return String(localized: "Invalid Binary")
        case .metadataRejected:          return String(localized: "Metadata Rejected")
        case .pendingAppleRelease:       return String(localized: "Pending Apple Release")
        case .pendingContract:           return String(localized: "Pending Contract")
        case .pendingDeveloperRelease:   return String(localized: "Pending Developer Release")
        case .prepareForSubmission:      return String(localized: "Prepare for Submission")
        case .preorderReadyForSale:      return String(localized: "Pre-Order Ready for Sale")
        case .processingForAppStore:     return String(localized: "Processing for App Store")
        case .readyForReview:            return String(localized: "Ready for Review")
        case .readyForSale:              return String(localized: "Ready for Sale")
        case .rejected:                  return String(localized: "Rejected")
        case .removedFromSale:           return String(localized: "Removed from Sale")
        case .waitingForExportCompliance: return String(localized: "Waiting for Export Compliance")
        case .waitingForReview:          return String(localized: "Waiting for Review")
        case .replacedWithNewVersion:    return String(localized: "Replaced with New Version")
        case .notApplicable:             return String(localized: "Not Applicable")
        }
    }

    /// Whether this state indicates the app has a pending review action (waiting, in review, rejected, etc.)
    var isReviewPending: Bool {
        switch self {
        case .waitingForReview, .inReview, .readyForReview, .rejected, .metadataRejected,
             .invalidBinary, .pendingDeveloperRelease, .pendingAppleRelease:
            return true
        default:
            return false
        }
    }

    /// Whether this state belongs in the "In Review" widget bucket.
    var isInReviewBucket: Bool {
        switch self {
        case .waitingForReview, .inReview, .readyForReview,
             .pendingAppleRelease, .processingForAppStore,
             .rejected, .metadataRejected, .invalidBinary:
            return true
        default:
            return false
        }
    }

    /// Whether this state is eligible to appear in the "Awaiting Release" bucket.
    /// `pendingDeveloperRelease` and `accepted` (approved, waiting for the
    /// developer to release it) always qualify; `readyForSale` only qualifies
    /// when it has an active/paused phased release (checked by the caller).
    var isAwaitingReleaseEligible: Bool {
        self == .pendingDeveloperRelease || self == .accepted || self == .readyForSale
    }

    var color: AppStoreStateColor {
        switch self {
        case .readyForSale, .preorderReadyForSale:
            return .green
        case .inReview, .waitingForReview, .waitingForExportCompliance:
            return .orange
        case .rejected, .metadataRejected, .invalidBinary:
            return .red
        case .developerRejected, .developerRemovedFromSale, .removedFromSale:
            return .gray
        case .prepareForSubmission, .readyForReview:
            return .blue
        case .pendingAppleRelease, .pendingDeveloperRelease, .pendingContract, .processingForAppStore:
            return .yellow
        case .accepted:
            return .green
        case .replacedWithNewVersion, .notApplicable:
            return .gray
        }
    }
}

enum AppStoreStateColor {
    case green, orange, red, gray, blue, yellow
}
