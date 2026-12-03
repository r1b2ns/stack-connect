import XCTest
@testable import StackConnect

final class AppStatusCategorizerTests: XCTestCase {

    func testCategorizeGroupsReviewStates() {
        let apps: [AppModel] = [
            makeApp(id: "1", state: .waitingForReview),
            makeApp(id: "2", state: .inReview),
            makeApp(id: "3", state: .rejected),
            makeApp(id: "4", state: .readyForSale)
        ]

        let result = AppStatusCategorizer.categorize(apps, phasedByAppId: [:])

        XCTAssertEqual(Set(result.inReview.map(\.id)), ["1", "2", "3"])
        XCTAssertTrue(result.awaitingRelease.isEmpty)
    }

    func testPendingDeveloperReleaseIsAwaitingRelease() {
        let apps = [makeApp(id: "1", state: .pendingDeveloperRelease)]

        let result = AppStatusCategorizer.categorize(apps, phasedByAppId: [:])

        XCTAssertEqual(result.awaitingRelease.map(\.id), ["1"])
        XCTAssertTrue(result.inReview.isEmpty)
    }

    func testReadyForSaleWithActivePhasedIsAwaitingRelease() {
        let apps = [makeApp(id: "1", state: .readyForSale)]
        let phased = ["1": PhasedReleaseModel(id: "phased.1", state: .active)]

        let result = AppStatusCategorizer.categorize(apps, phasedByAppId: phased)

        XCTAssertEqual(result.awaitingRelease.map(\.id), ["1"])
    }

    func testReadyForSaleWithPausedPhasedIsAwaitingRelease() {
        let apps = [makeApp(id: "1", state: .readyForSale)]
        let phased = ["1": PhasedReleaseModel(id: "phased.1", state: .paused)]

        let result = AppStatusCategorizer.categorize(apps, phasedByAppId: phased)

        XCTAssertEqual(result.awaitingRelease.map(\.id), ["1"])
    }

    func testReadyForSaleWithCompletePhasedIsIgnored() {
        let apps = [makeApp(id: "1", state: .readyForSale)]
        let phased = ["1": PhasedReleaseModel(id: "phased.1", state: .complete)]

        let result = AppStatusCategorizer.categorize(apps, phasedByAppId: phased)

        XCTAssertTrue(result.awaitingRelease.isEmpty)
        XCTAssertTrue(result.inReview.isEmpty)
    }

    func testAppsWithoutStateAreIgnored() {
        let apps = [makeApp(id: "1", state: nil)]

        let result = AppStatusCategorizer.categorize(apps, phasedByAppId: [:])

        XCTAssertTrue(result.inReview.isEmpty)
        XCTAssertTrue(result.awaitingRelease.isEmpty)
    }

    // MARK: - awaitingReleaseEntries (per-platform expansion)

    /// The reported bug: the overall-latest/primary version is iOS in a
    /// non-awaiting state, while a tvOS version is `readyForSale` with an active
    /// phased release. The tvOS entry must appear in the awaiting bucket.
    func testAwaitingEntriesSurfacesPhasedTvOSWhilePrimaryIsIOS() {
        let app = makeMultiPlatformApp(
            id: "1",
            primaryState: .prepareForSubmission,
            primaryPlatform: .ios,
            versions: [
                platform(.ios, .prepareForSubmission, versionId: "v-ios"),
                platform(.tvOs, .readyForSale, versionId: "v-tv")
            ]
        )
        let phased = ["v-tv": PhasedReleaseModel(id: "phased.v-tv", state: .active)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.platform, AppPlatform.tvOs.rawValue)
        XCTAssertEqual(entries.first?.appStoreState, .readyForSale)
        XCTAssertEqual(entries.first?.versionString, "1.0-TV_OS")
    }

    /// A tvOS version in `pendingDeveloperRelease` awaits regardless of phased,
    /// while the primary iOS version does not.
    func testAwaitingEntriesSurfacesPendingDeveloperReleaseTvOS() {
        let app = makeMultiPlatformApp(
            id: "1",
            primaryState: .readyForSale,
            primaryPlatform: .ios,
            versions: [
                platform(.ios, .readyForSale, versionId: "v-ios"),
                platform(.tvOs, .pendingDeveloperRelease, versionId: "v-tv")
            ]
        )
        // iOS is readyForSale but has no phased → not awaiting. Only tvOS awaits.
        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertEqual(entries.map(\.platform), [AppPlatform.tvOs.rawValue])
        XCTAssertEqual(entries.first?.appStoreState, .pendingDeveloperRelease)
    }

    /// A `readyForSale` version whose phased release is `complete` is excluded.
    func testAwaitingEntriesExcludesCompletePhasedTvOS() {
        let app = makeMultiPlatformApp(
            id: "1",
            primaryState: .prepareForSubmission,
            primaryPlatform: .ios,
            versions: [
                platform(.ios, .prepareForSubmission, versionId: "v-ios"),
                platform(.tvOs, .readyForSale, versionId: "v-tv")
            ]
        )
        let phased = ["v-tv": PhasedReleaseModel(id: "phased.v-tv", state: .complete)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertTrue(entries.isEmpty)
    }

    /// Two platforms both phasing yield two independent awaiting entries.
    func testAwaitingEntriesEmitsOnePerPhasingPlatform() {
        let app = makeMultiPlatformApp(
            id: "1",
            primaryState: .readyForSale,
            primaryPlatform: .ios,
            versions: [
                platform(.ios, .readyForSale, versionId: "v-ios"),
                platform(.tvOs, .readyForSale, versionId: "v-tv")
            ]
        )
        let phased = [
            "v-ios": PhasedReleaseModel(id: "phased.v-ios", state: .active),
            "v-tv": PhasedReleaseModel(id: "phased.v-tv", state: .paused)
        ]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertEqual(Set(entries.compactMap(\.platform)), [AppPlatform.ios.rawValue, AppPlatform.tvOs.rawValue])
    }

    /// A `readyForSale` version with no phased release is not awaiting.
    func testAwaitingEntriesExcludesReadyForSaleWithoutPhased() {
        let app = makeMultiPlatformApp(
            id: "1",
            primaryState: .readyForSale,
            primaryPlatform: .ios,
            versions: [
                platform(.ios, .readyForSale, versionId: "v-ios"),
                platform(.tvOs, .readyForSale, versionId: "v-tv")
            ]
        )

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertTrue(entries.isEmpty)
    }

    // MARK: - awaitingReleaseEntries fallback (single-platform / no platformVersions)

    /// Single-platform apps (empty `platformVersions`) still behave as before:
    /// pendingDeveloperRelease on the primary state awaits, keyed by app id.
    func testAwaitingEntriesFallbackPendingDeveloperRelease() {
        let app = makeApp(id: "1", state: .pendingDeveloperRelease)

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertEqual(entries.map(\.id), ["1"])
    }

    /// Fallback path: a single-platform `readyForSale` app resolves its phased
    /// release under the app id key.
    func testAwaitingEntriesFallbackReadyForSaleWithPhasedByAppId() {
        let app = makeApp(id: "1", state: .readyForSale)
        let phased = ["1": PhasedReleaseModel(id: "phased.1", state: .active)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertEqual(entries.map(\.id), ["1"])
    }

    /// Fallback path: `readyForSale` with no phased release is not awaiting.
    func testAwaitingEntriesFallbackReadyForSaleWithoutPhasedIsIgnored() {
        let app = makeApp(id: "1", state: .readyForSale)

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertTrue(entries.isEmpty)
    }

    // MARK: - awaitingVersions (phasing version behind a newer prepared version)

    /// The reported bug: the app ships iOS (3.1.0 in `prepareForSubmission`) and
    /// tvOS (3.1.0 `readyForSale`, phasing). The still-phasing tvOS version must
    /// appear in "Awaiting Release", and the entry must keep the app's full
    /// platform list so App Detail's header shows every platform (the regression
    /// showed only the awaiting platform).
    func testAwaitingEntriesSurfacesPhasingVersionBehindNewerPreparedVersion() {
        let app = makeAppWithAwaiting(
            id: "1",
            primaryState: .prepareForSubmission,
            platformVersions: [
                platform(.ios, .prepareForSubmission, versionId: "v-ios-310"),
                platform(.tvOs, .readyForSale, versionId: "v-tv-310")
            ],
            awaitingVersions: [platform(.tvOs, .readyForSale, versionId: "v-tv-310")]
        )
        let phased = ["v-tv-310": PhasedReleaseModel(id: "phased.v-tv", state: .active)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertEqual(entries.count, 1)
        let entry = entries.first
        XCTAssertEqual(entry?.appStoreState, .readyForSale)
        XCTAssertEqual(entry?.platform, AppPlatform.tvOs.rawValue)
        // Regression guard: the entry preserves the app's full platform list so
        // App Detail's header shows iOS AND tvOS, not just the awaiting platform.
        XCTAssertEqual(
            Set(entry?.platformVersions?.compactMap(\.platform) ?? []),
            [AppPlatform.ios.rawValue, AppPlatform.tvOs.rawValue]
        )
        // The widget still resolves the exact phased release for this entry.
        XCTAssertEqual(HomeWidgetDataLoader.phasedRelease(for: entry!, in: phased)?.state, .active)
    }

    /// Same as above but the rollout is paused — it must still appear.
    func testAwaitingEntriesSurfacesPausedPhasingVersionBehindNewerPreparedVersion() {
        let app = makeAppWithAwaiting(
            id: "1",
            primaryState: .prepareForSubmission,
            platformVersions: [platform(.ios, .prepareForSubmission, versionId: "v-310")],
            awaitingVersions: [platform(.ios, .readyForSale, versionId: "v-303")]
        )
        let phased = ["v-303": PhasedReleaseModel(id: "phased.v-303", state: .paused)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.appStoreState, .readyForSale)
    }

    /// The same platform can expose both a newer `pendingDeveloperRelease` version
    /// and an older still-phasing `readyForSale` version — both must appear, and
    /// the widget must resolve each to its own phased release.
    func testAwaitingEntriesEmitsBothPendingAndPhasingForSamePlatform() {
        let pending = AppPlatformVersion(platform: AppPlatform.ios.rawValue, appStoreState: .pendingDeveloperRelease, versionString: "3.1.1", id: "v-311")
        let phasing = AppPlatformVersion(platform: AppPlatform.ios.rawValue, appStoreState: .readyForSale, versionString: "3.0.3", id: "v-303")
        let app = makeAppWithAwaiting(
            id: "1",
            primaryState: .pendingDeveloperRelease,
            platformVersions: [pending],
            awaitingVersions: [pending, phasing]
        )
        let phased = ["v-303": PhasedReleaseModel(id: "phased.v-303", state: .active)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(Set(entries.compactMap(\.versionString)), ["3.1.1", "3.0.3"])

        // The widget resolves each entry to its own phased release by
        // platform + version string: the phasing 3.0.3 gets the active rollout,
        // the pending 3.1.1 has none.
        let phasingEntry = entries.first { $0.versionString == "3.0.3" }
        let pendingEntry = entries.first { $0.versionString == "3.1.1" }
        XCTAssertEqual(HomeWidgetDataLoader.phasedRelease(for: phasingEntry!, in: phased)?.state, .active)
        XCTAssertNil(HomeWidgetDataLoader.phasedRelease(for: pendingEntry!, in: phased))
    }

    /// A non-nil (even empty) `awaitingVersions` is authoritative: it short-circuits
    /// the legacy `platformVersions` fallback.
    func testEmptyAwaitingVersionsSuppressesLegacyPlatformVersionsFallback() {
        let app = makeAppWithAwaiting(
            id: "1",
            primaryState: .readyForSale,
            platformVersions: [platform(.ios, .readyForSale, versionId: "v-1")],
            awaitingVersions: []
        )
        let phased = ["v-1": PhasedReleaseModel(id: "phased.v-1", state: .active)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)

        XCTAssertTrue(entries.isEmpty)
    }

    // MARK: - loadPhasedReleases integration

    /// Regression: `loadPhasedReleases` must look up phased releases for versions
    /// in `awaitingVersions` (a still-phasing readyForSale version behind a newer
    /// prepared one), not only `platformVersions` — otherwise the app never
    /// surfaces in Awaiting Release even though its rollout was stored.
    func testLoadPhasedReleasesIncludesAwaitingVersionsBehindNewerVersion() async throws {
        let storage = MockPersistentStorable()
        try await storage.save(
            PhasedReleaseModel(id: "p", state: .active, currentDayNumber: 3),
            id: "phased.v-303"
        )
        let app = makeAppWithAwaiting(
            id: "1",
            primaryState: .prepareForSubmission,
            platformVersions: [platform(.ios, .prepareForSubmission, versionId: "v-310")],
            awaitingVersions: [platform(.ios, .readyForSale, versionId: "v-303")]
        )

        let phased = await HomeWidgetDataLoader.loadPhasedReleases(for: [app], storage: storage)

        // The phasing version's rollout is loaded even though it isn't in platformVersions.
        XCTAssertEqual(phased["v-303"]?.state, .active)

        // End-to-end: the app now surfaces in Awaiting Release.
        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: phased)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.appStoreState, .readyForSale)
    }

    // MARK: - Per-platform icon on awaiting entries

    /// An awaiting entry carries the per-platform icon when the version has one,
    /// so each platform's row shows its own real icon (not the app's single icon).
    func testAwaitingEntryUsesPerPlatformIconWhenPresent() {
        let awaiting = AppPlatformVersion(
            platform: AppPlatform.tvOs.rawValue,
            appStoreState: .pendingDeveloperRelease,
            versionString: "1.0",
            id: "v-tv",
            iconUrl: "https://cdn/tv-icon.png"
        )
        let app = AppModel(
            id: "1",
            name: "App 1",
            bundleId: "com.test.1",
            accountId: "acc",
            iconUrl: "https://cdn/app-icon.png",
            appStoreState: .pendingDeveloperRelease,
            awaitingVersions: [awaiting]
        )

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.iconUrl, "https://cdn/tv-icon.png")
    }

    /// When the per-platform icon is nil, the awaiting entry falls back to the
    /// app's single icon.
    func testAwaitingEntryFallsBackToAppIconWhenPerPlatformIconNil() {
        let awaiting = AppPlatformVersion(
            platform: AppPlatform.ios.rawValue,
            appStoreState: .pendingDeveloperRelease,
            versionString: "1.0",
            id: "v-ios",
            iconUrl: nil
        )
        let app = AppModel(
            id: "1",
            name: "App 1",
            bundleId: "com.test.1",
            accountId: "acc",
            iconUrl: "https://cdn/app-icon.png",
            appStoreState: .pendingDeveloperRelease,
            awaitingVersions: [awaiting]
        )

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.iconUrl, "https://cdn/app-icon.png")
    }

    /// Scope guard: In Review entries keep the app's single icon even when the
    /// per-platform version carries its own icon (only Awaiting swaps icons).
    func testInReviewEntryKeepsAppIconIgnoringPerPlatformIcon() {
        let version = AppPlatformVersion(
            platform: AppPlatform.tvOs.rawValue,
            appStoreState: .inReview,
            versionString: "1.0",
            id: "v-tv",
            iconUrl: "https://cdn/tv-icon.png"
        )
        let app = AppModel(
            id: "1",
            name: "App 1",
            bundleId: "com.test.1",
            accountId: "acc",
            iconUrl: "https://cdn/app-icon.png",
            appStoreState: .inReview,
            platformVersions: [version]
        )

        let entries = AppStatusCategorizer.inReviewEntries([app])

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.iconUrl, "https://cdn/app-icon.png")
    }

    // MARK: - Deduplication across accounts

    /// The reported bug: the same ASC team registered twice (allowed on purpose —
    /// each import mints a fresh account id) stores the same app under two
    /// `accountId`s. Home reads every account's apps, so the app expanded into one
    /// iOS + one tvOS row per record, showing 4 rows and a header count of 4.
    /// Identical (app, platform, version) rows are the same release → 2 rows.
    func testAwaitingEntriesDeduplicatesSameAppRegisteredUnderTwoAccounts() {
        let versions = [
            AppPlatformVersion(platform: AppPlatform.ios.rawValue, appStoreState: .pendingDeveloperRelease, versionString: "3.1.0", id: "v-ios"),
            AppPlatformVersion(platform: AppPlatform.tvOs.rawValue, appStoreState: .pendingDeveloperRelease, versionString: "3.1.2", id: "v-tv")
        ]
        let entries = AppStatusCategorizer.awaitingReleaseEntries(
            [
                makeAppForAccount(id: "1", accountId: "acc-a", awaitingVersions: versions),
                makeAppForAccount(id: "1", accountId: "acc-b", awaitingVersions: versions)
            ],
            phasedByVersionId: [:]
        )

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.map(\.platform), [AppPlatform.ios.rawValue, AppPlatform.tvOs.rawValue])
        XCTAssertEqual(entries.map(\.versionString), ["3.1.0", "3.1.2"])
    }

    /// Same duplication, In Review bucket.
    func testInReviewEntriesDeduplicatesSameAppRegisteredUnderTwoAccounts() {
        let versions = [
            AppPlatformVersion(platform: AppPlatform.ios.rawValue, appStoreState: .inReview, versionString: "3.1.0", id: "v-ios"),
            AppPlatformVersion(platform: AppPlatform.tvOs.rawValue, appStoreState: .waitingForReview, versionString: "3.1.2", id: "v-tv")
        ]
        let entries = AppStatusCategorizer.inReviewEntries([
            makeAppForAccount(id: "1", accountId: "acc-a", platformVersions: versions),
            makeAppForAccount(id: "1", accountId: "acc-b", platformVersions: versions)
        ])

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.map(\.platform), [AppPlatform.ios.rawValue, AppPlatform.tvOs.rawValue])
    }

    /// The fallback path (no per-platform versions) dedupes too.
    func testAwaitingEntriesFallbackDeduplicatesSameAppAcrossAccounts() {
        let entries = AppStatusCategorizer.awaitingReleaseEntries(
            [
                AppModel(id: "1", name: "App 1", bundleId: "com.test.1", platform: AppPlatform.ios.rawValue, accountId: "acc-a", appStoreState: .pendingDeveloperRelease, versionString: "3.1.0"),
                AppModel(id: "1", name: "App 1", bundleId: "com.test.1", platform: AppPlatform.ios.rawValue, accountId: "acc-b", appStoreState: .pendingDeveloperRelease, versionString: "3.1.0")
            ],
            phasedByVersionId: [:]
        )

        XCTAssertEqual(entries.count, 1)
    }

    /// Regression guard for the dedupe key: two versions of the SAME platform are
    /// legitimate (a still-phasing `readyForSale` behind a newer pending one) and
    /// must survive even when the app is duplicated across accounts. Keying on
    /// app id + platform alone would collapse these and hide a live rollout.
    func testDedupeKeepsDistinctVersionsOfSamePlatformWhenDuplicatedAcrossAccounts() {
        let pending = AppPlatformVersion(platform: AppPlatform.ios.rawValue, appStoreState: .pendingDeveloperRelease, versionString: "3.1.1", id: "v-311")
        let phasing = AppPlatformVersion(platform: AppPlatform.ios.rawValue, appStoreState: .readyForSale, versionString: "3.0.3", id: "v-303")
        let phased = ["v-303": PhasedReleaseModel(id: "phased.v-303", state: .active)]

        let entries = AppStatusCategorizer.awaitingReleaseEntries(
            [
                makeAppForAccount(id: "1", accountId: "acc-a", awaitingVersions: [pending, phasing]),
                makeAppForAccount(id: "1", accountId: "acc-b", awaitingVersions: [pending, phasing])
            ],
            phasedByVersionId: phased
        )

        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.map(\.versionString), ["3.1.1", "3.0.3"])
    }

    /// Distinct apps are never collapsed, and first occurrence wins (stable order).
    func testDedupePreservesDistinctAppsAndOrder() {
        let entries = AppStatusCategorizer.awaitingReleaseEntries(
            [
                makeApp(id: "1", state: .pendingDeveloperRelease),
                makeApp(id: "2", state: .pendingDeveloperRelease),
                makeApp(id: "1", state: .pendingDeveloperRelease)
            ],
            phasedByVersionId: [:]
        )

        XCTAssertEqual(entries.map(\.id), ["1", "2"])
    }

    /// The entry identity is what the widgets' `ForEach` keys on: rows of the same
    /// app differ by platform/version, so their identities must not collide.
    func testStatusEntryIDDistinguishesPlatformAndVersion() {
        var ios310 = makeApp(id: "1", state: .pendingDeveloperRelease)
        ios310.platform = AppPlatform.ios.rawValue
        ios310.versionString = "3.1.0"
        var tv312 = ios310
        tv312.platform = AppPlatform.tvOs.rawValue
        tv312.versionString = "3.1.2"
        var ios303 = ios310
        ios303.versionString = "3.0.3"

        XCTAssertEqual(Set([ios310, tv312, ios303].map(\.statusEntryID)).count, 3)
        // Same app id + platform + version → same identity (the duplicate rows).
        XCTAssertEqual(ios310.statusEntryID, ios310.statusEntryID)
    }

    // MARK: - ACCEPTED (approved, waiting for the developer to release)

    /// Regression: `ACCEPTED` versions disappeared from Home/widgets because no
    /// awaiting-release check included `.accepted`. It must behave exactly like
    /// `pendingDeveloperRelease`.
    func testAcceptedIsAwaitingReleaseEligible() {
        XCTAssertTrue(AppStoreState.accepted.isAwaitingReleaseEligible)
        XCTAssertTrue(AppStoreState.pendingDeveloperRelease.isAwaitingReleaseEligible)
        XCTAssertFalse(AppStoreState.prepareForSubmission.isAwaitingReleaseEligible)
    }

    func testCategorizePutsAcceptedInAwaitingRelease() {
        let apps = [makeApp(id: "1", state: .accepted)]

        let result = AppStatusCategorizer.categorize(apps, phasedByAppId: [:])

        XCTAssertEqual(result.awaitingRelease.map(\.id), ["1"])
        XCTAssertTrue(result.inReview.isEmpty)
    }

    /// Fallback path: primary state `accepted` with no per-platform data awaits.
    func testAwaitingEntriesFallbackAccepted() {
        let app = makeApp(id: "1", state: .accepted)

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertEqual(entries.map(\.id), ["1"])
        XCTAssertEqual(entries.first?.appStoreState, .accepted)
    }

    /// Legacy `platformVersions` path: an `accepted` tvOS version awaits without
    /// any phased release, while the primary iOS version does not.
    func testAwaitingEntriesSurfacesAcceptedPlatformVersion() {
        let app = makeMultiPlatformApp(
            id: "1",
            primaryState: .prepareForSubmission,
            primaryPlatform: .ios,
            versions: [
                platform(.ios, .prepareForSubmission, versionId: "v-ios"),
                platform(.tvOs, .accepted, versionId: "v-tv")
            ]
        )

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertEqual(entries.map(\.platform), [AppPlatform.tvOs.rawValue])
        XCTAssertEqual(entries.first?.appStoreState, .accepted)
    }

    /// Preferred `awaitingVersions` path: an `accepted` version awaits.
    func testAwaitingEntriesSurfacesAcceptedAwaitingVersion() {
        let app = makeAppWithAwaiting(
            id: "1",
            primaryState: .accepted,
            platformVersions: [platform(.ios, .accepted, versionId: "v-ios")],
            awaitingVersions: [platform(.ios, .accepted, versionId: "v-ios")]
        )

        let entries = AppStatusCategorizer.awaitingReleaseEntries([app], phasedByVersionId: [:])

        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.appStoreState, .accepted)
        XCTAssertEqual(entries.first?.platform, AppPlatform.ios.rawValue)
    }

    // MARK: - Helpers

    private func makeAppForAccount(
        id: String,
        accountId: String,
        platformVersions: [AppPlatformVersion]? = nil,
        awaitingVersions: [AppPlatformVersion]? = nil
    ) -> AppModel {
        AppModel(
            id: id,
            name: "App \(id)",
            bundleId: "com.test.\(id)",
            platform: AppPlatform.ios.rawValue,
            accountId: accountId,
            appStoreState: .pendingDeveloperRelease,
            versionString: "3.1.0",
            platformVersions: platformVersions,
            awaitingVersions: awaitingVersions
        )
    }

    private func makeApp(id: String, state: AppStoreState?) -> AppModel {
        AppModel(
            id: id,
            name: "App \(id)",
            bundleId: "com.test.\(id)",
            accountId: "acc",
            appStoreState: state
        )
    }

    private func platform(
        _ platform: AppPlatform,
        _ state: AppStoreState,
        versionId: String
    ) -> AppPlatformVersion {
        AppPlatformVersion(
            platform: platform.rawValue,
            appStoreState: state,
            versionString: "1.0-\(platform.rawValue)",
            id: versionId
        )
    }

    private func makeMultiPlatformApp(
        id: String,
        primaryState: AppStoreState,
        primaryPlatform: AppPlatform,
        versions: [AppPlatformVersion]
    ) -> AppModel {
        AppModel(
            id: id,
            name: "App \(id)",
            bundleId: "com.test.\(id)",
            platform: primaryPlatform.rawValue,
            accountId: "acc",
            appStoreState: primaryState,
            versionString: "1.0-primary",
            platformVersions: versions
        )
    }

    private func makeAppWithAwaiting(
        id: String,
        primaryState: AppStoreState,
        primaryPlatform: AppPlatform = .ios,
        platformVersions: [AppPlatformVersion],
        awaitingVersions: [AppPlatformVersion]
    ) -> AppModel {
        AppModel(
            id: id,
            name: "App \(id)",
            bundleId: "com.test.\(id)",
            platform: primaryPlatform.rawValue,
            accountId: "acc",
            appStoreState: primaryState,
            versionString: "1.0-primary",
            platformVersions: platformVersions,
            awaitingVersions: awaitingVersions
        )
    }
}
