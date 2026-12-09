import XCTest
@testable import StackConnect

final class ProjectSuggestionEngineTests: XCTestCase {

    // MARK: - Fixtures

    private func ascApp(_ id: String, _ name: String, bundleId: String, account: String = "asc") -> AppModel {
        AppModel(id: id, name: name, bundleId: bundleId, accountId: account)
    }

    private func playApp(_ packageName: String, _ title: String?, account: String = "play") -> ProjectSuggestionInventory.GooglePlayApp {
        ProjectSuggestionInventory.GooglePlayApp(
            accountId: account,
            app: GooglePlayAppItem(id: packageName, packageName: packageName, title: title, isManuallyAdded: false)
        )
    }

    private func firebaseProject(_ projectId: String, _ name: String, identifiers: [String], account: String = "fb") -> FirebaseCatalogProject {
        FirebaseCatalogProject(
            accountId: account,
            projectId: projectId,
            displayName: name,
            apps: identifiers.enumerated().map { index, identifier in
                FirebaseCatalogApp(appId: "1:\(projectId):\(index)", displayName: identifier, identifier: identifier)
            }
        )
    }

    private func reasons(_ links: [SuggestedLink]) -> [LinkedItemRef: ProjectSuggestionReason] {
        Dictionary(links.map { ($0.item, $0.reason) }, uniquingKeysWith: { first, _ in first })
    }

    private func preselected(_ links: [SuggestedLink]) -> Set<LinkedItemRef> {
        Set(links.filter(\.isPreselected).map(\.item))
    }

    // MARK: - Normalization

    func testIdentifiersAreTrimmedAndLowercased() {
        XCTAssertEqual(ProjectSuggestionEngine.normalizedIdentifier("  Com.Acme.App \n"), "com.acme.app")
    }

    func testVariantSuffixesStripToTheBase() {
        XCTAssertEqual(ProjectSuggestionEngine.baseIdentifier("com.acme.app.hml"), "com.acme.app")
        XCTAssertEqual(ProjectSuggestionEngine.baseIdentifier("com.acme.app.HOMOLOG"), "com.acme.app")
        XCTAssertEqual(ProjectSuggestionEngine.baseIdentifier("com.acme.app.dev.debug"), "com.acme.app", "Stacked suffixes")
        XCTAssertEqual(ProjectSuggestionEngine.baseIdentifier("com.acme.app.wear"), "com.acme.app.wear", "Not a variant suffix")
        XCTAssertEqual(ProjectSuggestionEngine.baseIdentifier("com.test"), "com.test", "At least two components stay")
    }

    func testNameSimilarity() {
        XCTAssertTrue(ProjectSuggestionEngine.namesAreSimilar("Clínica Vida", "clinica vida"), "Case and accents")
        XCTAssertTrue(ProjectSuggestionEngine.namesAreSimilar("Trailhead", "Trailhead iOS"), "Contained at word boundaries")
        XCTAssertFalse(ProjectSuggestionEngine.namesAreSimilar("Vida", "Clínica Vidal"), "Not a whole word")
        XCTAssertFalse(ProjectSuggestionEngine.namesAreSimilar("Go", "Go Fast"), "Shorter than 4 characters")
        XCTAssertFalse(ProjectSuggestionEngine.namesAreSimilar("Clínica Vida", "Clínica Sorriso"))
        XCTAssertFalse(ProjectSuggestionEngine.namesAreSimilar("", "Anything"))
    }

    // MARK: - Wizard suggestions

    func testSameBundleIdAcrossStoresIsAnExactPreselectedMatch() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Acme", bundleId: "com.acme.app"), ascApp("2", "Other", bundleId: "com.other")]
        inventory.googlePlayApps = [playApp("COM.ACME.APP ", "Acme for Android")]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "1"), in: inventory)

        XCTAssertEqual(links.map(\.item), [
            .appStoreApp(accountId: "asc", appId: "1"),
            .googlePlayApp(accountId: "play", packageName: "COM.ACME.APP ")
        ])
        XCTAssertEqual(links.map(\.reason), [.origin, .samePackage])
        XCTAssertTrue(links.allSatisfy(\.isPreselected))
    }

    func testSameBundleIdInAnotherAppStoreAccountMatches() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [
            ascApp("1", "Acme", bundleId: "com.acme.app", account: "asc"),
            ascApp("9", "Acme", bundleId: "com.acme.app", account: "asc-client")
        ]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "1"), in: inventory)

        XCTAssertEqual(reasons(links)[.appStoreApp(accountId: "asc-client", appId: "9")], .samePackage)
    }

    func testFirebaseProjectRegisteringTheBundleIdMatchesAndBringsItsOtherApps() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Acme", bundleId: "com.acme.ios")]
        inventory.googlePlayApps = [playApp("com.acme.android", "Acme")]
        inventory.firebaseProjects = [
            firebaseProject("acme-prod", "Acme Production", identifiers: ["com.acme.ios", "com.acme.android"]),
            firebaseProject("unrelated", "Unrelated", identifiers: ["com.unrelated"])
        ]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "1"), in: inventory)
        let byItem = reasons(links)

        XCTAssertEqual(byItem[.firebaseProject(accountId: "fb", projectId: "acme-prod")], .bundleRegisteredInFirebase)
        XCTAssertEqual(byItem[.googlePlayApp(accountId: "play", packageName: "com.acme.android")], .bundleRegisteredInFirebase,
                       "The Android app is registered in the same Firebase project")
        XCTAssertNil(byItem[.firebaseProject(accountId: "fb", projectId: "unrelated")])
        XCTAssertEqual(preselected(links).count, 3)
        XCTAssertEqual(links.map(\.item.service), [.appStore, .googlePlay, .firebase], "Origin, then by service")
    }

    func testVariantsAreGroupedButNotPreselected() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [
            ascApp("1", "Acme", bundleId: "com.acme.app"),
            ascApp("2", "Acme HML", bundleId: "com.acme.app.hml")
        ]
        inventory.googlePlayApps = [playApp("com.acme.app.staging", "Acme Staging")]
        // One Firebase project registers prod and homologation: the project
        // is exact, but it must not pull the homologation app in as exact.
        inventory.firebaseProjects = [firebaseProject("acme", "Acme", identifiers: ["com.acme.app", "com.acme.app.hml"])]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "1"), in: inventory)
        let byItem = reasons(links)

        XCTAssertEqual(byItem[.appStoreApp(accountId: "asc", appId: "2")], .variantOfSameApp)
        XCTAssertEqual(byItem[.googlePlayApp(accountId: "play", packageName: "com.acme.app.staging")], .variantOfSameApp)
        XCTAssertEqual(byItem[.firebaseProject(accountId: "fb", projectId: "acme")], .bundleRegisteredInFirebase)
        XCTAssertEqual(preselected(links), [
            .appStoreApp(accountId: "asc", appId: "1"),
            .firebaseProject(accountId: "fb", projectId: "acme")
        ])
        XCTAssertEqual(links.last?.reason, .variantOfSameApp, "Variants after the exact matches")
    }

    func testStartingFromAVariantPreselectsTheSameVariantOnly() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [
            ascApp("1", "Acme", bundleId: "com.acme.app"),
            ascApp("2", "Acme HML", bundleId: "com.acme.app.hml")
        ]
        inventory.googlePlayApps = [playApp("com.acme.app.hml", "Acme HML")]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "2"), in: inventory)

        XCTAssertEqual(preselected(links), [
            .appStoreApp(accountId: "asc", appId: "2"),
            .googlePlayApp(accountId: "play", packageName: "com.acme.app.hml")
        ])
        XCTAssertEqual(reasons(links)[.appStoreApp(accountId: "asc", appId: "1")], .variantOfSameApp)
    }

    func testNameOnlyMatchIsWeakAndNotPreselected() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Clínica Vida", bundleId: "br.com.agency.clinicavida")]
        inventory.googlePlayApps = [playApp("com.clinicavida.android", "Clinica Vida")]
        inventory.firebaseProjects = [firebaseProject("clinica-vida", "Clínica Vida App", identifiers: [])]
        inventory.repositories = [ProjectSuggestionInventory.Repository(accountId: "gh", host: .github, path: "agency/clinica-vida")]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "1"), in: inventory)

        XCTAssertEqual(links.count, 4)
        XCTAssertEqual(links.dropFirst().map(\.reason), [.repositoryName, .similarName, .similarName],
                       "The repository's name is the app's: its own reason, with the checked matches")
        XCTAssertEqual(preselected(links), [
            .appStoreApp(accountId: "asc", appId: "1"),
            .repository(accountId: "gh", host: .github, path: "agency/clinica-vida")
        ], "A repository named exactly like the app is checked; the other name matches aren't")
    }

    func testUnknownOriginHasNoSuggestions() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Acme", bundleId: "com.acme")]

        XCTAssertTrue(ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "missing"), in: inventory).isEmpty)
        XCTAssertTrue(ProjectSuggestionEngine.suggestions(startingFrom: .unknown(raw: Data()), in: inventory).isEmpty)
    }

    func testAnAppWithoutMatchesSuggestsItselfOnly() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Acme", bundleId: "com.acme"), ascApp("2", "Zeta", bundleId: "com.zeta")]

        let links = ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "asc", appId: "1"), in: inventory)

        XCTAssertEqual(links.map(\.reason), [.origin])
    }

    // MARK: - Unlinked groups

    func testWhiteLabelAppsWithDifferentBundleIdsStaySeparateGroups() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [
            ascApp("1", "Clínica Vida", bundleId: "br.agency.clinicavida"),
            ascApp("2", "Dental Plus", bundleId: "br.agency.dentalplus"),
            ascApp("3", "Pet Care", bundleId: "br.agency.petcare")
        ]
        inventory.googlePlayApps = [
            playApp("br.agency.clinicavida", "Clínica Vida"),
            playApp("br.agency.dentalplus", "Dental Plus")
        ]

        let groups = ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: [])

        XCTAssertEqual(groups.map(\.name), ["Clínica Vida", "Dental Plus"], "Pet Care has no match in another service")
        XCTAssertEqual(groups.map { $0.links.count }, [2, 2])
        XCTAssertEqual(groups[0].services, [.appStore, .googlePlay])
        XCTAssertEqual(groups[0].origin.item, .appStoreApp(accountId: "asc", appId: "1"), "Anchored on the App Store app")
    }

    func testWhiteLabelAppsWithMatchingNamesShareAGroup() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Clínica Vida", bundleId: "br.agency.app1")]
        inventory.googlePlayApps = [playApp("br.agency.app2", "Clinica Vida")]

        let groups = ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: [])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].links.last?.reason, .similarName)
        XCTAssertEqual(groups[0].preselectedItems, [.appStoreApp(accountId: "asc", appId: "1")])
    }

    func testItemsInAProjectAreLeftOutOfTheGroups() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Acme", bundleId: "com.acme"), ascApp("2", "Zeta", bundleId: "com.zeta")]
        inventory.googlePlayApps = [playApp("com.acme", "Acme"), playApp("com.zeta", "Zeta")]
        inventory.firebaseProjects = [firebaseProject("zeta", "Zeta", identifiers: ["com.zeta"])]
        let project = ProjectModel(name: "Acme", links: [
            ProjectLink(item: .appStoreApp(accountId: "asc", appId: "1")),
            ProjectLink(item: .firebaseApp(accountId: "fb", projectId: "zeta", appId: "x"))
        ])

        let groups = ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: [project])

        XCTAssertEqual(groups.map(\.name), ["Zeta"], "Acme's App Store app is linked: its Play app alone has no match")
        XCTAssertEqual(Set(groups[0].links.map(\.item)), [
            .appStoreApp(accountId: "asc", appId: "2"),
            .googlePlayApp(accountId: "play", packageName: "com.zeta")
        ], "A Firebase project with a linked app counts as linked")
    }

    func testAnItemBelongsToOneGroupAtMost() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [
            ascApp("1", "Acme", bundleId: "com.acme", account: "a"),
            ascApp("2", "Acme", bundleId: "com.acme", account: "b")
        ]
        inventory.googlePlayApps = [playApp("com.acme", "Acme")]

        let groups = ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: [])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].links.count, 3)
    }

    func testFirebaseOnlyMatchFormsAGroup() {
        var inventory = ProjectSuggestionInventory()
        inventory.appStoreApps = [ascApp("1", "Trailhead", bundleId: "com.northwind.trailhead")]
        inventory.firebaseProjects = [firebaseProject("trailhead-prod", "Trailhead", identifiers: ["com.northwind.trailhead"])]

        let groups = ProjectSuggestionEngine.unlinkedGroups(in: inventory, existingProjects: [])

        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].services, [.appStore, .firebase])
        XCTAssertEqual(groups[0].links.last?.reason, .bundleRegisteredInFirebase)
    }

    func testEmptyInputs() {
        XCTAssertTrue(ProjectSuggestionEngine.unlinkedGroups(in: .empty, existingProjects: []).isEmpty)
        XCTAssertTrue(ProjectSuggestionEngine.suggestions(startingFrom: .appStoreApp(accountId: "a", appId: "1"), in: .empty).isEmpty)
    }

    // MARK: - Inventory

    func testLiveFirebaseProjectsKeepTheKnownApps() {
        var inventory = ProjectSuggestionInventory()
        inventory.firebaseProjects = [
            firebaseProject("acme", "Acme", identifiers: ["com.acme"]),
            firebaseProject("gone", "Gone", identifiers: []),
            firebaseProject("other", "Other", identifiers: [], account: "fb2")
        ]

        inventory.setFirebaseProjects([
            FirebaseCatalogProject(accountId: "fb", projectId: "acme", displayName: "Acme"),
            FirebaseCatalogProject(accountId: "fb", projectId: "new", displayName: "New")
        ], accountId: "fb")

        XCTAssertEqual(inventory.firebaseProjects.map(\.projectId), ["other", "acme", "new"])
        XCTAssertEqual(inventory.firebaseProjects[1].apps.compactMap(\.identifier), ["com.acme"])
    }

    // MARK: - Link summary

    private func link(_ item: LinkedItemRef, _ title: String, reason: ProjectSuggestionReason = .samePackage) -> SuggestedLink {
        SuggestedLink(item: item, title: title, detail: nil, iconURL: nil, reason: reason, isPreselected: true)
    }

    /// Regression: the suggestions sheet read "Mosaic Notes · Mosaic Notes ·
    /// Mosaic Notes" for the same app on both stores and in Firebase.
    func testTheLinkSummaryShowsEachDistinctNameOnce() {
        let origin = link(.appStoreApp(accountId: "asc", appId: "1"), "Mosaic Notes", reason: .origin)
        let group = SuggestionGroup(origin: origin, links: [
            origin,
            link(.googlePlayApp(accountId: "play", packageName: "com.mosaic.notes"), "Mosaic Notes"),
            link(.firebaseProject(accountId: "fb", projectId: "mosaic"), "mosaic notes ")
        ])

        XCTAssertEqual(group.linkSummary, "Mosaic Notes")
    }

    func testTheLinkSummaryKeepsDifferentNamesInOrder() {
        let origin = link(.appStoreApp(accountId: "asc", appId: "1"), "Ledger Pocket", reason: .origin)
        let group = SuggestionGroup(origin: origin, links: [
            origin,
            link(.googlePlayApp(accountId: "play", packageName: "com.ledger"), "Ledger Pocket"),
            link(.firebaseProject(accountId: "fb", projectId: "ledger-pocket"), "ledger-pocket")
        ])

        XCTAssertEqual(group.linkSummary, "Ledger Pocket · ledger-pocket")
    }
}
