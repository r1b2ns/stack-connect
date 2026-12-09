#if DEBUG
import XCTest
@testable import StackConnect

final class FakeAuthenticatorCatalogTests: XCTestCase {

    private let clock = FakeClock(now: Date(timeIntervalSince1970: 1_700_000_000))

    private func links(includesGooglePlay: Bool) -> [String: String?] {
        Dictionary(uniqueKeysWithValues: FakeAuthenticatorCatalog
            .accounts(clock: clock, includesGooglePlay: includesGooglePlay)
            .map { ($0.issuer, $0.linkedAccountId) })
    }

    func testSixCodesLinkedToTheMatchingFakeAccounts() {
        let links = links(includesGooglePlay: true)

        XCTAssertEqual(links.count, 6)
        XCTAssertEqual(links["Northwind ID"], FakeDataSeeder.AccountID.northwindAppStore)
        XCTAssertEqual(links["Kestrel Console"], FakeDataSeeder.AccountID.northwindGooglePlay)
        XCTAssertEqual(links["Sparkhollow"], FakeDataSeeder.AccountID.northwindFirebase)
        for issuer in ["Repovale", "Driftwood Deploy", "Basalt Cloud"] {
            XCTAssertEqual(links[issuer], .some(nil), "\(issuer) is not linked")
        }
    }

    func testStoreConsoleCodeIsUnlinkedWithoutTheGooglePlayAccount() {
        let links = links(includesGooglePlay: false)

        XCTAssertEqual(links["Kestrel Console"], .some(nil))
        XCTAssertEqual(links["Sparkhollow"], FakeDataSeeder.AccountID.northwindFirebase)
        XCTAssertEqual(links["Northwind ID"], FakeDataSeeder.AccountID.northwindAppStore)
    }

    func testEveryLinkPointsAtASeededAccount() {
        for includesGooglePlay in [true, false] {
            let seeded = Set(FakeDataSeeder.accounts(clock: clock, includesGooglePlay: includesGooglePlay).map(\.id))
            let linked = FakeAuthenticatorCatalog.accounts(clock: clock, includesGooglePlay: includesGooglePlay)
                .compactMap(\.linkedAccountId)
            XCTAssertTrue(Set(linked).isSubset(of: seeded), "Google Play seeded: \(includesGooglePlay)")
        }
    }

    /// The codes appear in App Store screenshots: no real brand may show up,
    /// so no issuer may hit `StackIssuerColor.known` (the brand-color list).
    func testIssuersAreFictionalWithDistinctColorsAndInitials() {
        let issuers = FakeAuthenticatorCatalog.accounts(clock: clock, includesGooglePlay: true).map(\.issuer)
        let brandColors = Set(StackIssuerColor.known.map(\.hex))

        for issuer in issuers {
            XCTAssertFalse(brandColors.contains(StackIssuerColor.hex(for: issuer)), "\(issuer) matches a real brand")
        }
        XCTAssertEqual(Set(issuers.map { StackIssuerColor.hex(for: $0) }).count, issuers.count, "One color per code")
        XCTAssertEqual(Set(issuers.compactMap(\.first)).count, issuers.count, "One initial per code")
    }
}
#endif
