#if DEBUG
import Foundation
import StackCoreRust

/// Today's deliveries in the fake data mode (plan `today.md` §7), relative
/// to the clock:
/// - a white label: the Azure DevOps repository `northwind/Mobile/white-label`
///   linked in the project "Amperia White Label" with two iOS apps (Amperia
///   and Amperia QA). One deploy run is still in CI, one delivered Amperia
///   QA 3.6.0 (2041) to TestFlight, one failed;
/// - a Google Play internal-track delivery: the GitLab repository
///   `northwind/mobile/trailhead-android` (named like the Trailhead Play
///   app) deployed 4.3.0 (4303) to the internal track.
///
/// The white label exists only with `today` and the Azure DevOps accounts
/// ON (the App Store screenshots run without them), the Play delivery only
/// with Google Play accounts ON.
enum FakeDeliveryCatalog {

    // MARK: - White label

    static let projectId = UUID(uuidString: "5C0FFEE0-0000-4000-8000-0000000DE11E") ?? UUID()
    static let projectName = "Amperia White Label"
    static let repositoryId = "8f2b6c1e-0000-4000-8000-000000000003"
    static let repositoryPath = "northwind/Mobile/white-label"

    /// The run ids the UI tests and the tracker rely on.
    static let runningRunId = "8123"
    static let readyRunId = "8119"
    static let failedRunId = "8102"
    static let failedJobId = "8102-job-sign"
    static let readyBuildNumber = "2041"

    static let amperia = appSeed(id: "6479201106", name: "Amperia", bundleId: "com.northwind.amperia", color: "2E9E6B",
                                 subtitle: "Charge your EV anywhere")
    static let amperiaQA = appSeed(id: "6479201107", name: "Amperia QA", bundleId: "com.northwind.amperia.qa", color: "7A8B99",
                                   subtitle: "Amperia's QA build")

    static var appSeeds: [FakeASCAppSeed] { [amperia, amperiaQA] }

    /// `team` with the white label's apps when `includesWhiteLabel`.
    static func team(_ team: FakeASCTeamSeed, includesWhiteLabel: Bool) -> FakeASCTeamSeed {
        guard includesWhiteLabel, team.issuerId == FakeAppStoreConnectCatalog.northwindIssuerId else { return team }
        return FakeASCTeamSeed(issuerId: team.issuerId, name: team.name, teamId: team.teamId, apps: team.apps + appSeeds,
                               people: team.people, devices: team.devices, certificates: team.certificates)
    }

    /// The build the ready run uploaded: Amperia QA 3.6.0 (2041), processed.
    static func addBuilds(to state: inout FakeAppStoreConnectState, clock: FakeClock) {
        guard state.app(amperiaQA.id) != nil else { return }
        let uploaded = clock.date(hoursAgo: 0.3)
        let expiration = uploaded.addingTimeInterval(90 * 86_400)
        let build = BuildInfo(
            id: "build-amperia-qa-ios-\(readyBuildNumber)", appId: amperiaQA.id, version: readyBuildNumber,
            uploadedDate: FakeClock.iso(uploaded), expired: false, processingState: "VALID",
            minOsVersion: "17.0", expirationDate: FakeClock.iso(expiration),
            marketingVersion: "3.6.0", platform: "IOS",
            externalBuildState: "READY_FOR_BETA_SUBMISSION", internalBuildState: "IN_BETA_TESTING",
            autoNotifyEnabled: true, betaReviewState: nil, submittedDate: nil,
            computedMinMacOsVersion: "14.0", computedMinVisionOsVersion: "1.0",
            buildAudienceType: "APP_STORE_ELIGIBLE", usesNonExemptEncryption: false,
            iconUrl: FakeAppStoreConnectCatalog.iconURL(for: amperiaQA)
        )
        state.builds[amperiaQA.id, default: []].append(build)
        for group in state.betaGroups[amperiaQA.id] ?? [] where group.isInternalGroup == true {
            state.groupBuildIds[group.id, default: []].append(build.id)
        }
    }

    /// The project linking the repository and both apps.
    static func project(clock: FakeClock) -> ProjectModel {
        let links: [LinkedItemRef] = [
            .repository(accountId: FakeDataSeeder.AccountID.northwindAzureDevOps, host: .azureDevOps, path: repositoryPath),
            .appStoreApp(accountId: FakeDataSeeder.AccountID.northwindAppStore, appId: amperia.id),
            .appStoreApp(accountId: FakeDataSeeder.AccountID.northwindAppStore, appId: amperiaQA.id)
        ]
        return ProjectModel(
            id: projectId,
            name: projectName,
            colorKey: .green,
            links: links.map { ProjectLink(item: $0) },
            dashboard: ProjectDashboardDefaults.configurations(for: links),
            createdAt: clock.date(daysAgo: 30)
        )
    }

    /// Amperia QA's TestFlight widget cache: the tracker's "2 beta groups ·
    /// 18 testers".
    static func testFlightSummary(clock: FakeClock) -> (key: String, summary: TestFlightSummary) {
        let build = BuildModel(id: "build-amperia-qa-ios-\(readyBuildNumber)", version: readyBuildNumber, marketingVersion: "3.6.0",
                               processingState: "VALID", uploadedDate: clock.date(hoursAgo: 0.3), platform: "IOS")
        return ("testflight.\(FakeDataSeeder.AccountID.northwindAppStore).\(amperiaQA.id)",
                TestFlightSummary(latestBuild: build, groupCount: 2, externalGroupCount: 1, testerCount: 18))
    }

    // MARK: - Runs

    /// The white label's deploy runs of the last hours, newest first, and
    /// their jobs.
    static func whiteLabelRuns(repository: CodeRepository, clock: FakeClock)
        -> (runs: [CodePipelineRun], jobs: [String: [CodePipelineJob]], excerpts: [String: String]) {
        func run(_ id: String, name: String, workflowId: String, branch: String, conclusion: CodePipelineConclusion?,
                 startedHoursAgo: Double, durationHours: Double?, title: String, author: String) -> CodePipelineRun {
            let finished = durationHours.map { clock.date(hoursAgo: startedHoursAgo - $0) }
            return CodePipelineRun(
                id: id, name: name, branch: branch, commitSHA: sha(id),
                state: finished == nil ? .running : .completed, conclusion: conclusion,
                rawStatus: conclusion?.rawValue ?? "inProgress",
                startedAt: clock.date(hoursAgo: startedHoursAgo), finishedAt: finished,
                webURL: URL(string: "https://dev.azure.com/\(FakeCodeHostCatalog.azureOrganization)/Mobile/_build/results?buildId=\(id)"),
                workflowId: workflowId, title: title, author: author,
                // Azure DevOps numbers a run with its build id.
                runNumber: id, trigger: .push
            )
        }
        func job(_ id: String, run: CodePipelineRun, name: String, stage: String = "Deploy", conclusion: CodePipelineConclusion?,
                 startedHoursAgo: Double?, finishedHoursAgo: Double?, steps: [CodePipelineStep]) -> CodePipelineJob {
            // Not started: queued behind the stage before it.
            let started = startedHoursAgo != nil
            return CodePipelineJob(id: id, runId: run.id, name: name, stage: stage,
                                   state: !started ? .queued : finishedHoursAgo == nil ? .running : .completed, conclusion: conclusion,
                                   rawStatus: conclusion?.rawValue ?? (started ? "inProgress" : "pending"),
                                   startedAt: startedHoursAgo.map { clock.date(hoursAgo: $0) },
                                   finishedAt: finishedHoursAgo.map { clock.date(hoursAgo: $0) }, webURL: run.webURL, steps: steps,
                                   hold: started ? nil : .previousStage, isPlaceholder: started ? nil : true)
        }
        func step(_ number: Int, _ name: String, _ conclusion: CodePipelineConclusion?, state: CodePipelineState = .completed) -> CodePipelineStep {
            CodePipelineStep(number: number, name: name, state: state, conclusion: conclusion)
        }

        let live = run(runningRunId, name: "Deploy QA", workflowId: "31", branch: "deploy/qa/3.6.1", conclusion: nil,
                       startedHoursAgo: 0.1, durationHours: nil, title: "Charging history filters", author: "Jordan Avery")
        let ready = run(readyRunId, name: "Deploy QA", workflowId: "31", branch: "deploy/qa/3.6.0", conclusion: .succeeded,
                        startedHoursAgo: 0.7, durationHours: 0.35, title: "Bump version to 3.6.0", author: "Jordan Avery")
        let failed = run(failedRunId, name: "Deploy Production", workflowId: "32", branch: "deploy/prod/3.5.3", conclusion: .failed,
                         startedHoursAgo: 2.2, durationHours: 0.15, title: "Retry failed card payments", author: "Mateus Rocha")
        let jobs: [String: [CodePipelineJob]] = [
            // Azure DevOps stages: Build done, Test running, Deploy not
            // started (Today's live run card draws them).
            live.id: [
                job("8123-job-build", run: live, name: "Build", stage: "Build", conclusion: .succeeded, startedHoursAgo: 0.1,
                    finishedHoursAgo: 0.06,
                    steps: [step(1, "Checkout", .succeeded), step(2, "Build Amperia QA", .succeeded)]),
                job("8123-job-tests", run: live, name: "Run UI tests", stage: "Test", conclusion: nil, startedHoursAgo: 0.06,
                    finishedHoursAgo: nil,
                    steps: [step(1, "Boot simulator", .succeeded), step(2, "Run UI tests", nil, state: .running)]),
                job("8123-job-upload", run: live, name: "Archive and upload to TestFlight", stage: "Deploy", conclusion: nil,
                    startedHoursAgo: nil, finishedHoursAgo: nil, steps: [])
            ],
            ready.id: [
                job("8119-job-build", run: ready, name: "Build", conclusion: .succeeded, startedHoursAgo: 0.7, finishedHoursAgo: 0.5,
                    steps: [step(1, "Checkout", .succeeded), step(2, "Build Amperia QA", .succeeded)]),
                job("8119-job-upload", run: ready, name: "Archive and upload to TestFlight", conclusion: .succeeded,
                    startedHoursAgo: 0.5, finishedHoursAgo: 0.35,
                    steps: [step(1, "Archive", .succeeded), step(2, "Upload to App Store Connect", .succeeded)])
            ],
            failed.id: [
                job("8102-job-build", run: failed, name: "Build", conclusion: .succeeded, startedHoursAgo: 2.2, finishedHoursAgo: 2.12,
                    steps: [step(1, "Checkout", .succeeded), step(2, "Build Amperia", .succeeded)]),
                job(failedJobId, run: failed, name: "Sign and archive", conclusion: .failed, startedHoursAgo: 2.12, finishedHoursAgo: 2.05,
                    steps: [step(1, "Install certificates", .succeeded), step(2, "Archive", .failed),
                            step(3, "Upload to App Store Connect", .skipped)])
            ]
        ]
        let excerpt = """
        ▸ Signing Amperia.app (in target 'Amperia' from project 'Amperia')
        error: No profile for team 'NW7Q2K9L4M' matching 'Amperia App Store' found
        ** ARCHIVE FAILED **
        ##[error]Process completed with exit code 65.
        """
        return ([live, ready, failed], jobs, [failedJobId: excerpt])
    }

    // MARK: - Google Play

    static let playRunId = "42001-run-internal"
    static let playVersionCode = "4303"

    /// The deploy pipeline of Trailhead for Android that put 4.3.0 (4303)
    /// on the internal track.
    static func playRun(repository: CodeRepository, clock: FakeClock) -> CodePipelineRun {
        CodePipelineRun(
            id: playRunId, name: "Deploy Internal", branch: "deploy/internal", commitSHA: sha(playRunId),
            state: .completed, conclusion: .succeeded, rawStatus: "success",
            startedAt: clock.date(hoursAgo: 1.25), finishedAt: clock.date(hoursAgo: 0.9),
            webURL: repository.webURL?.appendingPathComponent("-/pipelines/\(playRunId)"),
            title: "Internal build 4.3.0 (4303)", author: "mateus-r", runNumber: "807", trigger: .push
        )
    }

    /// When each versionCode of Trailhead for Android was first seen on its
    /// track: every code at the first check two days ago, except 4303,
    /// first seen on the internal track 40 minutes ago (the delivery).
    static func trailheadVersionCodesSeen(clock: FakeClock) -> GooglePlayVersionCodesSeenCache {
        let app = FakeGooglePlayCatalog.trailhead
        let baseline = clock.date(daysAgo: 2)
        var tracks: [String: [GooglePlayVersionCodeSighting]] = [:]
        for track in app.tracks {
            for release in track.releases {
                for code in release.versionCodes {
                    let isDelivery = track.track == "internal" && code == playVersionCode
                    tracks[track.track, default: []].append(GooglePlayVersionCodeSighting(
                        versionCode: code, releaseName: release.name,
                        firstSeenAt: isDelivery ? clock.date(hoursAgo: 0.67) : baseline,
                        notSeenAt: isDelivery ? clock.date(hoursAgo: 0.75) : nil,
                        isBaseline: !isDelivery
                    ))
                }
            }
        }
        return GooglePlayVersionCodesSeenCache(
            accountId: FakeDataSeeder.AccountID.northwindGooglePlay, packageName: app.packageName,
            lastCheckedAt: clock.date(hoursAgo: 0.1), tracks: tracks
        )
    }

    // MARK: - Helpers

    private static func appSeed(id: String, name: String, bundleId: String, color: String, subtitle: String) -> FakeASCAppSeed {
        FakeASCAppSeed(
            id: id, name: name, bundleId: bundleId, sku: "NW-\(name.uppercased().replacingOccurrences(of: " ", with: "-"))",
            symbol: "bolt.car.fill", color: color, primaryCategory: "TRAVEL", secondaryCategory: "NAVIGATION",
            hasIPad: false,
            versions: [
                FakeASCVersionSeed(platform: "IOS", version: "3.5.2", state: "READY_FOR_SALE", createdDaysAgo: 9, build: "2032",
                                   submittedDaysAgo: 8)
            ],
            texts: [
                ("en-US", FakeASCLocalizedText(
                    name: name, subtitle: subtitle,
                    description: "Find a charger, start a session and pay from your phone. Amperia shows live availability, prices and charging speed for every station on the network.",
                    keywords: "ev,charging,electric,car,charger",
                    promotionalText: "Charging history now shows every session's cost.",
                    whatsNew: "• Charging history\n• Faster station map"))
            ],
            screenshotCaptions: ["Find a charger", "Start charging", "Pay in the app"],
            reviews: [
                FakeASCReviewSeed(rating: 5, title: "Works at every station", body: "Started a session in seconds and paid in the app.",
                                  nickname: "evdriver", territory: "USA", daysAgo: 2)
            ]
        )
    }

    private static func sha(_ seed: String) -> String {
        let value = UInt64(bitPattern: Int64(FakeAppStoreConnectCatalog.hash("delivery#\(seed)")))
        return String(format: "%016llx%016llx", value, value &* 31).prefix(40).description
    }
}
#endif
