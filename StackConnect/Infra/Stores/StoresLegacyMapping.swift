import Foundation

/// Builds the per-store models the existing screens open from a Stores
/// record, so a unified read screen can hand over to the store's own screen
/// (where its writes live) without another request.

extension BuildModel {
    /// The App Store Connect build of `build` (`BuildDetail`).
    init(store build: StoreBuild) {
        let details = build.details?.appStore
        let rawPlatform: String? = {
            switch build.platform {
            case .ios: return AppPlatform.ios.rawValue
            case .macOS: return AppPlatform.macOs.rawValue
            case .tvOS: return AppPlatform.tvOs.rawValue
            case .visionOS: return AppPlatform.visionOs.rawValue
            default: return nil
            }
        }()
        self.init(
            id: build.origin.externalId,
            version: build.buildNumber.isEmpty ? nil : build.buildNumber,
            marketingVersion: build.versionName,
            processingState: details?.rawProcessingState,
            uploadedDate: build.uploadedDate,
            iconUrl: build.iconUrl,
            platform: rawPlatform,
            externalBuildState: details?.externalBuildState,
            betaReviewState: details?.betaReviewState,
            expirationDate: build.expirationDate,
            isExpired: details?.expired ?? (build.state == .expired),
            minOsVersion: details?.minOsVersion,
            buildAudienceType: details?.buildAudienceType,
            usesNonExemptEncryption: details?.usesNonExemptEncryption,
            internalBuildState: details?.internalBuildState
        )
    }
}

extension BetaGroupModel {
    /// The TestFlight group of `group` (`BetaGroupDetail`).
    init(store group: TesterGroup) {
        let details = group.details?.appStore
        self.init(
            id: group.origin.externalId,
            name: group.name,
            isInternalGroup: details?.isInternalGroup ?? (group.level == .internal),
            createdDate: group.createdDate,
            hasAccessToAllBuilds: details?.hasAccessToAllBuilds ?? false,
            isPublicLinkEnabled: details?.publicLinkEnabled ?? (group.publicLink != nil),
            publicLink: group.publicLink,
            publicLinkId: nil,
            publicLinkLimit: nil,
            isPublicLinkLimitEnabled: false,
            isFeedbackEnabled: details?.feedbackEnabled ?? false,
            testerCount: group.testerCount,
            buildCount: nil
        )
    }
}

extension UserModel {
    /// The App Store Connect user (or invitation) of `member` (`UserDetail`).
    init(store member: TeamMember) {
        let details = member.details?.appStore
        let parts = (member.name ?? "").split(separator: " ", maxSplits: 1).map(String.init)
        self.init(
            id: member.origin.externalId,
            firstName: parts.first,
            lastName: parts.count > 1 ? parts[1] : nil,
            email: member.email,
            roles: details?.rawRoles ?? [],
            allAppsVisible: member.appAccess == .all,
            provisioningAllowed: details?.provisioningAllowed ?? false,
            isPending: details?.isPending ?? (member.state == .invited),
            expirationDate: member.expirationDate
        )
    }
}

extension GooglePlayUserModel {
    /// The Google Play user of `member` (`GooglePlayUserDetail`).
    init(store member: TeamMember) {
        let details = member.details?.googlePlay
        self.init(
            email: member.email ?? member.origin.externalId,
            accessState: GooglePlayUserAccessState(rawValue: details?.rawAccessState),
            expirationTime: member.expirationDate,
            developerAccountPermissions: details?.developerAccountPermissions ?? [],
            grants: (details?.grants ?? []).map { GooglePlayGrantModel(packageName: $0.packageName, appLevelPermissions: $0.appLevelPermissions) },
            partial: details?.partial ?? false
        )
    }
}

/// The store screens a release or listing hands over to.
struct StoresLinkResolver: Sendable {

    let storage: PersistentStorable

    /// App Store Connect: the version's detail when it is cached (submit for
    /// review, release, phased release controls), else the version list of
    /// its platform. Google Play: the release's detail when the tracks cache
    /// holds it (rollout, halt, promote), else the tracks screen.
    func route(for release: StoreRelease, app: StoreApp, account: AccountModel) async -> HomeRoute {
        switch release.origin.provider {
        case .googlePlay:
            let item = await StoresLegacyStore(storage: storage).playItemForLinks(of: app)
            if let track = release.details?.googlePlay?.track,
               let cache = await GooglePlayAppCacheStore<GooglePlayTracksCache>(storage: storage, accountId: account.id, packageName: app.origin.externalId).load(),
               let model = cache.tracks.first(where: { $0.track == track })?.releases.first(where: { Set($0.versionCodes) == Set(release.buildNumbers) && $0.name == release.versionName }) {
                return .googlePlayReleaseDetail(app: item, account: account, track: track, release: model)
            }
            return .googlePlayTracks(app: item, account: account)
        case .apple, .firebase, .github, .gitlab, .azureDevOps:
            return await appStoreVersionRoute(versionId: release.origin.externalId, platform: release.platform, app: app, account: account)
        }
    }

    /// Where a listing is edited: the App Store version it belongs to, or
    /// Google Play's store listings screen.
    func editRoute(for listing: StoreListing, app: StoreApp, account: AccountModel) async -> HomeRoute {
        switch listing.origin.provider {
        case .googlePlay:
            return .googlePlayStoreListings(app: await StoresLegacyStore(storage: storage).playItemForLinks(of: app), account: account)
        case .apple, .firebase, .github, .gitlab, .azureDevOps:
            let release = try? await NormalizedStore(storage: storage).fetch(
                StoreRelease.self,
                id: StoreRelease.storeAppId(accountId: account.id, appExternalId: listing.releaseExternalId ?? "")
            )
            return await appStoreVersionRoute(versionId: listing.releaseExternalId, platform: release?.platform, app: app, account: account)
        }
    }

    private func appStoreVersionRoute(versionId: String?, platform: StorePlatform?, app: StoreApp, account: AccountModel) async -> HomeRoute {
        if let versionId, let version = try? await storage.fetch(AppStoreVersionModel.self, id: "version.\(versionId)") {
            return .versionDetail(version: version, account: account)
        }
        let appPlatform: AppPlatform
        switch platform {
        case .macOS: appPlatform = .macOs
        case .tvOS: appPlatform = .tvOs
        case .visionOS: appPlatform = .visionOs
        default: appPlatform = .ios
        }
        return .versionList(appId: app.origin.externalId, platform: appPlatform, account: account)
    }
}
