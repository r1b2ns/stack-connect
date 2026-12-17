import SwiftUI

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
                // With code navigation the pull request detail, else the
                // read-only comments screen (`HomeRoute.pullRequest`).
                self.navigateToPullRequest(target: target, account: account, featureFlags: featureFlags)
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
                return
            }
            account.fillMissingRules()
            open(account)
        }
    }
}
