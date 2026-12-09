import Foundation

// MARK: - Snapshot

/// What the sync stored of one App Store Connect account's signing assets
/// for Today (plan `today.md` §5, phase 5): its certificates and its
/// provisioning profiles, read at most every
/// `AppleSigningAssetsSync.minimumInterval`. Saved through
/// `PersistentStorable` under `today.signing.<accountId>`; removed by
/// `AccountCascadeDeleter`. Holds no certificate or profile content.
struct AppleSigningAssetsSnapshot: Codable, Equatable, Sendable {
    let accountId: String
    var certificates: [CertificateModel]
    var profiles: [ProvisioningProfileModel]
    /// The last read that succeeded; `nil` until one did.
    var fetchedAt: Date?
    /// The last read, successful or not (the throttle).
    var attemptedAt: Date

    static func storageId(accountId: String) -> String {
        "today.signing.\(accountId)"
    }

    var storageId: String { Self.storageId(accountId: accountId) }

    /// The profiles that depend on `certificate` (`AppleSigningDependency`).
    func dependentProfiles(of certificate: CertificateModel, now: Date) -> [ProvisioningProfileModel] {
        AppleSigningDependency.dependentProfiles(of: certificate, in: certificates, profiles: profiles, now: now)
    }
}

// MARK: - Dependency rule

/// Which provisioning profiles depend on a certificate. Pure.
///
/// The Rust core lists profiles without their `certificates` relationship,
/// so the link is inferred, conservatively:
/// 1. the profile's type must be signed by the certificate's type (an App
///    Store or Ad Hoc profile by a distribution certificate, a development
///    profile by a development certificate, a Developer ID profile by a
///    Developer ID Application certificate);
/// 2. and either the profile expires the same day as the certificate (App
///    Store Connect caps a profile's expiration at its certificate's), or the
///    certificate is the account's only one of a compatible type.
///
/// While the certificate is valid only `ACTIVE` profiles count; once it
/// expired, the profiles it invalidated (`INVALID`) count too: they are
/// still there, still referencing it.
enum AppleSigningDependency {

    /// Two dates this close are "the same day" (time zones, rounding).
    static let sameDayTolerance: TimeInterval = 36 * 3600

    static func dependentProfiles(
        of certificate: CertificateModel,
        in certificates: [CertificateModel],
        profiles: [ProvisioningProfileModel],
        now: Date = Date()
    ) -> [ProvisioningProfileModel] {
        let expired = certificate.expirationDate.map { $0 <= now } ?? false
        return profiles.filter { profile in
            guard signs(certificateType: certificate.certificateType, profileType: profile.profileType) else { return false }
            guard profile.isActive || (expired && profile.profileState == "INVALID") else { return false }
            if let certificateExpiry = certificate.expirationDate, let profileExpiry = profile.expirationDate,
               abs(certificateExpiry.timeIntervalSince(profileExpiry)) <= sameDayTolerance {
                return true
            }
            let compatible = certificates.filter { signs(certificateType: $0.certificateType, profileType: profile.profileType) }
            return compatible.count == 1 && compatible.first?.id == certificate.id
        }
    }

    /// Whether a certificate of `certificateType` signs profiles of
    /// `profileType` (raw App Store Connect values).
    static func signs(certificateType: String, profileType: String) -> Bool {
        profileTypes(signedBy: certificateType).contains(profileType)
    }

    private static let iosDistributionProfiles: Set<String> = [
        "IOS_APP_STORE", "IOS_APP_ADHOC", "IOS_APP_INHOUSE", "TVOS_APP_STORE", "TVOS_APP_ADHOC", "TVOS_APP_INHOUSE"
    ]
    private static let macDistributionProfiles: Set<String> = ["MAC_APP_STORE", "MAC_CATALYST_APP_STORE"]
    private static let iosDevelopmentProfiles: Set<String> = ["IOS_APP_DEVELOPMENT", "TVOS_APP_DEVELOPMENT"]
    private static let macDevelopmentProfiles: Set<String> = ["MAC_APP_DEVELOPMENT", "MAC_CATALYST_APP_DEVELOPMENT"]
    private static let developerIdProfiles: Set<String> = ["MAC_APP_DIRECT", "MAC_CATALYST_APP_DIRECT"]

    static func profileTypes(signedBy certificateType: String) -> Set<String> {
        switch certificateType {
        case "DISTRIBUTION":                    return iosDistributionProfiles.union(macDistributionProfiles)
        case "IOS_DISTRIBUTION":                return iosDistributionProfiles
        case "MAC_APP_DISTRIBUTION":            return macDistributionProfiles
        case "DEVELOPMENT":                     return iosDevelopmentProfiles.union(macDevelopmentProfiles)
        case "IOS_DEVELOPMENT":                 return iosDevelopmentProfiles
        case "MAC_APP_DEVELOPMENT":             return macDevelopmentProfiles
        case "DEVELOPER_ID_APPLICATION", "DEVELOPER_ID_APPLICATION_G2": return developerIdProfiles
        default:                                return []
        }
    }
}

// MARK: - Fetching

/// The App Store Connect certificates and profiles calls. The account sync's
/// connection (`AppleAccountSyncing`) provides them.
protocol AppleSigningAssetsFetching: Sendable {
    func fetchCertificates() async throws -> [CertificateModel]
    func fetchProfiles() async throws -> [ProvisioningProfileModel]
}

// MARK: - Sync

/// The account sync's signing step (flag `today`), after an App Store
/// Connect account's leg succeeded: its certificates and profiles, kept
/// light.
///
/// - At most one read every `minimumInterval` per account (successful or
///   not), so a background run rarely calls.
/// - A failure keeps the stored certificates and profiles (offline-first);
///   only the attempt time moves. It never fails the account's leg.
/// - Nothing is written once the account is gone (deleted during the run).
struct AppleSigningAssetsSync: Sendable {

    static let minimumInterval: TimeInterval = 6 * 3600

    enum Outcome: Equatable, Sendable {
        case throttled
        case stored(certificates: Int, profiles: Int)
        case failed
    }

    let accountId: String
    let fetcher: any AppleSigningAssetsFetching
    let storage: PersistentStorable
    var now: @Sendable () -> Date = { Date() }

    @discardableResult
    func run() async -> Outcome {
        let id = AppleSigningAssetsSnapshot.storageId(accountId: accountId)
        let previous = (try? await storage.fetch(AppleSigningAssetsSnapshot.self, id: id)) ?? nil
        let start = now()
        if let previous, start.timeIntervalSince(previous.attemptedAt) < Self.minimumInterval {
            return .throttled
        }
        var snapshot = previous ?? AppleSigningAssetsSnapshot(accountId: accountId, certificates: [], profiles: [],
                                                               fetchedAt: nil, attemptedAt: start)
        snapshot.attemptedAt = start
        let outcome: Outcome
        do {
            async let certificates = fetcher.fetchCertificates()
            async let profiles = fetcher.fetchProfiles()
            let (fetchedCertificates, fetchedProfiles) = try await (certificates, profiles)
            snapshot.certificates = fetchedCertificates
            snapshot.profiles = fetchedProfiles
            snapshot.fetchedAt = start
            outcome = .stored(certificates: fetchedCertificates.count, profiles: fetchedProfiles.count)
        } catch {
            Log.print.error("[Today][Signing] Certificates of \(self.accountId, privacy: .public) not read, kept: \(String(describing: type(of: error)), privacy: .public)")
            outcome = .failed
        }
        guard ((try? await storage.fetch(AccountModel.self, id: accountId)) ?? nil) != nil else { return outcome }
        try? await storage.save(snapshot, id: id)
        return outcome
    }
}
