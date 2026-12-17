import Foundation

/// Beta feedback's rows (plan `now-tab.md` §6.2, D2): the latest TestFlight
/// tester feedback (crashes and screenshots) of every App Store app, newest
/// first, from the TestFlight service snapshot (`servicesnapshot.testflight.*`,
/// refreshed by `TodayServiceSnapshotRefresher`). Each row opens the
/// feedback's detail (§4.2).
struct NowBetaFeedbackReader {

    /// Feedback older than this leaves the widget.
    static let window: TimeInterval = 30 * 24 * 3600

    let storage: PersistentStorable

    func rows(context: TodayContext) async -> [NowWidgetRow] {
        await rows(context: context, allApps: nil)
    }

    /// - Parameter allApps: every stored `AppModel` when the caller already
    ///   read them; `nil` reads them here.
    func rows(context: TodayContext, allApps: [AppModel]?) async -> [NowWidgetRow] {
        let accounts = context.accounts
        guard accounts.values.contains(where: { $0.providerType == .apple }) else { return [] }
        let all: [AppModel]
        if let allApps { all = allApps } else { all = (try? await storage.fetchAll(AppModel.self)) ?? [] }
        let apps = HomeWidgetDataLoader.filterKnownAccounts(all.filter { !$0.isArchived }, accountsMap: accounts)
            .filter { accounts[$0.accountId]?.providerType == .apple && accounts[$0.accountId]?.canView(.testFlight) != false }
        let cache = ServiceSnapshotCache<TestFlightSummary>(storage: storage)
        var feedback: [(AppModel, [BetaFeedbackModel])] = []
        for app in apps {
            guard let summary = await cache.load(key: ServiceSnapshotKey.testFlight(accountId: app.accountId, appId: app.id))?.value,
                  let items = summary.latestFeedback, !items.isEmpty else { continue }
            feedback.append((app, items))
        }
        return Self.rows(feedback, now: context.now)
    }

    /// Every app's feedback as rows, newest first; one row per feedback (an
    /// app reached through two accounts shows its feedback once). Pure,
    /// internal for tests.
    static func rows(_ feedback: [(app: AppModel, items: [BetaFeedbackModel])], now: Date) -> [NowWidgetRow] {
        var seen = Set<String>()
        var rows: [NowWidgetRow] = []
        for (app, items) in feedback {
            for item in items {
                guard let date = item.createdDate, now.timeIntervalSince(date) < window,
                      seen.insert("\(app.id).\(item.id)").inserted else { continue }
                rows.append(NowWidgetRow(
                    id: "feedback.\(app.accountId).\(app.id).\(item.id)",
                    date: date,
                    accountId: app.accountId,
                    content: .betaFeedback(NowBetaFeedbackItem(
                        feedback: item,
                        appName: app.name,
                        iconUrl: app.iconUrl,
                        platform: DashboardPlatform(raw: item.appPlatform ?? app.platform)
                    )),
                    destination: .betaFeedback(item, appId: app.id, accountId: app.accountId)
                ))
            }
        }
        return rows.sorted { lhs, rhs in
            if lhs.date != rhs.date { return (lhs.date ?? .distantPast) > (rhs.date ?? .distantPast) }
            return lhs.id < rhs.id
        }
    }
}
