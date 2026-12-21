import XCTest
@testable import StackConnect

final class BackupPayloadTests: XCTestCase {

    private let createdAt = Date(timeIntervalSince1970: 1_797_000_000.25)

    // MARK: - Fixtures (fictional values only)

    private func makeFullPayload() -> BackupPayload {
        let northwind = AccountModel(
            id: "acc-northwind",
            name: "Northwind",
            providerType: .apple,
            createdAt: Date(timeIntervalSince1970: 1_790_000_000.5),
            rules: .allPermissions,
            role: .developer,
            expirationDate: Date(timeIntervalSince1970: 1_800_000_000),
            appsBundles: ["com.northwind.app"]
        )
        let contosoPlay = AccountModel(
            id: "acc-contoso-play",
            name: "Contoso Play",
            providerType: .googlePlay,
            createdAt: Date(timeIntervalSince1970: 1_790_000_100),
            googlePlayDeveloperId: "1234567890",
            authMethod: .googleSignIn
        )
        let appItem = StackProjectItem.appStoreApp(accountId: "acc-northwind", appId: "100")
        let groupId = UUID()
        let projectId = UUID()
        let photoProjectId = UUID()
        let project = StackProject(
            id: projectId, name: "Northwind Mobile", items: [appItem], createdAt: createdAt, sortIndex: 0,
            favoriteItems: [appItem], color: .green, description: "Field app", groupId: groupId, icon: .app(appItem)
        )
        let photoProject = StackProject(id: photoProjectId, name: "Contoso", createdAt: createdAt, sortIndex: 1, icon: .photo(fileName: "x.jpg"))

        return BackupPayload(
            createdAt: createdAt,
            appVersion: "3.1.0",
            passwordProtected: true,
            sections: BackupSections(
                accounts: [
                    BackupAccountDTO(
                        account: BackupAccountModelDTO(northwind),
                        credentials: ["issuerID": "issuer-northwind", "privateKeyID": "KEY123", "privateKey": "-----BEGIN PRIVATE KEY-----\nfake\n-----END PRIVATE KEY-----"],
                        needsSignIn: false
                    ),
                    BackupAccountDTO(account: BackupAccountModelDTO(contosoPlay), credentials: nil, needsSignIn: true)
                ],
                projects: BackupProjectsDTO(
                    groups: [BackupProjectGroupDTO(StackProjectGroup(id: groupId, name: "Clients", createdAt: createdAt, sortIndex: 0))],
                    projects: [
                        BackupProjectDTO(project, icon: .app(appItem)),
                        BackupProjectDTO(photoProject, icon: .photo)
                    ],
                    icons: [photoProjectId.uuidString: BackupProjectPhotoDTO(type: .jpeg, data: Data([0xFF, 0xD8, 0xFF, 0x00, 0x42]))]
                ),
                home: BackupHomeDTO(
                    nowLayout: NowWidgetLayout(widgets: [
                        NowWidgetConfiguration(kind: .live),
                        NowWidgetConfiguration(kind: .projectSpotlight, target: .project(id: projectId))
                    ]),
                    widgetConfigurations: [HomeWidgetConfiguration(kind: .inReview)],
                    collapsedAccountGroupIds: ["stores"]
                ),
                annotations: BackupAnnotationsDTO(
                    records: [BackupRecordAnnotationDTO(RecordAnnotation(
                        storageKey: "stores.app", recordId: "100", accountId: "acc-northwind", isFavorite: true,
                        sortIndex: 2, menuOrder: ["reviews"], updatedAt: createdAt
                    ))],
                    appFlags: [BackupAppFlagsDTO(store: .appStore, accountId: "acc-northwind", appId: "100", isFavorite: true, isArchived: false)],
                    firebaseMenuOrders: [BackupFirebaseMenuOrderDTO(projectId: "contoso-prod", orderedItems: ["apps", "messaging"])],
                    analyticsReports: [BackupAnalyticsReportsDTO(appId: "100", favorites: ["sales"], hidden: ["crashes"])]
                ),
                push: BackupPushDTO(
                    alertCategories: ["star": true, "release": false],
                    googlePlayReleaseAlerts: [BackupGooglePlayReleaseAlertsDTO(accountId: "acc-contoso-play", isOn: false)],
                    watchedRepositories: [BackupWatchedRepositoryDTO(CIPushSubscription(
                        accountId: "acc-gh", host: .github, repositoryId: "github:northwind/app", repositoryName: "northwind/app",
                        scope: .all, hookId: "hook-1", hookURL: "https://relay.invalid/hook", enabledAt: createdAt
                    ))],
                    appStoreApps: [BackupPushAppDTO(accountId: "acc-nw", appId: "100")],
                    appStoreRevenueApps: [BackupPushAppDTO(accountId: "acc-nw", appId: "100")],
                    googlePlayRevenue: [BackupGooglePlayRevenueDTO(accountId: "acc-contoso-play",
                                                                   apps: [.init(packageName: "com.contoso.app", name: "Contoso")],
                                                                   categories: ["renewal": true])]
                ),
                codeRepositories: [BackupCodeRepositoryDTO(accountId: "acc-gh", repositoryId: "github:northwind/app", isFavorite: true, isArchived: false, sortIndex: nil)],
                authenticator: [BackupAuthenticatorAccountDTO(AuthenticatorAccount(
                    issuer: "Contoso", accountName: "dev@contoso.example", secret: Data([1, 2, 3, 4]), createdAt: createdAt
                ))],
                preferences: BackupPreferencesDTO(
                    preReviewChecklistEnabled: false, analyticsEnabled: true, appLockEnabled: true, appLockInterval: 300,
                    authenticatorHideCodes: true, authenticatorGroupByLinkedAccount: false, networkAuditRetentionDays: 30,
                    networkAuditFullBodies: false, onboardingProfile: "developer",
                    replyTemplates: [BackupReplyTemplateDTO(ReplyTemplateModel(
                        id: "tpl-1", accountId: "acc-northwind", title: "Thanks", body: "Thank you!", createdAt: createdAt, updatedAt: createdAt
                    ))]
                )
            )
        )
    }

    private func jsonObject(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Round trips

    func testTheFullPayloadRoundTrips() throws {
        let payload = makeFullPayload()

        let decoded = try BackupPayload.decode(from: payload.encoded())

        XCTAssertEqual(decoded, payload)
        XCTAssertEqual(decoded.createdAt, createdAt, "fractional seconds survive")
        XCTAssertEqual(decoded.includedSections, BackupSection.allCases)
    }

    func testTheHeaderIsWrittenAsThePlanDescribes() throws {
        let object = try jsonObject(makeFullPayload().encoded())

        XCTAssertEqual(object["kind"] as? String, "stackconnect.backup")
        XCTAssertEqual(object["schemaVersion"] as? Int, 1)
        XCTAssertEqual(object["appVersion"] as? String, "3.1.0")
        XCTAssertEqual(object["passwordProtected"] as? Bool, true)
        XCTAssertNotNil(object["createdAt"] as? String)
        let sections = try XCTUnwrap(object["sections"] as? [String: Any])
        XCTAssertEqual(Set(sections.keys), Set(BackupSection.allCases.map(\.rawValue)))
    }

    func testEveryProjectIconKindRoundTrips() throws {
        let item = StackProjectItem.googlePlayApp(accountId: "acc-1", packageName: "com.contoso.app")
        for icon in [BackupProjectIconDTO.initials, .symbol("bolt.fill"), .photo, .app(item)] {
            let data = try BackupCoding.makeEncoder().encode(icon)
            XCTAssertEqual(try BackupCoding.makeDecoder().decode(BackupProjectIconDTO.self, from: data), icon)
        }
        XCTAssertEqual(BackupProjectIconDTO.initials.nonPhotoIcon, .initials)
        XCTAssertEqual(BackupProjectIconDTO.symbol("bolt.fill").nonPhotoIcon, .symbol("bolt.fill"))
        XCTAssertEqual(BackupProjectIconDTO.app(item).nonPhotoIcon, .app(item))
        XCTAssertNil(BackupProjectIconDTO.photo.nonPhotoIcon, "a photo needs its new file name first")
    }

    func testPhotoBytesAreBase64InTheJSON() throws {
        let object = try jsonObject(makeFullPayload().encoded())
        let sections = try XCTUnwrap(object["sections"] as? [String: Any])
        let projects = try XCTUnwrap(sections["projects"] as? [String: Any])
        let icons = try XCTUnwrap(projects["icons"] as? [String: [String: Any]])
        let photo = try XCTUnwrap(icons.values.first)
        XCTAssertEqual(photo["type"] as? String, "jpeg")
        XCTAssertEqual(photo["data"] as? String, Data([0xFF, 0xD8, 0xFF, 0x00, 0x42]).base64EncodedString())
    }

    func testImageTypeIsDetectedFromTheSignature() {
        XCTAssertEqual(BackupProjectPhotoDTO.ImageType.detect(Data([0x89, 0x50, 0x4E, 0x47, 0x0D])), .png)
        XCTAssertEqual(BackupProjectPhotoDTO.ImageType.detect(Data([0xFF, 0xD8, 0xFF])), .jpeg)
    }

    // MARK: - Push

    func testAnEarlierPushSectionStillDecodes() throws {
        let json = #"""
        {"kind":"stackconnect.backup","schemaVersion":1,"createdAt":"2026-12-10T10:00:00Z","appVersion":"3.1.0",
         "passwordProtected":false,"sections":{"push":{"alertCategories":{"star":true},"googlePlayReleaseAlerts":[],
         "watchedRepositories":[],"azureProjectIds":["0f1e2d3c-0000-4000-8000-000000000001"]}}}
        """#

        let push = try XCTUnwrap(BackupPayload.decode(from: Data(json.utf8)).sections.push)

        XCTAssertEqual(push.alertCategories, ["star": true])
        XCTAssertTrue(push.appStoreApps.isEmpty)
        XCTAssertTrue(push.appStoreRevenueApps.isEmpty)
        XCTAssertTrue(push.googlePlayRevenue.isEmpty)
    }

    func testAnUnreadableStoreHookIsDroppedNotTheSection() throws {
        let json = #"""
        {"kind":"stackconnect.backup","schemaVersion":1,"createdAt":"2026-12-10T10:00:00Z","appVersion":"3.1.0",
         "passwordProtected":false,"sections":{"push":{"appStoreApps":[{"accountId":"a","appId":"1"},{"accountId":"b"}]}}}
        """#

        let push = try XCTUnwrap(BackupPayload.decode(from: Data(json.utf8)).sections.push)

        XCTAssertEqual(push.appStoreApps, [BackupPushAppDTO(accountId: "a", appId: "1")])
    }

    func testAPendingPushStoredByAnEarlierBuildStillDecodes() throws {
        let json = #"{"alertCategories":{"star":false},"watchedRepositories":[]}"#
        let pending = try JSONDecoder().decode(BackupPendingPush.self, from: Data(json.utf8))
        XCTAssertEqual(pending.alertCategories, ["star": false])
        XCTAssertTrue(pending.appStoreApps.isEmpty)
        XCTAssertFalse(pending.isEmpty)
    }

    // MARK: - Profile

    func testTheProfileRoundTripsAtTheTopOfThePayload() throws {
        let payload = BackupPayload(createdAt: Date(timeIntervalSince1970: 1_797_000_000), appVersion: "3.1.0",
                                    passwordProtected: false, sections: BackupSections(), profile: "developer")

        let decoded = try BackupPayload.decode(from: payload.encoded())

        XCTAssertEqual(decoded.profile, "developer")
        XCTAssertEqual(decoded.onboardingProfile, .developer)
    }

    func testAnEarlierFileKeepsItsProfileInsideThePreferences() throws {
        let json = #"""
        {"kind":"stackconnect.backup","schemaVersion":1,"createdAt":"2026-12-10T10:00:00Z","appVersion":"3.1.0",
         "passwordProtected":false,"sections":{"preferences":{"onboardingProfile":"marketing","replyTemplates":[]}}}
        """#

        let decoded = try BackupPayload.decode(from: Data(json.utf8))

        XCTAssertNil(decoded.profile)
        XCTAssertEqual(decoded.onboardingProfile, .marketing, "read from the old place")
    }

    func testAnUnknownProfileIsIgnoredWhenRead() throws {
        let payload = BackupPayload(createdAt: Date(timeIntervalSince1970: 1_797_000_000), appVersion: "3.1.0",
                                    passwordProtected: false, sections: BackupSections(), profile: "astronaut")
        XCTAssertNil(try BackupPayload.decode(from: payload.encoded()).onboardingProfile)
    }

    // MARK: - Forward compatibility

    func testUnknownSectionsAndFieldsAreIgnored() throws {
        let payload = makeFullPayload()
        var object = try jsonObject(payload.encoded())
        var sections = try XCTUnwrap(object["sections"] as? [String: Any])
        sections["calendars"] = [["id": "future"]]
        object["sections"] = sections
        object["deviceHint"] = "ignored"

        let decoded = try BackupPayload.decode(from: JSONSerialization.data(withJSONObject: object))

        XCTAssertEqual(decoded, payload)
    }

    func testAMissingSectionMeansNotExported() throws {
        let payload = BackupPayload(createdAt: createdAt, appVersion: "3.1.0", passwordProtected: false,
                                    sections: BackupSections(preferences: BackupPreferencesDTO(analyticsEnabled: false)))

        let decoded = try BackupPayload.decode(from: payload.encoded())

        XCTAssertEqual(decoded.includedSections, [.preferences])
        XCTAssertNil(decoded.sections.accounts)
        XCTAssertFalse(decoded.passwordProtected)
    }

    func testAnAccountOfAnUnknownProviderIsDroppedNotTheFile() throws {
        var object = try jsonObject(makeFullPayload().encoded())
        var sections = try XCTUnwrap(object["sections"] as? [String: Any])
        var accounts = try XCTUnwrap(sections["accounts"] as? [[String: Any]])
        var future = accounts[0]
        var model = try XCTUnwrap(future["account"] as? [String: Any])
        model["providerType"] = "futureStore"
        model["id"] = "acc-future"
        future["account"] = model
        accounts.append(future)
        sections["accounts"] = accounts
        object["sections"] = sections

        let decoded = try BackupPayload.decode(from: JSONSerialization.data(withJSONObject: object))

        XCTAssertEqual(decoded.sections.accounts?.map(\.account.id), ["acc-northwind", "acc-contoso-play"])
    }

    func testUnknownAccountRoleOriginAndMethodFallBackToDefaults() throws {
        var object = try jsonObject(makeFullPayload().encoded())
        var sections = try XCTUnwrap(object["sections"] as? [String: Any])
        var accounts = try XCTUnwrap(sections["accounts"] as? [[String: Any]])
        var model = try XCTUnwrap(accounts[0]["account"] as? [String: Any])
        model["role"] = "futureRole"
        model["origin"] = "futureOrigin"
        model["authMethod"] = "passkey"
        accounts[0]["account"] = model
        sections["accounts"] = accounts
        object["sections"] = sections

        let decoded = try BackupPayload.decode(from: JSONSerialization.data(withJSONObject: object))
        let account = try XCTUnwrap(decoded.sections.accounts?.first?.account)

        XCTAssertEqual(account.role, .unspecified)
        XCTAssertEqual(account.origin, .created)
        XCTAssertEqual(account.authMethod, .keyFile)
    }

    // MARK: - Header checks

    func testANewerSchemaVersionIsDetected() throws {
        var object = try jsonObject(makeFullPayload().encoded())
        object["schemaVersion"] = 2

        XCTAssertThrowsError(try BackupPayload.decode(from: JSONSerialization.data(withJSONObject: object))) { error in
            XCTAssertEqual(error as? BackupPayloadError, .newerSchemaVersion(2))
        }
    }

    func testAnAccountExportIsNotABackup() throws {
        let scexport: [String: Any] = ["name": "Northwind", "providerType": "apple", "credentials": ["privateKey": "x"]]

        XCTAssertThrowsError(try BackupPayload.decode(from: JSONSerialization.data(withJSONObject: scexport))) { error in
            XCTAssertEqual(error as? BackupPayloadError, .notABackup(isAccountExport: true))
        }
    }

    func testOtherJSONAndGarbageAreRejected() throws {
        XCTAssertThrowsError(try BackupPayload.decode(from: JSONSerialization.data(withJSONObject: ["hello": "world"]))) { error in
            XCTAssertEqual(error as? BackupPayloadError, .notABackup(isAccountExport: false))
        }
        XCTAssertThrowsError(try BackupPayload.decode(from: Data("not json".utf8))) { error in
            XCTAssertEqual(error as? BackupPayloadError, .invalid)
        }
        XCTAssertThrowsError(try BackupPayload.decode(from: JSONSerialization.data(withJSONObject: ["kind": "stackconnect.backup"]))) { error in
            XCTAssertEqual(error as? BackupPayloadError, .invalid)
        }
    }

    // MARK: - Through the container

    func testAPayloadRoundTripsThroughTheContainerWithAnEmptyPassword() throws {
        let payload = makeFullPayload()
        let json = String(decoding: try payload.encoded(), as: UTF8.self)

        let encrypted = try AccountCrypto.encrypt(json: json, password: "")
        let decrypted = try AccountCrypto.decrypt(data: encrypted, password: "", logsPayload: false)

        XCTAssertEqual(try BackupPayload.decode(from: Data(decrypted.utf8)), payload)
    }

    // MARK: - File type and flag

    func testTheFileNameHoldsTheDateOnly() {
        let date = Date(timeIntervalSince1970: 1_797_000_000) // 2026-12-11 14:40 UTC
        XCTAssertEqual(BackupFileType.fileName(for: date, timeZone: TimeZone(identifier: "UTC")!), "StackConnect-2026-12-11.scbackup")
        XCTAssertEqual(BackupFileType.fileName(for: date, timeZone: TimeZone(identifier: "Pacific/Kiritimati")!), "StackConnect-2026-12-12.scbackup",
                       "the user's local day")
        XCTAssertTrue(BackupFileType.isBackup(URL(fileURLWithPath: "/tmp/StackConnect-2026-12-12.SCBACKUP")))
        XCTAssertFalse(BackupFileType.isBackup(URL(fileURLWithPath: "/tmp/export-1.scexport")))
        XCTAssertEqual(BackupFileType.utType.identifier, "zeroSixteen.stackconnect.backup")
        XCTAssertTrue(BackupFileType.utType.conforms(to: .data))
    }

    /// Regression (2026-12-21): the Authenticator is now exported by default.
    func testTheExportDefaultsIncludeTheAuthenticator() {
        XCTAssertTrue(BackupSection.defaultExportSelection.contains(.authenticator))
        XCTAssertEqual(BackupSection.defaultExportSelection, Set(BackupSection.allCases))
    }

    func testTheFlagIsARemoteRevealOffByDefault() {
        XCTAssertFalse(FeatureFlag.fullBackup.defaultValue)
        XCTAssertEqual(FeatureFlag.fullBackup.rawValue, "featureFlag.fullBackup")
        XCTAssertEqual(FeatureFlag.fullBackup.remoteConfigKey, "full_backup_enabled")
        XCTAssertFalse(FeatureFlags.testing([:]).isEnabled(.fullBackup))
        XCTAssertTrue(FeatureFlags.testing([.fullBackup: true]).isEnabled(.fullBackup))
    }
}
