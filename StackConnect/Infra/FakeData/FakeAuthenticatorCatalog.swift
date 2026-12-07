#if DEBUG
import Foundation

/// The Authenticator codes of the fake data mode (`docs/FAKE_DATA.md`):
/// six invented TOTP accounts, up to three of them linked to the fake
/// Northwind accounts (Apple ID → App Store Connect, Google → Google Play,
/// Firebase → Firebase). Held by an `InMemoryAuthenticatorStore` that is
/// seeded again on every launch, so the real Keychain is never touched.
enum FakeAuthenticatorCatalog {

    /// - Parameter includesGooglePlay: whether the fake Google Play account
    ///   is seeded (`googlePlayAccounts` ON). Without it the Google code is
    ///   left unlinked rather than linked to another store.
    static func accounts(clock: FakeClock, includesGooglePlay: Bool) -> [AuthenticatorAccount] {
        let googleLink = includesGooglePlay ? FakeDataSeeder.AccountID.northwindGooglePlay : nil
        let entries: [(issuer: String, account: String, key: String, link: String?, daysAgo: Double)] = [
            ("Apple ID", "dana@northwind.example", "HJ55HYRWBI6ST3VEG36PW7SEY425CF6E", FakeDataSeeder.AccountID.northwindAppStore, 410),
            ("Google", "dana@northwind.example", "XPPPUKKQ6SMIF4UVWEUF2T5J33CF7RAU", googleLink, 295),
            ("Firebase", "release-bot@trailhead.example", "MGFYZDPCJR5QH55BKD5JIGIXP52TURV5", FakeDataSeeder.AccountID.northwindFirebase, 240),
            ("GitHub", "northwind-dana", "YCYBBHMUHHPFP7R46A5L5TF4KL2MTALQ", nil, 200),
            ("Expo", "dana.whitfield", "DVIHF6EUVHKBELF3GF2WPSUI63VPHSFW", nil, 120),
            ("AWS", "northwind-prod (root)", "PUKQOKCKK5L4VRVWE4EKJ3YAX7C5NFJF", nil, 45)
        ]
        return entries.enumerated().compactMap { index, entry in
            guard let secret = try? Base32.decode(entry.key) else { return nil }
            return AuthenticatorAccount(
                issuer: entry.issuer,
                accountName: entry.account,
                secret: secret,
                sortOrder: index,
                linkedAccountId: entry.link,
                createdAt: clock.date(daysAgo: entry.daysAgo)
            )
        }
    }
}
#endif
