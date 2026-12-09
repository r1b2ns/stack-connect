#if DEBUG
import Foundation
import Security
import SwiftData

/// The fake accounts and their (placeholder) credentials.
///
/// Only the `AccountModel`s are written to the fake SwiftData store; apps,
/// versions, reviews, caches… are filled by the app's own sync paths from the
/// fake providers, exactly as with real accounts. One exception: the Google
/// Play tracks cache, which only an edit-based read fills (the user opening
/// Tracks), is seeded as if Tracks had been opened yesterday, so the Home shows
/// the staged rollout percentages (plan H3).
enum FakeDataSeeder {

    /// Bump to re-seed existing fake stores after the seeded accounts change.
    static let seedVersion = "v5"
    static let markerTypeName = "FakeDataSeedMarker"

    enum AccountID {
        static let northwindAppStore = "fake.asc.northwind"
        static let personalAppStore = "fake.asc.personal"
        static let northwindFirebase = "fake.firebase.northwind"
        static let northwindGooglePlay = "fake.play.northwind"
        static let northwindGitHub = "fake.github.northwind"
        static let northwindGitLab = "fake.gitlab.northwind"
        static let northwindAzureDevOps = "fake.azuredevops.northwind"

        static func codeHost(_ host: CodeHostKind) -> String {
            switch host {
            case .github:      return northwindGitHub
            case .gitlab:      return northwindGitLab
            case .azureDevOps: return northwindAzureDevOps
            }
        }
    }

    /// - Parameters:
    ///   - includesGooglePlay: `false` while `googlePlayAccounts` is OFF: the
    ///     fake session then has no Google Play account (App Store screenshots
    ///     without Google Play).
    ///   - appleIdSession: the personal App Store Connect account was added
    ///     with email and password (`-StackFakeAppleIdSession YES`).
    ///   - codeHosts: the code hosts whose flag is ON (`githubAccounts`,
    ///     `gitlabAccounts`, `azureDevOpsAccounts`): one Northwind account each.
    static func accounts(clock: FakeClock, includesGooglePlay: Bool = true, appleIdSession: Bool = false,
                         codeHosts: Set<CodeHostKind> = []) -> [AccountModel] {
        let all = [
            AccountModel(id: AccountID.northwindAppStore, name: "Northwind Labs", providerType: .apple,
                         createdAt: clock.date(daysAgo: 420), role: .admin),
            AccountModel(id: AccountID.personalAppStore, name: personalAppStoreName, providerType: .apple,
                         createdAt: clock.date(daysAgo: 180), role: .appManager,
                         authMethod: appleIdSession ? .appleIdSignIn : .keyFile),
            AccountModel(id: AccountID.northwindFirebase, name: "Northwind Labs", providerType: .firebase,
                         createdAt: clock.date(daysAgo: 300), role: .admin),
            AccountModel(id: AccountID.northwindGooglePlay, name: "Northwind Labs", providerType: .googlePlay,
                         createdAt: clock.date(daysAgo: 90),
                         googlePlayDeveloperId: FakeGooglePlayCatalog.northwindDeveloperId)
        ]
        let stores = includesGooglePlay ? all : all.filter { $0.providerType != .googlePlay }
        let code = CodeHostKind.allCases.filter(codeHosts.contains).map { host in
            AccountModel(id: AccountID.codeHost(host), name: "Northwind Labs", providerType: host.providerType,
                         createdAt: clock.date(daysAgo: 30), authMethod: .accessToken)
        }
        return stores + code
    }

    static let personalAppStoreName = "Jordan Avery (Personal)"

    /// The seed marker: the version, plus whether Google Play was seeded and
    /// whether the personal account is an Apple ID session, so flipping
    /// `googlePlayAccounts` or `-StackFakeAppleIdSession` between launches
    /// re-seeds the fake store.
    static func seedMarker(includesGooglePlay: Bool, appleIdSession: Bool = false, codeHosts: Set<CodeHostKind> = []) -> String {
        let base = includesGooglePlay ? seedVersion : "\(seedVersion).noPlay"
        let session = appleIdSession ? "\(base).appleIdSession" : base
        let hosts = CodeHostKind.allCases.filter(codeHosts.contains).map(\.rawValue)
        return hosts.isEmpty ? session : "\(session).code-\(hosts.joined(separator: "-"))"
    }

    // MARK: - SwiftData

    /// Seeds the fake store unless it was already seeded with this version
    /// and the same Google Play choice. Runs synchronously at launch (before
    /// any screen reads the store).
    @MainActor
    static func seedIfNeeded(container: ModelContainer, clock: FakeClock, includesGooglePlay: Bool, appleIdSession: Bool = false,
                             codeHosts: Set<CodeHostKind> = []) throws {
        let context = ModelContext(container)
        let existing = try context.fetch(FetchDescriptor<PersistedItem>())
        let marker = seedMarker(includesGooglePlay: includesGooglePlay, appleIdSession: appleIdSession, codeHosts: codeHosts)
        if existing.contains(where: { $0.typeName == markerTypeName && $0.identifier == marker }) { return }

        try context.delete(model: PersistedItem.self)
        let encoder = JSONEncoder()
        let seeded = accounts(clock: clock, includesGooglePlay: includesGooglePlay, appleIdSession: appleIdSession, codeHosts: codeHosts)
        for account in seeded {
            context.insert(PersistedItem(typeName: String(describing: AccountModel.self), identifier: account.id,
                                         payload: try encoder.encode(account)))
        }
        for cache in includesGooglePlay ? googlePlayTracksCaches(clock: clock) : [] {
            context.insert(PersistedItem(typeName: String(describing: GooglePlayTracksCache.self), identifier: cache.cacheKey,
                                         payload: try encoder.encode(cache)))
        }
        for cache in codeRepositoryCaches(clock: clock, codeHosts: codeHosts) {
            context.insert(PersistedItem(typeName: String(describing: CodeRepositoryListCache.self),
                                         identifier: CodeRepositoryListCache.storageId(accountId: cache.accountId),
                                         payload: try encoder.encode(cache)))
        }
        context.insert(PersistedItem(typeName: markerTypeName, identifier: marker, payload: Data()))
        try context.save()
        Log.print.notice("[FakeData] Seeded \(seeded.count) fake accounts (Google Play: \(includesGooglePlay))")
    }

    /// The demo project's id (`-StackFakeDataProject YES`), fixed so UI tests
    /// can open `stackconnect://project/<id>`.
    static let demoProjectId = UUID(uuidString: "5C0FFEE0-0000-4000-8000-00000000C0DE") ?? UUID()

    /// Seeds "Trailhead", linking the Northwind Trailhead App Store app,
    /// unless it is already stored (the user may have edited it).
    @MainActor
    static func seedDemoProject(container: ModelContainer, clock: FakeClock) throws {
        let context = ModelContext(container)
        let typeName = String(describing: ProjectModel.self)
        let identifier = ProjectModel.storageId(for: demoProjectId)
        let items = try context.fetch(FetchDescriptor<PersistedItem>())
        guard !items.contains(where: { $0.typeName == typeName && $0.identifier == identifier }) else { return }
        let links: [LinkedItemRef] = [
            .appStoreApp(accountId: AccountID.northwindAppStore, appId: FakeAppStoreConnectCatalog.trailhead.id)
        ]
        let project = ProjectModel(
            id: demoProjectId,
            name: "Trailhead",
            colorKey: .green,
            links: links.map { ProjectLink(item: $0) },
            dashboard: ProjectDashboardDefaults.configurations(for: links),
            createdAt: clock.date(daysAgo: 7)
        )
        context.insert(PersistedItem(typeName: typeName, identifier: identifier, payload: try JSONEncoder().encode(project)))
        try context.save()
        Log.print.notice("[FakeData] Seeded the demo project")
    }

    // MARK: - Today

    /// The caches Today reads that only a screen fills (flag `today`): the
    /// TestFlight, Downloads and Remote Config project widget caches, as if
    /// those widgets had just loaded. Written at every launch, relative to
    /// the clock, so Today always has a fresh build, downloads and a
    /// Remote Config publish to show (plan `today.md` §12).
    @MainActor
    static func seedTodayCaches(container: ModelContainer, clock: FakeClock, codeHosts: Set<CodeHostKind> = []) throws {
        try seedCodeHostTodaySnapshots(container: container, clock: clock, codeHosts: codeHosts)
        let context = ModelContext(container)
        let typeName = String(describing: ProjectWidgetCacheEntry.self)
        let existing = try context.fetch(FetchDescriptor<PersistedItem>()).filter { $0.typeName == typeName }
        let encoder = JSONEncoder()
        for entry in try todayCacheEntries(clock: clock) {
            let identifier = ProjectWidgetCacheEntry.storageId(key: entry.key)
            let payload = try encoder.encode(entry)
            if let item = existing.first(where: { $0.identifier == identifier }) {
                item.payload = payload
            } else {
                context.insert(PersistedItem(typeName: typeName, identifier: identifier, payload: payload))
            }
        }
        try context.save()
        Log.print.notice("[FakeData] Seeded the Today caches")
    }

    /// Today's deliveries (`FakeDeliveryCatalog`): with `includesWhiteLabel`
    /// the white label's project (unless already stored: the user may have
    /// edited it) and Amperia QA's TestFlight widget cache; with
    /// `includesGooglePlay` when Trailhead for Android's versionCodes were
    /// first seen. Written at every launch, relative to the clock.
    @MainActor
    static func seedDeliveries(container: ModelContainer, clock: FakeClock, includesWhiteLabel: Bool, includesGooglePlay: Bool) throws {
        guard includesWhiteLabel || includesGooglePlay else { return }
        let context = ModelContext(container)
        let items = try context.fetch(FetchDescriptor<PersistedItem>())
        let encoder = JSONEncoder()
        func upsert<Value: Encodable>(_ value: Value, id: String) throws {
            let typeName = String(describing: Value.self)
            let payload = try encoder.encode(value)
            if let item = items.first(where: { $0.typeName == typeName && $0.identifier == id }) {
                item.payload = payload
            } else {
                context.insert(PersistedItem(typeName: typeName, identifier: id, payload: payload))
            }
        }
        if includesWhiteLabel {
            let project = FakeDeliveryCatalog.project(clock: clock)
            let projectId = ProjectModel.storageId(for: project.id)
            let projectType = String(describing: ProjectModel.self)
            if !items.contains(where: { $0.typeName == projectType && $0.identifier == projectId }) {
                context.insert(PersistedItem(typeName: projectType, identifier: projectId, payload: try encoder.encode(project)))
            }
            let testFlight = FakeDeliveryCatalog.testFlightSummary(clock: clock)
            let entry = ProjectWidgetCacheEntry(accountId: AccountID.northwindAppStore, key: testFlight.key,
                                                payload: try encoder.encode(testFlight.summary), fetchedAt: clock.now)
            try upsert(entry, id: ProjectWidgetCacheEntry.storageId(key: entry.key))
        }
        if includesGooglePlay {
            let seen = FakeDeliveryCatalog.trailheadVersionCodesSeen(clock: clock)
            try upsert(seen, id: seen.cacheKey)
        }
        try context.save()
        Log.print.notice("[FakeData] Seeded Today's deliveries (white label: \(includesWhiteLabel), Google Play: \(includesGooglePlay))")
    }

    /// Today's attention signals (`FakeTodaySignalsCatalog`): the project
    /// "Trailhead Release", unless already stored (the user may have edited
    /// it).
    @MainActor
    static func seedTodaySignals(container: ModelContainer, clock: FakeClock, includesGooglePlay: Bool, includesAzureDevOps: Bool) throws {
        let context = ModelContext(container)
        let typeName = String(describing: ProjectModel.self)
        let identifier = ProjectModel.storageId(for: FakeTodaySignalsCatalog.projectId)
        let items = try context.fetch(FetchDescriptor<PersistedItem>())
        guard !items.contains(where: { $0.typeName == typeName && $0.identifier == identifier }) else { return }
        let project = FakeTodaySignalsCatalog.project(clock: clock, includesGooglePlay: includesGooglePlay, includesAzureDevOps: includesAzureDevOps)
        context.insert(PersistedItem(typeName: typeName, identifier: identifier, payload: try JSONEncoder().encode(project)))
        try context.save()
        Log.print.notice("[FakeData] Seeded Today's signals project")
    }

    static func todayCacheEntries(clock: FakeClock) throws -> [ProjectWidgetCacheEntry] {
        let encoder = JSONEncoder()
        let account = AccountID.northwindAppStore
        let trailhead = FakeAppStoreConnectCatalog.trailhead
        let ledger = FakeAppStoreConnectCatalog.ledger
        func entry<Value: Encodable>(_ value: Value, key: String, accountId: String) throws -> ProjectWidgetCacheEntry {
            ProjectWidgetCacheEntry(accountId: accountId, key: key, payload: try encoder.encode(value), fetchedAt: clock.now)
        }
        // Keys as the widgets build them (`TestFlightWidget.cacheKey`, …).
        let readyBuild = TestFlightSummary(
            latestBuild: BuildModel(id: "build-today-trailhead", version: "4312", marketingVersion: "4.3.0",
                                    processingState: "VALID", uploadedDate: clock.date(hoursAgo: 0.4), platform: "IOS"),
            groupCount: 2, externalGroupCount: 1, testerCount: 24
        )
        let processingBuild = TestFlightSummary(
            latestBuild: BuildModel(id: "build-today-ledger", version: "2711", marketingVersion: "2.7.1",
                                    processingState: "PROCESSING", uploadedDate: clock.date(hoursAgo: 0.1), platform: "IOS"),
            groupCount: 1, externalGroupCount: 0, testerCount: 6
        )
        let remoteConfig = RemoteConfigSummary(versionNumber: "37", updateTime: clock.date(hoursAgo: 2),
                                               updatedBy: nil, parameterCount: 14, conditionCount: 3)
        return [
            try entry(readyBuild, key: "testflight.\(account).\(trailhead.id)", accountId: account),
            try entry(processingBuild, key: "testflight.\(account).\(ledger.id)", accountId: account),
            try entry(AppStoreDownloadsResult.units(1_284, processingDate: nil), key: "downloads.\(account).\(trailhead.id).week", accountId: account),
            try entry(AppStoreDownloadsResult.units(312, processingDate: nil), key: "downloads.\(account).\(ledger.id).week", accountId: account),
            try entry(remoteConfig, key: "remoteconfig.\(AccountID.northwindFirebase).\(FakeFirebaseCatalog.trailhead.projectId)",
                      accountId: AccountID.northwindFirebase)
        ]
    }

    /// Stores `developerId` verbatim (empty clears it) on the fake Play account,
    /// bypassing `GooglePlayDeveloperId.normalized` — `-StackFakePlayDeveloperId`.
    @MainActor
    static func setPlayDeveloperId(_ developerId: String, container: ModelContainer) throws {
        let context = ModelContext(container)
        let typeName = String(describing: AccountModel.self)
        let id = AccountID.northwindGooglePlay
        let items = try context.fetch(FetchDescriptor<PersistedItem>())
        guard let item = items.first(where: { $0.typeName == typeName && $0.identifier == id }) else { return }
        let account = try JSONDecoder().decode(AccountModel.self, from: item.payload)
        let updated = account.updating(googlePlayDeveloperId: .some(developerId.isEmpty ? nil : developerId))
        item.payload = try JSONEncoder().encode(updated)
        try context.save()
        Log.print.notice("[FakeData] Play developer ID forced to \"\(developerId, privacy: .public)\"")
    }

    /// The repository list of each seeded code host account, synced an hour
    /// ago with its row extras, as the account wizard leaves it: project
    /// suggestions and links read it before the account screen is opened.
    /// Today's code host data (phase 2), as `CodeHostAccountSync` stores it,
    /// for the code host accounts whose flag is ON: a run in progress, a
    /// failed run (its jobs and excerpt come from `FakeCodeHostProvider`),
    /// open pull requests asking the fake user to review, a tag first seen
    /// an hour ago, and (phase 3) pull request comments and events. Written at every launch, relative to the clock; the
    /// sync then refreshes them from the same catalog.
    @MainActor
    static func seedCodeHostTodaySnapshots(container: ModelContainer, clock: FakeClock, codeHosts: Set<CodeHostKind>) throws {
        guard !codeHosts.isEmpty else { return }
        let context = ModelContext(container)
        let items = try context.fetch(FetchDescriptor<PersistedItem>())
        let encoder = JSONEncoder()
        func upsert<Value: Encodable>(_ value: Value, id: String) throws {
            let typeName = String(describing: Value.self)
            let payload = try encoder.encode(value)
            if let item = items.first(where: { $0.typeName == typeName && $0.identifier == id }) {
                item.payload = payload
            } else {
                context.insert(PersistedItem(typeName: typeName, identifier: id, payload: payload))
            }
        }
        for (accountSnapshot, snapshots) in codeHostTodaySnapshots(clock: clock, codeHosts: codeHosts) {
            for snapshot in snapshots {
                try upsert(snapshot, id: snapshot.storageId)
            }
            try upsert(accountSnapshot, id: CodeHostAccountSnapshot.storageId(accountId: accountSnapshot.accountId))
        }
        try context.save()
        Log.print.notice("[FakeData] Seeded the code host Today snapshots")
    }

    static func codeHostTodaySnapshots(clock: FakeClock, codeHosts: Set<CodeHostKind>) -> [(CodeHostAccountSnapshot, [CodeHostRepositorySnapshot])] {
        CodeHostKind.allCases.filter(codeHosts.contains).map { host in
            let accountId = AccountID.codeHost(host)
            let entries = FakeCodeHostCatalog.repositories(for: host, clock: clock)
            let snapshots = entries.map { entry in
                var firstSeen = Dictionary(entry.tags.map { ($0.name, Date.distantPast) }, uniquingKeysWith: { first, _ in first })
                if firstSeen[FakeCodeHostCatalog.newTag] != nil {
                    firstSeen[FakeCodeHostCatalog.newTag] = clock.date(hoursAgo: 1)
                }
                // What the sync reads for the live runs: their stages (or jobs).
                let progress = Dictionary(entry.recentRuns.filter(\.isLive).compactMap { run -> (String, CodePipelineRunProgress)? in
                    guard let jobs = entry.jobs[run.id], !jobs.isEmpty else { return nil }
                    return (run.id, CodePipelineRunProgress(run: run, jobs: jobs, fetchedAt: clock.now))
                }, uniquingKeysWith: { first, _ in first })
                return CodeHostRepositorySnapshot(
                    accountId: accountId, repository: entry.repository, runs: entry.recentRuns,
                    pullRequests: entry.pullRequests, tags: entry.tags, tagsFirstSeenAt: firstSeen, fetchedAt: clock.now,
                    comments: entry.comments, commentsFetchedAt: clock.now,
                    events: entry.events, eventsFetchedAt: clock.now,
                    runProgress: progress.isEmpty ? nil : progress
                )
            }
            let account = CodeHostAccountSnapshot(
                accountId: accountId, user: FakeCodeHostProvider.user(for: host), userFetchedAt: clock.now,
                watchedRepositoryIds: entries.map(\.repository.id), syncedAt: clock.now, rateLimitedUntil: nil
            )
            return (account, snapshots)
        }
    }

    static func codeRepositoryCaches(clock: FakeClock, codeHosts: Set<CodeHostKind>) -> [CodeRepositoryListCache] {
        CodeHostKind.allCases.filter(codeHosts.contains).map { host in
            let entries = FakeCodeHostCatalog.repositories(for: host, clock: clock)
            let fetchedAt = clock.date(hoursAgo: 1)
            let summaries = Dictionary(entries.map { entry in
                (entry.repository.id, CodeRepositorySummary(latestRun: entry.browsing.latestRun(on: entry.repository.defaultBranch),
                                                            openPullRequestCount: entry.pullRequests.count,
                                                            loadedAt: fetchedAt))
            }, uniquingKeysWith: { first, _ in first })
            return CodeRepositoryListCache(accountId: AccountID.codeHost(host), repositories: entries.map(\.repository),
                                           summaries: summaries, fetchedAt: fetchedAt)
        }
    }

    /// The tracks of every fake Play app, read "yesterday".
    static func googlePlayTracksCaches(clock: FakeClock) -> [GooglePlayTracksCache] {
        FakeGooglePlayCatalog.apps.map { app in
            GooglePlayTracksCache(
                accountId: AccountID.northwindGooglePlay,
                packageName: app.packageName,
                tracks: app.tracks.map(GooglePlayAccountConnection.mapTrack),
                fetchedAt: clock.date(daysAgo: 1)
            )
        }
    }

    // MARK: - Credentials

    /// Writes every fake account's credentials into `keys`, under the same
    /// `credentials.{accountId}` keys the real Keychain uses.
    ///
    /// With `appleIdSession`, the personal App Store Connect account gets an
    /// Apple ID session reference instead of an API key. Its "Apple ID" is the
    /// team's issuer ID: the fake core resolves a session account's team by
    /// that ID (`FakeCoreProviderFactory.connectWithAppleSession`), so the
    /// account shows the personal team's apps.
    /// Code host accounts get a placeholder token, only for `codeHosts` (the
    /// hosts whose flag is ON, like their accounts).
    static func writeCredentials(into keys: KeyStorable, appleIdSession: Bool = false, codeHosts: Set<CodeHostKind> = []) {
        keys.setObject(
            AppleCredentials(issuerID: FakeAppStoreConnectCatalog.northwindIssuerId, privateKeyID: "NWL4B5K3Y7",
                             privateKey: placeholderPEM(label: "Northwind Labs App Store Connect")),
            forKey: "credentials.\(AccountID.northwindAppStore)"
        )
        keys.setObject(
            appleIdSession
                ? AppleCredentials(webSession: AppleWebSessionReference(appleId: FakeAppStoreConnectCatalog.personalIssuerId,
                                                                        teamId: 1, teamName: personalAppStoreName))
                : AppleCredentials(issuerID: FakeAppStoreConnectCatalog.personalIssuerId, privateKeyID: "JAV8R2T6Q4",
                                   privateKey: placeholderPEM(label: "Jordan Avery App Store Connect")),
            forKey: "credentials.\(AccountID.personalAppStore)"
        )
        keys.setObject(
            GooglePlayCredentials(serviceAccountJSON: serviceAccountJSON(
                projectId: FakeGooglePlayCatalog.northwindProjectId,
                clientEmail: FakeGooglePlayCatalog.northwindClientEmail,
                privateKey: placeholderPEM(label: "Northwind Labs Google Play")
            )),
            forKey: "credentials.\(AccountID.northwindGooglePlay)"
        )
        // Code hosts: a placeholder token (the fake providers never send it).
        for host in CodeHostKind.allCases where codeHosts.contains(host) {
            CodeHostCredentials(
                host: host,
                token: FakeCodeHostCatalog.placeholderToken,
                instanceURL: host == .gitlab ? FakeCodeHostCatalog.gitLabInstance : nil,
                organization: host == .azureDevOps ? FakeCodeHostCatalog.azureOrganization : nil
            ).save(accountId: AccountID.codeHost(host), keychain: keys)
        }
        // `FirebaseConfiguration` parses the RSA key eagerly, so Firebase gets a
        // throwaway key generated on device (never sent anywhere).
        if let firebaseKey = generatedRSAPrivateKeyPEM() {
            keys.setObject(
                FirebaseCredentials(serviceAccountJSON: serviceAccountJSON(
                    projectId: FakeFirebaseCatalog.trailhead.projectId,
                    clientEmail: FakeFirebaseCatalog.northwindClientEmail,
                    privateKey: firebaseKey
                )),
                forKey: "credentials.\(AccountID.northwindFirebase)"
            )
        } else {
            Log.print.error("[FakeData] Could not generate the Firebase demo key; the Firebase account will show no projects")
        }
    }

    static func serviceAccountJSON(projectId: String, clientEmail: String, privateKey: String) -> String {
        let object: [String: String] = [
            "type": "service_account",
            "project_id": projectId,
            "private_key_id": "fake0\(abs(FakeAppStoreConnectCatalog.hash(clientEmail)) % 1_000_000_000)",
            "private_key": privateKey,
            "client_email": clientEmail,
            "client_id": String(abs(FakeAppStoreConnectCatalog.hash(projectId)) % 1_000_000_000_000),
            "auth_uri": "https://oauth.fakedata.example/auth",
            "token_uri": "https://oauth.fakedata.example/token",
            "auth_provider_x509_cert_url": "https://oauth.fakedata.example/certs",
            "client_x509_cert_url": "https://oauth.fakedata.example/certs/\(clientEmail)"
        ]
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    /// Looks like a PEM, is not a key: the fake core providers never parse it.
    private static func placeholderPEM(label: String) -> String {
        let body = Data("FAKE DATA MODE - \(label) - NOT A REAL KEY".utf8).base64EncodedString()
        return "-----BEGIN PRIVATE KEY-----\n\(body)\n-----END PRIVATE KEY-----"
    }

    /// A fresh 2048-bit RSA key in PKCS#1 PEM.
    private static func generatedRSAPrivateKeyPEM() -> String? {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecAttrIsPermanent as String: false
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error),
              let der = SecKeyCopyExternalRepresentation(key, &error) as Data? else {
            return nil
        }
        let base64 = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        return "-----BEGIN RSA PRIVATE KEY-----\n\(base64)\n-----END RSA PRIVATE KEY-----"
    }
}
#endif
