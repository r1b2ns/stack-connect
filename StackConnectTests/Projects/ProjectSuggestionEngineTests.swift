import XCTest
@testable import StackConnect

/// `ProjectSuggestionEngine` (plan `projects.md` §6): the same product found
/// across accounts by bundle ID / package name, then name; variants unchecked.
final class ProjectSuggestionEngineTests: XCTestCase {

    // MARK: Fixtures

    private let iosCheckout = ProjectSuggestionCandidate(
        item: .appStoreApp(accountId: "asc", appId: "1"), title: "Checkout", detail: "com.example.checkout",
        identifiers: ["com.example.checkout"])
    private let androidCheckout = ProjectSuggestionCandidate(
        item: .googlePlayApp(accountId: "play", packageName: "com.example.checkout"), title: "Checkout",
        detail: "com.example.checkout", identifiers: ["com.example.checkout"])
    private let firebaseCheckout = ProjectSuggestionCandidate(
        item: .firebaseProject(accountId: "fb", projectId: "checkout-prod"), title: "checkout-prod", detail: "checkout-prod",
        identifiers: ["com.example.checkout"])
    private let firebaseCheckoutHml = ProjectSuggestionCandidate(
        item: .firebaseProject(accountId: "fb", projectId: "checkout-hml"), title: "checkout-hml", detail: "checkout-hml",
        identifiers: ["com.example.checkout.hml"])
    private let repoCheckoutIOS = ProjectSuggestionCandidate(
        item: .repository(accountId: "gh", host: .github, path: "acme/checkout-ios"), title: "checkout-ios", detail: "acme/checkout-ios")
    private let iosLoyalty = ProjectSuggestionCandidate(
        item: .appStoreApp(accountId: "asc", appId: "2"), title: "Loyalty", detail: "com.example.loyalty",
        identifiers: ["com.example.loyalty"])
    private let androidLoyalty = ProjectSuggestionCandidate(
        item: .googlePlayApp(accountId: "play", packageName: "com.example.loyalty"), title: "Loyalty Club",
        detail: "com.example.loyalty", identifiers: ["com.example.loyalty"])
    private let repoUnrelated = ProjectSuggestionCandidate(
        item: .repository(accountId: "gh", host: .github, path: "acme/infra"), title: "infra", detail: "acme/infra")

    private var everything: [ProjectSuggestionCandidate] {
        [iosCheckout, androidCheckout, firebaseCheckout, firebaseCheckoutHml, repoCheckoutIOS, iosLoyalty, androidLoyalty, repoUnrelated]
    }

    private func suggestion(named name: String, in suggestions: [ProjectSuggestion]) throws -> ProjectSuggestion {
        try XCTUnwrap(suggestions.first { $0.name == name }, "No suggestion named \(name)")
    }

    // MARK: Matching

    func testSameBundleIdAndPackageAreOneProduct() throws {
        let suggestions = ProjectSuggestionEngine.suggestions(from: [iosCheckout, androidCheckout, repoUnrelated])

        XCTAssertEqual(suggestions.count, 1)
        let checkout = try suggestion(named: "Checkout", in: suggestions)
        XCTAssertEqual(checkout.reason(for: iosCheckout.item), .sameBundleId)
        XCTAssertEqual(checkout.reason(for: androidCheckout.item), .samePackage)
        XCTAssertEqual(checkout.preselectedItems, [iosCheckout.item, androidCheckout.item])
        XCTAssertNil(checkout.reason(for: repoUnrelated.item), "An unrelated repository is left out")
    }

    func testAFirebaseProjectJoinsByItsRegisteredBundleId() throws {
        let checkout = try suggestion(named: "Checkout", in: ProjectSuggestionEngine.suggestions(from: everything))

        XCTAssertEqual(checkout.reason(for: firebaseCheckout.item), .bundleIdRegistered)
        XCTAssertTrue(checkout.preselectedItems.contains(firebaseCheckout.item))
    }

    func testASimilarNameJoinsChecked() throws {
        let checkout = try suggestion(named: "Checkout", in: ProjectSuggestionEngine.suggestions(from: everything))

        XCTAssertEqual(checkout.reason(for: repoCheckoutIOS.item), .similarName, "checkout-ios is Checkout's repository")
        XCTAssertTrue(checkout.preselectedItems.contains(repoCheckoutIOS.item))
    }

    func testAVariantIsSuggestedUnchecked() throws {
        let checkout = try suggestion(named: "Checkout", in: ProjectSuggestionEngine.suggestions(from: everything))

        XCTAssertEqual(checkout.reason(for: firebaseCheckoutHml.item), .variant)
        XCTAssertTrue(checkout.items.contains(firebaseCheckoutHml.item))
        XCTAssertFalse(checkout.preselectedItems.contains(firebaseCheckoutHml.item))
        XCTAssertTrue(ProjectSuggestionReason.variant.isWeak)
    }

    func testProductsStayApartAndAreSortedByName() {
        let suggestions = ProjectSuggestionEngine.suggestions(from: everything)

        XCTAssertEqual(suggestions.map(\.name), ["Checkout", "Loyalty"])
        XCTAssertEqual(suggestions[1].items, [iosLoyalty.item, androidLoyalty.item])
    }

    func testMembersAreOrderedByStoreSection() throws {
        let checkout = try suggestion(named: "Checkout", in: ProjectSuggestionEngine.suggestions(from: everything.reversed()))

        XCTAssertEqual(checkout.members.map { $0.candidate.provider }, [.apple, .googlePlay, .firebase, .firebase, .github])
    }

    func testAGroupOfVariantsOnlyIsTheProductItself() throws {
        let iosHml = ProjectSuggestionCandidate(item: .appStoreApp(accountId: "asc", appId: "9"), title: "Checkout HML",
                                                detail: "com.example.checkout.hml", identifiers: ["com.example.checkout.hml"])
        let suggestions = ProjectSuggestionEngine.suggestions(from: [iosHml, firebaseCheckoutHml])

        let only = try XCTUnwrap(suggestions.first)
        XCTAssertEqual(only.preselectedItems.count, 2, "Nothing to tell apart: both checked")
    }

    // MARK: Exclusions

    func testItemsAlreadyInAProjectAreLeftOut() throws {
        let used: Set<StackProjectItem> = [iosCheckout.item, androidCheckout.item]

        let suggestions = ProjectSuggestionEngine.suggestions(from: everything, excluding: used)

        let checkout = try XCTUnwrap(suggestions.first { $0.items.contains(firebaseCheckout.item) })
        XCTAssertFalse(checkout.items.contains(iosCheckout.item))
        XCTAssertFalse(checkout.items.contains(androidCheckout.item))
        XCTAssertTrue(checkout.items.contains(repoCheckoutIOS.item), "The rest still match by name")
    }

    func testASuggestionNeedsTwoItemsLeft() {
        let used: Set<StackProjectItem> = [iosLoyalty.item]

        let suggestions = ProjectSuggestionEngine.suggestions(from: [iosLoyalty, androidLoyalty], excluding: used)

        XCTAssertTrue(suggestions.isEmpty)
    }

    func testNothingMatchingMeansNoSuggestion() {
        XCTAssertTrue(ProjectSuggestionEngine.suggestions(from: [iosLoyalty, repoUnrelated, firebaseCheckoutHml]).isEmpty,
                      "From scratch: the user builds the project")
        XCTAssertTrue(ProjectSuggestionEngine.suggestions(from: []).isEmpty)
    }

    // MARK: Keys

    func testIdentifierBaseStripsVariantsAndPlatforms() {
        XCTAssertEqual(ProjectSuggestionEngine.identifierBase("com.Example.Checkout.hml")?.base, "com.example.checkout")
        XCTAssertEqual(ProjectSuggestionEngine.identifierBase("com.example.checkout.hml")?.isVariant, true)
        XCTAssertEqual(ProjectSuggestionEngine.identifierBase("com.example.checkout-staging")?.base, "com.example.checkout")
        XCTAssertEqual(ProjectSuggestionEngine.identifierBase("com.example.checkout.ios")?.base, "com.example.checkout")
        XCTAssertEqual(ProjectSuggestionEngine.identifierBase("com.example.checkout.ios")?.isVariant, false)
    }

    func testNameKeyFoldsCaseAccentsPlatformsAndVariants() {
        XCTAssertEqual(ProjectSuggestionEngine.nameKey("Checkout iOS")?.key, "checkout")
        XCTAssertEqual(ProjectSuggestionEngine.nameKey("checkout-prod")?.key, "checkout")
        XCTAssertEqual(ProjectSuggestionEngine.nameKey("Promoção App")?.key, "promocao")
        XCTAssertEqual(ProjectSuggestionEngine.nameKey("checkout-hml")?.isVariant, true)
        XCTAssertNil(ProjectSuggestionEngine.nameKey("App"), "Nothing meaningful left")
    }

    // MARK: Candidates

    func testCandidatesComeFromTheInventoryWithTheirIdentifiers() {
        let inventory = StackProjectFixtures.inventory()
        let registered: [StackProjectItem: [String]] = [StackProjectFixtures.firebaseItem: ["com.contoso.app"]]

        let candidates = ProjectSuggestionEngine.candidates(from: inventory, firebaseIdentifiers: registered)

        XCTAssertEqual(candidates.first { $0.item == StackProjectFixtures.iosItem }?.identifiers, ["com.contoso.app"])
        XCTAssertEqual(candidates.first { $0.item == StackProjectFixtures.androidItem }?.identifiers, ["com.contoso.android"])
        XCTAssertEqual(candidates.first { $0.item == StackProjectFixtures.firebaseItem }?.identifiers, ["com.contoso.app"])
        XCTAssertEqual(candidates.first { $0.item == StackProjectFixtures.azureItem }?.identifiers, [])
        XCTAssertFalse(candidates.contains { $0.title == "Old Contoso" }, "Archived apps are left out")
    }
}
