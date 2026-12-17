import Foundation

/// App Store Connect certificates (plan `today.md` §5, phase 5), from what
/// the sync's signing step stored (`AppleSigningAssetsSnapshot`):
///
/// | Card | Section |
/// |---|---|
/// | Certificate expiring within `expiryWindow` | Needs attention |
/// | Certificate expired, still referenced by profiles | Needs attention |
///
/// An expired certificate nothing depends on adds nothing. The same
/// certificate reached through two accounts of one team shows once
/// (`dedupeKey` per certificate id).
struct CertificatesTodayProvider: TodayCardProviding {

    static let expiryWindow: TimeInterval = 30 * 24 * 3600
    /// "Expires in 7 days" or less is urgent.
    static let urgentDays = 7

    enum Priority {
        /// Above a failed TestFlight build (90): nothing can be signed.
        static let expired = 92
        static let urgent = 88
        /// Above a low rating (80), below a failed pipeline (85); the
        /// sooner, the higher (81…84).
        static func expiring(daysLeft: Int) -> Int {
            81 + max(0, 30 - daysLeft) / 8
        }
    }

    let storage: PersistentStorable
    var calendar: Calendar = .current

    func cards(context: TodayContext) async -> [TodayCard] {
        var cards: [TodayCard] = []
        for account in context.accounts(of: .apple) {
            let id = AppleSigningAssetsSnapshot.storageId(accountId: account.id)
            guard let snapshot = (try? await storage.fetch(AppleSigningAssetsSnapshot.self, id: id)) ?? nil else { continue }
            cards += Self.cards(snapshot: snapshot, now: context.now, calendar: calendar)
        }
        return cards
    }

    /// The cards of one account's certificates. Internal for tests.
    static func cards(snapshot: AppleSigningAssetsSnapshot, now: Date, calendar: Calendar) -> [TodayCard] {
        snapshot.certificates.compactMap { certificate in
            card(for: certificate, snapshot: snapshot, now: now, calendar: calendar)
        }
    }

    /// The threshold the id carries (plan `now-tab.md` §3.2): `30d` inside
    /// the window, `7d` once urgent, `expired`. Crossing the next one is a new
    /// card that a dismissal of the earlier one doesn't hide. Internal for
    /// tests.
    static func bucket(isExpired: Bool, daysLeft: Int) -> String {
        if isExpired { return "expired" }
        return daysLeft <= urgentDays ? "7d" : "30d"
    }

    static func card(for certificate: CertificateModel, snapshot: AppleSigningAssetsSnapshot, now: Date, calendar: Calendar) -> TodayCard? {
        guard let expiresAt = certificate.expirationDate else { return nil }
        let dependents = snapshot.dependentProfiles(of: certificate, now: now)
        let expired = expiresAt <= now
        if expired {
            guard !dependents.isEmpty else { return nil }
        } else if expiresAt.timeIntervalSince(now) > expiryWindow {
            return nil
        }
        let daysLeft = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: expiresAt)).day ?? 0
        let shownDays = expired ? min(daysLeft, 0) : max(daysLeft, 0)
        let priority: Int
        if expired {
            priority = Priority.expired
        } else {
            priority = shownDays <= urgentDays ? Priority.urgent : Priority.expiring(daysLeft: shownDays)
        }
        let content = TodayCertificateExpiry(
            certificate: certificate,
            expiresAt: expiresAt,
            isExpired: expired,
            daysLeft: shownDays,
            dependentProfileNames: dependents.map(\.name).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        )
        return TodayCard(
            id: "today.certificate.\(snapshot.accountId).\(certificate.id).\(bucket(isExpired: expired, daysLeft: shownDays))",
            section: .attention,
            priority: priority,
            // When it entered the window (or expired): "new" once.
            date: expired ? expiresAt : expiresAt.addingTimeInterval(-expiryWindow),
            source: TodaySource(provider: .apple, accountId: snapshot.accountId),
            dedupeKey: "certificate.\(certificate.id)",
            content: .certificateExpiry(content),
            destination: .certificate(certificate, accountId: snapshot.accountId)
        )
    }
}
