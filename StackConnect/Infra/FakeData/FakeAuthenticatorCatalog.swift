#if DEBUG
import Foundation

/// The Authenticator codes of the fake data mode (`docs/FAKE_DATA.md`):
/// six invented TOTP accounts, up to three of them linked to the fake
/// Northwind accounts (Northwind ID → App Store Connect, Kestrel Console →
/// Google Play, Sparkhollow → Firebase). Every issuer is a fictional service
/// (no real brand: the codes appear in App Store screenshots), named so that
/// `StackIssuerColor` hashes each one to a different palette color and the
/// initials differ. Held by an `InMemoryAuthenticatorStore` that is seeded
/// again on every launch, so the real Keychain is never touched.
enum FakeAuthenticatorCatalog {

    /// - Parameter includesGooglePlay: whether the fake Google Play account
    ///   is seeded (`googlePlayAccounts` ON). Without it the Kestrel Console code is
    ///   left unlinked rather than linked to another store.
    static func accounts(clock: FakeClock, includesGooglePlay: Bool) -> [AuthenticatorAccount] {
        let storeConsoleLink = includesGooglePlay ? FakeDataSeeder.AccountID.northwindGooglePlay : nil
        let entries: [(issuer: String, account: String, key: String, link: String?, daysAgo: Double)] = [
            ("Northwind ID", "dana@northwind.example", "HJ55HYRWBI6ST3VEG36PW7SEY425CF6E", FakeDataSeeder.AccountID.northwindAppStore, 410),
            ("Kestrel Console", "dana@northwind.example", "XPPPUKKQ6SMIF4UVWEUF2T5J33CF7RAU", storeConsoleLink, 295),
            ("Sparkhollow", "release-bot@trailhead.example", "MGFYZDPCJR5QH55BKD5JIGIXP52TURV5", FakeDataSeeder.AccountID.northwindFirebase, 240),
            ("Repovale", "northwind-dana", "YCYBBHMUHHPFP7R46A5L5TF4KL2MTALQ", nil, 200),
            ("Driftwood Deploy", "dana.whitfield", "DVIHF6EUVHKBELF3GF2WPSUI63VPHSFW", nil, 120),
            ("Basalt Cloud", "northwind-prod (admin)", "PUKQOKCKK5L4VRVWE4EKJ3YAX7C5NFJF", nil, 45)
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
