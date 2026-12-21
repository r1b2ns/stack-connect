import SwiftUI

// MARK: - Missing account

/// The account behind a tapped card or row is gone (removed, or not synced
/// on this device): one alert per tap.
struct TodayMissingAccountNotice: Identifiable, Hashable {
    let id = UUID()
}

extension View {
    /// The alert for `coordinator.missingAccountNotice`: Accounts (the
    /// Accounts list, the way out) or OK.
    func todayMissingAccountAlert(_ coordinator: HomeCoordinator) -> some View {
        modifier(TodayMissingAccountAlert(coordinator: coordinator))
    }
}

private struct TodayMissingAccountAlert: ViewModifier {
    @ObservedObject var coordinator: HomeCoordinator

    func body(content: Content) -> some View {
        content.alert(
            TodayMissingAccountCopy.title,
            isPresented: Binding(get: { coordinator.missingAccountNotice != nil },
                                 set: { if !$0 { coordinator.missingAccountNotice = nil } })
        ) {
            Button(TodayMissingAccountCopy.openAccounts) {
                coordinator.missingAccountNotice = nil
                coordinator.navigateToAccountsList()
            }
            .accessibilityIdentifier("now.missingAccount.accounts")
            Button(String(localized: "OK"), role: .cancel) {
                coordinator.missingAccountNotice = nil
            }
        } message: {
            Text(TodayMissingAccountCopy.message)
        }
    }
}

enum TodayMissingAccountCopy {

    static var title: String {
        String(localized: "now.missingAccount.title", defaultValue: "Account Not Found",
               comment: "Now: alert title when a tapped card or row belongs to an account that was removed from the app.")
    }

    static var message: String {
        String(localized: "now.missingAccount.message",
               defaultValue: "The account this item came from is no longer in the app. Check your accounts and connect it again if needed.",
               comment: "Now: alert message when a tapped card or row belongs to an account that was removed from the app.")
    }

    static var openAccounts: String {
        String(localized: "now.missingAccount.openAccounts", defaultValue: "Accounts",
               comment: "Now: button of the missing-account alert that opens the list of connected accounts.")
    }
}

// MARK: - Navigation

/// Today navigates through the first tab's `HomeCoordinator` (plan `today.md`
/// §8): every card opens an existing screen; "All apps and accounts" at the
/// top of Now pushes the Accounts list (`HomeRoute.accountsList`, plan
/// `now-tab.md` §1).
extension HomeCoordinator {

    /// Opens a Today card's destination. A destination naming only an
    /// account id resolves it from storage first (nothing when it's gone).
    @MainActor
    func open(_ destination: TodayDestination, storage: PersistentStorable? = SwiftDataStorable.shared,
              featureFlags: FeatureFlags = .shared) {
        switch destination {
        case .app(let target, let accountId, let account):
            open(target, accountId: accountId, account: account, storage: storage)
        case .review(let review, let crashSpikeVersion):
            open(review, crashSpikeVersion: crashSpikeVersion, storage: storage)
        case .testFlight(let appId, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToTestFlight(appId: appId, account: account)
            }
        case .analytics(let target):
            openAnalyticsDashboard(target, storage: storage)
        case .remoteConfig(let target):
            withAccount(target.accountId, storage: storage) { account in
                let project = FirebaseProjectModel(id: target.projectId, displayName: target.displayName, projectId: target.projectId)
                self.navigateToRemoteConfig(project: project, account: account)
            }
        case .pipelineRun(let run, let repository, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToPipelineRunDetail(run: run, repository: repository, account: account)
            }
        case .codeRepository(let repository, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToCodeRepositoryDetail(repository: repository, account: account)
            }
        case .pullRequestComments(let target):
            withAccount(target.accountId, storage: storage) { account in
                // The pull request detail (`HomeRoute.pullRequest`).
                self.navigateToPullRequest(target: target, account: account)
            }
        case .delivery(let delivery):
            withAccount(delivery.accountId, storage: storage) { account in
                self.navigateToDeliveryTracker(delivery: delivery, account: account)
            }
        case .certificate(let certificate, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToCertificateDetail(certificate: certificate, account: account)
            }
        case .allActivity(let newSince):
            navigateToTodayActivity(newSince: newSince)
        case .allReviews:
            navigateToAllReviews()
        case .accountsList:
            navigateToAccountsList()
        case .nowWidgetList(let kind, let newSince):
            navigateToNowWidgetList(kind: kind, newSince: newSince)
        case .nowPipelineRuns:
            navigateToNowPipelineRuns()
        case .allApps:
            navigateToAllAppsAndAccounts()
        case .growthMetrics(let target):
            openGrowthMetrics(target, storage: storage)
        case .codeRepositories(let accountIds):
            if accountIds.count == 1, let accountId = accountIds.first {
                withAccount(accountId, storage: storage) { account in
                    self.navigateToCodeRepositoryList(account)
                }
            } else {
                navigateToAccountsList()
            }
        case .appStoreVersion(let version, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToVersionDetail(version, account: account)
            }
        case .submissions(let appId, let appName, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.push(HomeRoute.submissions(appId: appId, appName: appName, account: account))
            }
        case .googlePlayRelease(let app, let track, let release, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToGooglePlayReleaseDetail(release, track: track, app: app, account: account)
            }
        case .googlePlayTracks(let app, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToGooglePlayTracks(app, account: account)
            }
        case .betaFeedback(let feedback, let appId, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToTestFlightFeedbackDetail(feedback: feedback, appId: appId, account: account)
            }
        case .profile(let profile, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToProfileDetail(profile: profile, account: account)
            }
        case .project(let id):
            navigateToProject(id: id)
        case .reconnectAccount(let accountId):
            // The same reconnect wizard as the account's status badge and a
            // backup's "Sign In Again".
            withAccount(accountId, storage: storage) { account in
                self.presentAddAccount(.reconnect(account), source: .now)
            }
        case .codeRuns(let repository, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToCodeRuns(repository: repository, account: account)
            }
        case .ratingsReviews(let appId, let bundleId, let appName, let accountId):
            withAccount(accountId, storage: storage) { account in
                self.navigateToRatingsReviews(appId: appId, bundleId: bundleId, appName: appName, account: account)
            }
        case .none:
            Log.print.notice("[Now] A widget element opened nothing")
        }
    }

    /// A Firebase project's Growth metrics; its Analytics dashboard when the
    /// Growth projects of the account don't hold it (not synced yet).
    @MainActor
    private func openGrowthMetrics(_ target: HomeWidgetFirebaseTarget, storage: PersistentStorable?) {
        guard let storage else { return }
        withAccount(target.accountId, storage: storage) { account in
            Task { @MainActor in
                let projects = (try? await GrowthRepository(storage: storage).projects(accountId: account.id)) ?? []
                if let project = projects.first(where: { $0.origin.externalId == target.projectId }) {
                    self.push(HomeRoute.growthMetrics(project: project, account: account))
                } else {
                    self.openAnalyticsDashboard(target, storage: storage)
                }
            }
        }
    }

    @MainActor
    private func withAccount(_ accountId: String, storage: PersistentStorable?, then open: @escaping @MainActor (AccountModel) -> Void) {
        Task { @MainActor in
            guard var account = try? await storage?.fetch(AccountModel.self, id: accountId) else {
                Log.print.notice("[Today] Card references unknown account \(accountId, privacy: .public)")
                // Never a tap that does nothing: say why, offer the accounts.
                self.missingAccountNotice = TodayMissingAccountNotice()
                return
            }
            account.fillMissingRules()
            open(account)
        }
    }
}
