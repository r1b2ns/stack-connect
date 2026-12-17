import Foundation

/// Expirations' rows (plan `now-tab.md` §6.2, D9): the App Store Connect
/// certificates and provisioning profiles that expire within `window`, or
/// expired less than `window` ago, soonest first, from what the sync's
/// signing step stored (`AppleSigningAssetsSnapshot`, the data of Today's
/// certificate cards). Account agreements are left out (Q11 default: there
/// is no agreements screen to open). The same certificate or profile reached
/// through two accounts of one team shows once. Each row opens the
/// certificate's or the profile's detail (§4.2).
struct NowExpirationsReader {

    static let window: TimeInterval = CertificatesTodayProvider.expiryWindow

    let storage: PersistentStorable
    var calendar: Calendar = .current

    func rows(context: TodayContext) async -> [NowWidgetRow] {
        var snapshots: [AppleSigningAssetsSnapshot] = []
        for account in context.accounts(of: .apple) {
            let id = AppleSigningAssetsSnapshot.storageId(accountId: account.id)
            if let snapshot = (try? await storage.fetch(AppleSigningAssetsSnapshot.self, id: id)) ?? nil {
                snapshots.append(snapshot)
            }
        }
        return Self.rows(snapshots.sorted { $0.accountId < $1.accountId }, now: context.now, calendar: calendar)
    }

    // MARK: - Building (pure, internal for tests)

    static func rows(_ snapshots: [AppleSigningAssetsSnapshot], now: Date, calendar: Calendar) -> [NowWidgetRow] {
        var seen = Set<String>()
        var rows: [NowWidgetRow] = []
        for snapshot in snapshots {
            for certificate in snapshot.certificates {
                guard let expiresAt = certificate.expirationDate, isInWindow(expiresAt, now: now),
                      seen.insert("certificate.\(certificate.id)").inserted else { continue }
                let item = NowExpirationItem(
                    asset: .certificate(certificate, dependentProfiles: snapshot.dependentProfiles(of: certificate, now: now).count),
                    expiresAt: expiresAt,
                    daysLeft: daysLeft(until: expiresAt, now: now, calendar: calendar),
                    isExpired: expiresAt <= now
                )
                rows.append(NowWidgetRow(id: "expiration.certificate.\(snapshot.accountId).\(certificate.id)", date: expiresAt,
                                         accountId: snapshot.accountId, content: .expiration(item), destination: .certificate(certificate, accountId: snapshot.accountId)))
            }
            for profile in snapshot.profiles {
                guard let expiresAt = profile.expirationDate, isInWindow(expiresAt, now: now),
                      seen.insert("profile.\(profile.id)").inserted else { continue }
                let item = NowExpirationItem(
                    asset: .profile(profile),
                    expiresAt: expiresAt,
                    daysLeft: daysLeft(until: expiresAt, now: now, calendar: calendar),
                    isExpired: expiresAt <= now
                )
                rows.append(NowWidgetRow(id: "expiration.profile.\(snapshot.accountId).\(profile.id)", date: expiresAt,
                                         accountId: snapshot.accountId, content: .expiration(item), destination: .profile(profile, accountId: snapshot.accountId)))
            }
        }
        return rows.sorted { ($0.date ?? .distantFuture, $0.id) < ($1.date ?? .distantFuture, $1.id) }
    }

    private static func isInWindow(_ date: Date, now: Date) -> Bool {
        abs(date.timeIntervalSince(now)) <= window
    }

    /// Whole days from today to the expiry day; negative once expired.
    static func daysLeft(until date: Date, now: Date, calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
}
