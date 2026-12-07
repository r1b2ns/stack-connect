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
        XCTAssertEqual(links["Apple ID"], FakeDataSeeder.AccountID.northwindAppStore)
        XCTAssertEqual(links["Google"], FakeDataSeeder.AccountID.northwindGooglePlay)
        XCTAssertEqual(links["Firebase"], FakeDataSeeder.AccountID.northwindFirebase)
        for issuer in ["GitHub", "Expo", "AWS"] {
            XCTAssertEqual(links[issuer], .some(nil), "\(issuer) is not linked")
        }
    }

    func testGoogleIsUnlinkedWithoutTheGooglePlayAccount() {
        let links = links(includesGooglePlay: false)

        XCTAssertEqual(links["Google"], .some(nil))
        XCTAssertEqual(links["Firebase"], FakeDataSeeder.AccountID.northwindFirebase)
        XCTAssertEqual(links["Apple ID"], FakeDataSeeder.AccountID.northwindAppStore)
    }

    func testEveryLinkPointsAtASeededAccount() {
        for includesGooglePlay in [true, false] {
            let seeded = Set(FakeDataSeeder.accounts(clock: clock, includesGooglePlay: includesGooglePlay).map(\.id))
            let linked = FakeAuthenticatorCatalog.accounts(clock: clock, includesGooglePlay: includesGooglePlay)
                .compactMap(\.linkedAccountId)
            XCTAssertTrue(Set(linked).isSubset(of: seeded), "Google Play seeded: \(includesGooglePlay)")
        }
    }
}
#endif
