#if DEBUG
import Foundation
import StackCoreRust

/// The core's Stores sync (`SyncService.syncStore*`), in memory: normalizes a
/// fake App Store Connect team or Google Play developer into the Stores
/// records exactly as `stores-records-contract.md` describes, writes each one
/// into the host `BlobStore` under its type name, then prunes the account's
/// (and, for per-app types, the app's) stale blobs, like the Rust core.
///
/// Used by `FakeCoreSyncService` in fake data mode, so the unified Stores
/// screens show the fake accounts with no network.
struct FakeStoresSync {

    let provider: StackCoreRust.Provider
    let store: BlobStore
    /// The app's account id (`AccountModel.id`), stamped into every record.
    let accountId: String

    // MARK: - Entry points

    func syncApps() async {
        let records: [StoreApp]
        switch provider {
        case let asc as FakeAppStoreConnectProvider:
            records = asc.team.state.read { state in
                state.apps.map { app in
                    StoreApp(id: id(app.id), origin: origin(.apple, app.id), name: app.name, identifier: app.bundleId,
                             platforms: [], details: .appStore(StoreAppPlatformDetails(rawPlatform: nil)))
                }
            }
        case let play as FakeGooglePlayProvider:
            records = play.developer.state.read { state in
                state.apps.map { app in
                    StoreApp(id: id(app.id), origin: origin(.googlePlay, app.id), name: app.name, identifier: app.bundleId,
                             platforms: [.android], details: .googlePlay(StoreAppPlatformDetails(rawPlatform: app.platform ?? "ANDROID")))
                }
            }
        default:
            records = []
        }
        await persist(records, appExternalId: nil)
    }

    func syncReleases(appExternalIds: [String]) async {
        for app in appExternalIds {
            await persist(releases(app: app), appExternalId: app)
        }
    }

    func syncBuilds(appExternalIds: [String]) async {
        for app in appExternalIds {
            await persist(builds(app: app), appExternalId: app)
        }
    }

    func syncTesterGroups(appExternalIds: [String]) async {
        for app in appExternalIds {
            await persist(testerGroups(app: app), appExternalId: app)
        }
    }

    /// Releases and tester groups of each app, read together (the core reads
    /// a Google Play app's tracks through one edit).
    func syncReleasesAndTesterGroups(appExternalIds: [String]) async {
        for app in appExternalIds {
            await persist(releases(app: app), appExternalId: app)
            await persist(testerGroups(app: app), appExternalId: app)
        }
    }

    func syncListings(appExternalIds: [String]) async {
        for app in appExternalIds {
            await persist(listings(app: app), appExternalId: app)
        }
    }

    func syncTeam() async {
        await persist(team(), appExternalId: nil)
    }

    // MARK: - Releases

    private static let onSaleStates: Set<String> = ["READY_FOR_SALE", "PREORDER_READY_FOR_SALE", "READY_FOR_DISTRIBUTION"]
    private static let phasedSchedule: [Double] = [0.01, 0.02, 0.05, 0.10, 0.20, 0.50, 1.0]

    private func releases(app: String) -> [StoreRelease] {
        switch provider {
        case let asc as FakeAppStoreConnectProvider:
            return asc.team.state.read { state in
                (state.versions[app] ?? []).map { version in
                    let raw = version.appStoreState ?? version.appVersionState
                    let phased = raw.map(Self.onSaleStates.contains) == true ? state.phasedReleases[version.id] : nil
                    let rollout: Rollout? = phased.flatMap { phased in
                        guard phased.state == "ACTIVE" || phased.state == "PAUSED" else { return nil }
                        let day = phased.currentDayNumber.map(Int.init)
                        let fraction = day.flatMap { (1...7).contains($0) ? Self.phasedSchedule[$0 - 1] : nil }
                        return Rollout(fraction: fraction, isPaused: phased.state == "PAUSED", phase: day)
                    }
                    return StoreRelease(
                        id: id(version.id),
                        origin: origin(.apple, version.id),
                        appExternalId: app,
                        versionName: version.versionString,
                        buildNumbers: [],
                        channel: .production,
                        status: Self.appStoreStatus(raw, phasedState: phased?.state),
                        rollout: rollout,
                        releaseNotes: [:],
                        platform: Self.applePlatform(version.platform),
                        createdAt: version.createdDate,
                        details: .appStore(StoreReleaseAppStoreDetails(
                            rawState: version.appStoreState,
                            appVersionState: version.appVersionState,
                            copyright: version.copyright,
                            releaseType: version.releaseType,
                            rawPlatform: version.platform,
                            phasedReleaseId: phased?.id,
                            phasedReleaseState: phased?.state,
                            phasedReleaseStartDate: phased?.startDate,
                            phasedReleaseTotalPauseDuration: phased?.totalPauseDuration.map(Int.init)
                        ))
                    )
                }
            }
        case let play as FakeGooglePlayProvider:
            return play.developer.state.read { state in
                let lifecycles = state.lifecycles[app] ?? [:]
                return (state.tracks[app] ?? []).flatMap { track in
                    track.releases.map { release in
                        let codes = release.versionCodes.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
                        let suffix = codes.isEmpty ? "name:\(release.name ?? "")" : codes.joined(separator: ",")
                        let externalId = "\(app)/\(track.track)/\(suffix)"
                        let lifecycle = lifecycles[FakeGooglePlayState.releaseKey(track: track.track, versionCodes: release.versionCodes)]
                        let rollout: Rollout? = (release.status == "inProgress" || release.status == "halted")
                            ? Rollout(fraction: release.userFraction, isPaused: release.status == "halted", phase: nil)
                            : nil
                        return StoreRelease(
                            id: id(externalId),
                            origin: origin(.googlePlay, externalId),
                            appExternalId: app,
                            versionName: release.name,
                            buildNumbers: codes,
                            channel: Self.playChannel(track.track),
                            status: Self.playStatus(lifecycle: lifecycle, status: release.status),
                            rollout: rollout,
                            releaseNotes: Dictionary(release.releaseNotes.map { ($0.language, $0.text) }, uniquingKeysWith: { first, _ in first }),
                            platform: Self.playPlatform(track.track),
                            createdAt: nil,
                            details: .googlePlay(StoreReleaseGooglePlayDetails(
                                track: track.track,
                                rawStatus: release.status,
                                rawLifecycleState: lifecycle,
                                inAppUpdatePriority: release.inAppUpdatePriority.map(Int.init),
                                countryTargeting: release.countryTargeting.map { CountryTargeting(countries: $0.countries, includeRestOfWorld: $0.includeRestOfWorld) }
                            ))
                        )
                    }
                }
            }
        default:
            return []
        }
    }

    static func appStoreStatus(_ raw: String?, phasedState: String?) -> ReleaseStatus {
        switch raw {
        case "PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED": return .draft
        case "READY_FOR_REVIEW", "WAITING_FOR_EXPORT_COMPLIANCE": return .readyToSubmit
        case "WAITING_FOR_REVIEW", "IN_REVIEW", "PROCESSING_FOR_APP_STORE", "PROCESSING_FOR_DISTRIBUTION": return .inReview
        case "REJECTED", "METADATA_REJECTED", "INVALID_BINARY": return .rejected
        case "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "ACCEPTED", "PENDING_CONTRACT": return .approvedNotLive
        case "READY_FOR_SALE", "PREORDER_READY_FOR_SALE", "READY_FOR_DISTRIBUTION":
            switch phasedState {
            case "ACTIVE": return .rollingOut
            case "PAUSED": return .halted
            default: return .live
            }
        case "REPLACED_WITH_NEW_VERSION": return .replaced
        case "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE": return .removed
        default: return .unknown
        }
    }

    static func playStatus(lifecycle: String?, status: String?) -> ReleaseStatus {
        switch lifecycle {
        case "RELEASE_LIFECYCLE_STATE_DRAFT", "RELEASE_LIFECYCLE_STATE_NOT_SENT_FOR_REVIEW": return .draft
        case "RELEASE_LIFECYCLE_STATE_IN_REVIEW": return .inReview
        case "RELEASE_LIFECYCLE_STATE_NOT_APPROVED": return .rejected
        case "RELEASE_LIFECYCLE_STATE_APPROVED_NOT_PUBLISHED": return .approvedNotLive
        case "RELEASE_LIFECYCLE_STATE_PUBLISHED", nil:
            switch status {
            case "inProgress": return .rollingOut
            case "halted": return .halted
            case "completed": return .live
            case "draft" where lifecycle == nil: return .draft
            default: return .unknown
            }
        default: return .unknown
        }
    }

    static func playChannel(_ track: String) -> ReleaseChannel {
        let base = track.split(separator: ":").last.map(String.init) ?? track
        switch base {
        case "production": return .production
        case "beta": return .testing(level: .open, name: track)
        case "internal": return .testing(level: .internal, name: track)
        default: return .testing(level: .closed, name: track)
        }
    }

    static func playPlatform(_ track: String) -> StorePlatform {
        if track.hasPrefix("wear:") { return .wearOS }
        if track.hasPrefix("tv:") { return .androidTv }
        return .android
    }

    static func applePlatform(_ raw: String?) -> StorePlatform? {
        switch raw {
        case "IOS": return .ios
        case "MAC_OS": return .macOS
        case "TV_OS": return .tvOS
        case "VISION_OS": return .visionOS
        default: return nil
        }
    }

    // MARK: - Builds

    private func builds(app: String) -> [StoreBuild] {
        switch provider {
        case let asc as FakeAppStoreConnectProvider:
            return asc.team.state.read { state in
                (state.builds[app] ?? []).map { build in
                    let buildState: BuildState
                    if build.expired == true {
                        buildState = .expired
                    } else {
                        switch build.processingState {
                        case "PROCESSING": buildState = .processing
                        case "VALID": buildState = .valid
                        case "INVALID": buildState = .invalid
                        case "FAILED": buildState = .failed
                        default: buildState = .unknown
                        }
                    }
                    return StoreBuild(
                        id: id(build.id), origin: origin(.apple, build.id), appExternalId: app,
                        buildNumber: build.version ?? "", versionName: build.marketingVersion,
                        platform: Self.applePlatform(build.platform), uploadedAt: build.uploadedDate,
                        expiresAt: build.expirationDate, state: buildState, iconUrl: build.iconUrl,
                        details: .appStore(StoreBuildAppStoreDetails(
                            rawProcessingState: build.processingState, expired: build.expired, minOsVersion: build.minOsVersion,
                            externalBuildState: build.externalBuildState, internalBuildState: build.internalBuildState,
                            betaReviewState: build.betaReviewState, buildAudienceType: build.buildAudienceType,
                            usesNonExemptEncryption: build.usesNonExemptEncryption
                        ))
                    )
                }
            }
        case let play as FakeGooglePlayProvider:
            return play.developer.state.read { state in
                (state.bundles[app] ?? []).map { bundle in
                    let externalId = "\(app)/\(bundle.versionCode)"
                    return StoreBuild(
                        id: id(externalId), origin: origin(.googlePlay, externalId), appExternalId: app,
                        buildNumber: bundle.versionCode, versionName: nil, platform: .android, uploadedAt: nil,
                        expiresAt: nil, state: .valid, iconUrl: nil,
                        details: .googlePlay(StoreBuildGooglePlayDetails(sha256: bundle.sha256))
                    )
                }
            }
        default:
            return []
        }
    }

    // MARK: - Tester groups

    private func testerGroups(app: String) -> [TesterGroup] {
        switch provider {
        case let asc as FakeAppStoreConnectProvider:
            return asc.team.state.read { state in
                (state.betaGroups[app] ?? []).map { group in
                    let level: TestingLevel = group.isInternalGroup == true ? .internal : (group.publicLinkEnabled == true ? .open : .closed)
                    return TesterGroup(
                        id: id(group.id), origin: origin(.apple, group.id), appExternalId: app,
                        name: group.name ?? "", level: level, testerCount: nil, publicLink: group.publicLink,
                        createdAt: group.createdDate,
                        details: .appStore(TesterGroupAppStoreDetails(
                            isInternalGroup: group.isInternalGroup, hasAccessToAllBuilds: group.hasAccessToAllBuilds,
                            publicLinkEnabled: group.publicLinkEnabled, feedbackEnabled: group.feedbackEnabled
                        ))
                    )
                }
            }
        case let play as FakeGooglePlayProvider:
            return play.developer.state.read { state in
                (state.tracks[app] ?? []).compactMap { track in
                    guard case .testing(let level, _) = Self.playChannel(track.track) else { return nil }
                    let externalId = "\(app)/\(track.track)"
                    return TesterGroup(
                        id: id(externalId), origin: origin(.googlePlay, externalId), appExternalId: app,
                        name: track.track, level: level, testerCount: nil, publicLink: nil, createdAt: nil,
                        details: .googlePlay(TesterGroupGooglePlayDetails(track: track.track, releaseCount: track.releases.count))
                    )
                }
            }
        default:
            return []
        }
    }

    // MARK: - Listings

    private func listings(app: String) -> [StoreListing] {
        switch provider {
        case let asc as FakeAppStoreConnectProvider:
            return asc.team.state.read { state in
                let versions = state.versions[app] ?? []
                let infoTexts = state.appInfos[app]?.localizations ?? []
                // Like the core: one version per platform (the newest on-sale
                // one, else the newest), so a multi-platform app gets one
                // listing set per platform. No versions: the app info only.
                var platforms: [String?] = []
                for version in versions where !platforms.contains(version.platform) {
                    platforms.append(version.platform)
                }
                let picked: [StackCoreRust.AppStoreVersionInfo?] = versions.isEmpty ? [nil] : platforms.map { platform in
                    let candidates = versions.filter { $0.platform == platform }
                    return candidates.first { ($0.appStoreState ?? $0.appVersionState).map(Self.onSaleStates.contains) == true } ?? candidates.first
                }
                return picked.flatMap { version -> [StoreListing] in
                    let versionTexts = version.map { state.versionLocalizations[$0.id] ?? [] } ?? []
                    let locales = Array(Set(versionTexts.compactMap(\.locale) + infoTexts.map(\.locale))).sorted()
                    return locales.map { locale in
                        let text = versionTexts.first { $0.locale == locale }
                        let info = infoTexts.first { $0.locale == locale }
                        let externalId = "\(app)/\(version?.id ?? "-")/\(locale)"
                        return StoreListing(
                            id: id(externalId), origin: origin(.apple, externalId), appExternalId: app,
                            releaseExternalId: version?.id, locale: locale, title: info?.name, subtitle: info?.subtitle,
                            description: text?.description, keywords: text?.keywords, whatsNew: text?.whatsNew,
                            promotionalText: text?.promotionalText, marketingUrl: text?.marketingUrl, supportUrl: text?.supportUrl,
                            details: .appStore(StoreListingAppStoreDetails(
                                versionLocalizationId: text?.id, appInfoLocalizationId: info?.id, privacyPolicyUrl: info?.privacyPolicyUrl
                            ))
                        )
                    }
                }
            }
        case let play as FakeGooglePlayProvider:
            return play.developer.state.read { state in
                (state.listings[app] ?? []).map { listing in
                    let externalId = "\(app)/\(listing.language)"
                    return StoreListing(
                        id: id(externalId), origin: origin(.googlePlay, externalId), appExternalId: app,
                        releaseExternalId: nil, locale: listing.language, title: listing.title, subtitle: listing.shortDescription,
                        description: listing.fullDescription, keywords: nil, whatsNew: nil, promotionalText: nil,
                        marketingUrl: nil, supportUrl: nil,
                        details: .googlePlay(StoreListingGooglePlayDetails(videoUrl: listing.video))
                    )
                }
            }
        default:
            return []
        }
    }

    // MARK: - Team

    private static let ascRoles: [String: TeamRole] = [
        "ACCOUNT_HOLDER": .accountHolder, "ADMIN": .admin, "APP_MANAGER": .appManager, "DEVELOPER": .developer,
        "MARKETING": .marketing, "FINANCE": .finance, "SALES": .sales, "CUSTOMER_SUPPORT": .support,
        "ACCESS_TO_REPORTS": .reports
    ]

    private static let playRoles: [String: TeamRole] = [
        "CAN_MANAGE_PERMISSIONS": .admin, "CAN_MANAGE_PUBLIC_APKS": .appManager,
        "CAN_MANAGE_TRACK_APKS": .developer, "CAN_MANAGE_DRAFT_APPS": .developer, "CAN_MANAGE_TRACK_USERS": .developer,
        "CAN_MANAGE_APP_CONTENT": .developer, "CAN_MANAGE_DEEPLINKS": .developer, "CAN_EDIT_GAMES": .developer,
        "CAN_PUBLISH_GAMES": .developer, "CAN_MANAGE_PUBLIC_LISTING": .marketing, "CAN_VIEW_FINANCIAL_DATA": .finance,
        "CAN_MANAGE_ORDERS": .finance, "CAN_REPLY_TO_REVIEWS": .support, "CAN_VIEW_NON_FINANCIAL_DATA": .reports,
        "CAN_VIEW_APP_QUALITY": .reports
    ]

    private static func normalizedRoles(_ raw: [String], table: [String: TeamRole]) -> [TeamRole] {
        let roles = Set(raw.compactMap { table[$0.replacingOccurrences(of: "_GLOBAL", with: "")] })
        return TeamRole.allCases.filter(roles.contains)
    }

    private func team() -> [TeamMember] {
        switch provider {
        case let asc as FakeAppStoreConnectProvider:
            return asc.team.state.read { state in
                state.users.map { user in
                    let name = [user.firstName, user.lastName].compactMap { $0 }.joined(separator: " ")
                    let access: AppAccess = user.allAppsVisible ? .all : .apps(user.isPending ? [] : (state.userVisibleApps[user.id] ?? []))
                    return TeamMember(
                        id: id(user.id), origin: origin(.apple, user.id), email: user.email,
                        name: name.isEmpty ? nil : name, roles: Self.normalizedRoles(user.roles, table: Self.ascRoles),
                        appAccess: access, state: user.isPending ? .invited : .active, expiresAt: user.expirationDate,
                        details: .appStore(TeamMemberAppStoreDetails(rawRoles: user.roles, provisioningAllowed: user.provisioningAllowed, isPending: user.isPending))
                    )
                }
            }
        case let play as FakeGooglePlayProvider:
            return play.developer.state.read { state in
                state.users.map { user in
                    let raw = user.developerAccountPermissions + user.grants.flatMap(\.appLevelPermissions)
                    let memberState: MemberState
                    switch user.accessState {
                    case "INVITED": memberState = .invited
                    case "INVITATION_EXPIRED", "ACCESS_EXPIRED": memberState = .expired
                    default: memberState = .active
                    }
                    return TeamMember(
                        id: id(user.email), origin: origin(.googlePlay, user.email), email: user.email, name: nil,
                        roles: Self.normalizedRoles(raw, table: Self.playRoles),
                        appAccess: user.developerAccountPermissions.isEmpty ? .apps(user.grants.map(\.packageName)) : .all,
                        state: memberState, expiresAt: user.expirationTime,
                        details: .googlePlay(TeamMemberGooglePlayDetails(
                            rawAccessState: user.accessState, developerAccountPermissions: user.developerAccountPermissions,
                            grants: user.grants.map { PlayGrant(packageName: $0.packageName, appLevelPermissions: $0.appLevelPermissions) },
                            partial: user.partial
                        ))
                    )
                }
            }
        default:
            return []
        }
    }

    // MARK: - Persistence

    private func id(_ externalId: String) -> String {
        "\(accountId).\(externalId)"
    }

    private func origin(_ provider: ProviderType, _ externalId: String) -> RecordOrigin {
        RecordOrigin(accountId: accountId, provider: provider, externalId: externalId)
    }

    /// Writes `records`, then deletes the account's (and `appExternalId`'s)
    /// other blobs of the type. The host store blocks on its async storage,
    /// so it runs on a plain dispatch thread, never the Swift concurrency pool.
    private func persist<Record: NormalizedRecord>(_ records: [Record], appExternalId: String?) async {
        let encoder = JSONEncoder()
        let blobs: [(id: String, json: String)] = records.compactMap { record in
            guard let data = try? encoder.encode(record), let json = String(data: data, encoding: .utf8) else { return nil }
            return (record.id, json)
        }
        let store = self.store
        let accountId = self.accountId
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                var kept = Set<String>()
                for blob in blobs {
                    store.save(typeName: Record.storageKey, id: blob.id, json: blob.json)
                    kept.insert(blob.id)
                }
                for json in store.fetchAll(typeName: Record.storageKey) {
                    guard let head = try? JSONDecoder().decode(FakeBlobHead.self, from: Data(json.utf8)),
                          head.origin.accountId == accountId,
                          appExternalId == nil || head.appExternalId == appExternalId,
                          !kept.contains(head.id) else { continue }
                    store.delete(typeName: Record.storageKey, id: head.id)
                }
                continuation.resume()
            }
        }
    }
}

/// The part of a Stores blob the pruning reads (the core's `BlobHead`).
private struct FakeBlobHead: Decodable {
    struct Origin: Decodable {
        let accountId: String
    }
    let id: String
    let origin: Origin
    let appExternalId: String?
}
#endif
