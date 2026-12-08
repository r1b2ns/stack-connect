import SwiftUI

/// How an event card (Live, Needs attention, Activity) reads: the View-layer
/// mapping of `TodayCardContent` to texts, glyphs and colours.
struct TodayCardPresentation {

    enum Leading: Equatable {
        case appIcon(URL?)
        case symbol(String, Color)
        /// "GH" / "GL" / "Az" on the host's colour.
        case codeHost(CodeHostKind)
    }

    let leading: Leading
    let title: String
    let subtitle: String
    /// A third line (version, review excerpt), when there is one.
    let detail: String?
    let tint: Color
    let platform: DashboardPlatform?
    let progress: DashboardProgress?
    let providerName: String
    /// `nil` for undated cards (Google Play lists no dates).
    let date: Date?

    init(card: TodayCard) {
        providerName = card.source.provider.displayName
        date = card.date == .distantPast ? nil : card.date
        switch card.content {
        case .release(_, let entry):
            leading = .appIcon(entry.iconURL)
            title = entry.name
            subtitle = entry.statusText
            detail = entry.versionText
            tint = entry.statusColor.color
            platform = entry.platform
            progress = entry.progress
        case .testFlightBuild(let build):
            leading = .appIcon(build.iconUrl.flatMap(URL.init(string:)))
            title = build.appName
            let label = Self.buildLabel(build)
            switch build.state {
            case .processing:
                subtitle = String(localized: "today.testflight.processing", defaultValue: "TestFlight · Processing build \(label)",
                                  comment: "Today card: a TestFlight build is processing. The argument is the version and build number, e.g. 2.5.0 (412).")
                tint = .orange
            case .ready:
                subtitle = String(localized: "today.testflight.ready", defaultValue: "TestFlight · Build \(label) ready to test",
                                  comment: "Today card: a TestFlight build finished processing and can be tested. The argument is the version and build number.")
                tint = .green
            case .failed:
                subtitle = String(localized: "today.testflight.failed", defaultValue: "TestFlight · Build \(label) failed processing",
                                  comment: "Today card: a TestFlight build failed processing. The argument is the version and build number.")
                tint = .red
            }
            detail = nil
            platform = build.platform
            progress = nil
        case .review(let row):
            leading = .appIcon(row.iconURL)
            title = row.appName
            subtitle = String(localized: "today.review.lowRating", defaultValue: "Low rating without a reply",
                              comment: "Today Needs attention card: a 1 or 2 star customer review nobody replied to.")
            detail = [row.review.title, row.review.body].compactMap { $0 }.first { !$0.isEmpty }
            tint = .red
            platform = row.platform
            progress = nil
        case .remoteConfigPublished(let publish):
            leading = .symbol("slider.horizontal.3", .orange)
            title = publish.projectName
            if let version = publish.versionNumber {
                subtitle = String(localized: "today.remoteConfig.published", defaultValue: "Remote Config published · version \(version)",
                                  comment: "Today Activity card: a Firebase Remote Config template was published. The argument is its version number.")
            } else {
                subtitle = String(localized: "today.remoteConfig.publishedNoVersion", defaultValue: "Remote Config published",
                                  comment: "Today Activity card: a Firebase Remote Config template was published (version unknown).")
            }
            detail = nil
            tint = .orange
            platform = nil
            progress = nil
        case .pipelineRun(let item):
            leading = .codeHost(item.repository.host)
            title = item.repository.name
            subtitle = Self.runLine(item.run)
            detail = [item.run.title, item.run.author].compactMap { $0 }.joined(separator: " · ")
            tint = item.run.status.color
            platform = nil
            progress = nil
        case .codeTag(let item):
            leading = .codeHost(item.repository.host)
            title = item.repository.name
            let name = item.tag.name
            subtitle = String(localized: "today.tag.new", defaultValue: "New tag \(name)",
                              comment: "Today Activity card: a tag appeared on a watched repository. The argument is the tag's name, e.g. v3.2.0.")
            detail = nil
            tint = .purple
            platform = nil
            progress = nil
        case .metric(let metric):
            leading = .symbol(TodayMetricPresentation(metric: metric).systemImage, .accentColor)
            title = TodayMetricPresentation(metric: metric).title
            subtitle = TodayMetricPresentation(metric: metric).value
            detail = nil
            tint = .accentColor
            platform = nil
            progress = nil
        }
    }

    /// "Failed · Tests on main": the status, the workflow and the branch.
    static func runLine(_ run: CodePipelineRun) -> String {
        let status = run.status.title
        let workflow = run.name ?? PipelineRunDetailCopy.untitled
        guard let branch = run.branch else {
            return String(localized: "today.pipeline.statusNoBranch", defaultValue: "\(status) · \(workflow)",
                          comment: "Today card of a CI run without a branch. Arguments: the status (Running, Failed, Passed…) and the workflow's name.")
        }
        return String(localized: "today.pipeline.status", defaultValue: "\(status) · \(workflow) on \(branch)",
                      comment: "Today card of a CI run. Arguments: the status (Running, Failed, Passed…), the workflow's name and the branch.")
    }

    /// "2.5.0 (412)", or whichever part is known.
    private static func buildLabel(_ build: TodayTestFlightBuild) -> String {
        switch (build.version, build.buildNumber) {
        case let (version?, number?): return "\(version) (\(number))"
        case let (version?, nil):     return version
        case let (nil, number?):      return number
        case (nil, nil):              return ""
        }
    }
}

/// How a numbers tile reads.
struct TodayMetricPresentation {

    let metric: TodayMetric

    var title: String {
        switch metric.kind {
        case .downloads:
            return String(localized: "today.metric.downloads", defaultValue: "Downloads", comment: "Today numbers tile: App Store first-time downloads.")
        case .averageRating:
            return String(localized: "today.metric.averageRating", defaultValue: "Average rating", comment: "Today numbers tile: average star rating of the synced reviews of both stores.")
        case .activeNow:
            return String(localized: "today.metric.activeNow", defaultValue: "Active now", comment: "Today numbers tile: Firebase users in the last 30 minutes.")
        case .users:
            return String(localized: "today.metric.users", defaultValue: "Users", comment: "Today numbers tile: Firebase active users over 7 days.")
        case .crashFreeUsers:
            return String(localized: "today.metric.crashFree", defaultValue: "Crash-free users", comment: "Today numbers tile: share of Firebase users without a crash.")
        case .openPullRequests:
            return String(localized: "today.metric.openPullRequests", defaultValue: "Open PRs", comment: "Today numbers tile: open pull / merge requests of the watched repositories (GitHub, GitLab, Azure DevOps). Keep it short.")
        case .pipelines:
            return String(localized: "today.metric.pipelines", defaultValue: "Pipelines", comment: "Today numbers tile: CI runs of the watched repositories in the last 24 hours.")
        }
    }

    /// The period, and for a Firebase number its project.
    var caption: String {
        let period: String
        switch metric.kind {
        case .downloads, .users:
            period = String(localized: "today.period.7days", defaultValue: "Last 7 days", comment: "Today numbers tile caption: the number covers the last 7 days.")
        case .activeNow:
            period = String(localized: "today.period.30minutes", defaultValue: "Last 30 minutes", comment: "Today numbers tile caption: the number covers the last 30 minutes.")
        case .crashFreeUsers:
            period = String(localized: "today.period.30days", defaultValue: "Last 30 days", comment: "Today numbers tile caption: the number covers the last 30 days.")
        case .openPullRequests:
            if case .awaitingReview(let count)? = metric.breakdown, count > 0 {
                return String(localized: "today.metric.awaitingReview", defaultValue: "\(count) awaiting your review",
                              comment: "Today Open PRs tile caption: how many open pull requests ask the user to review. The argument is a number.")
            }
            return String(localized: "today.metric.watchedRepositories", defaultValue: "Watched repositories",
                          comment: "Today Open PRs tile caption: the number covers the repositories Today watches.")
        case .pipelines:
            period = String(localized: "today.period.24hours", defaultValue: "Last 24 hours", comment: "Today numbers tile caption: the number covers the last 24 hours.")
            if case .pipelines(let succeeded, let failed, let running)? = metric.breakdown {
                let outcomes = String(localized: "today.metric.pipelineBreakdown", defaultValue: "\(succeeded) passed · \(failed) failed · \(running) running",
                                      comment: "Today Pipelines tile caption: CI runs of the last 24 hours by outcome. Arguments: numbers of passed, failed and running runs.")
                return "\(outcomes)\n\(period)"
            }
        case .averageRating:
            period = String(localized: "today.metric.syncedReviews", defaultValue: "From synced reviews", comment: "Today Average rating tile caption: the average comes from the reviews synced to the device, not the store's all-time rating.")
        }
        guard let scope = metric.scope else { return period }
        return "\(scope) · \(period)"
    }

    var value: String {
        switch metric.kind {
        case .downloads, .activeNow, .users, .openPullRequests, .pipelines:
            return Int(metric.value.rounded()).formatted(.number.notation(.compactName))
        case .averageRating:
            return metric.value.formatted(.number.precision(.fractionLength(1)))
        case .crashFreeUsers:
            return metric.value.formatted(.percent.precision(.fractionLength(0...1)))
        }
    }

    var systemImage: String {
        switch metric.kind {
        case .downloads:      return "arrow.down.circle.fill"
        case .averageRating:  return "star.fill"
        case .activeNow:      return "dot.radiowaves.left.and.right"
        case .users:          return "person.2.fill"
        case .crashFreeUsers: return "checkmark.shield.fill"
        case .openPullRequests: return "arrow.triangle.pull"
        case .pipelines:      return "gearshape.2.fill"
        }
    }

    var tint: Color {
        switch metric.kind {
        case .downloads:      return .blue
        case .averageRating:  return .yellow
        case .activeNow:      return .blue
        case .users:          return .purple
        case .crashFreeUsers: return CrashFreeLevel(rate: metric.value) == .critical ? .red : .green
        case .openPullRequests: return .indigo
        case .pipelines:
            if case .pipelines(_, let failed, _)? = metric.breakdown, failed > 0 { return .red }
            return .green
        }
    }
}

/// Section titles.
extension TodaySection {
    var title: String {
        switch self {
        case .live:
            return String(localized: "today.section.live", defaultValue: "Live", comment: "Today section: things happening right now (versions in review, rollouts, builds processing).")
        case .attention:
            return String(localized: "today.section.attention", defaultValue: "Needs Attention", comment: "Today section: things the user should act on (rejections, low ratings, failed builds).")
        case .numbers:
            return String(localized: "today.section.numbers", defaultValue: "Numbers", comment: "Today section: the key metrics of the accounts (downloads, rating, users).")
        case .activity:
            return String(localized: "today.section.activity", defaultValue: "Activity", comment: "Today section: recent events (TestFlight builds ready, Remote Config publishes).")
        case .reviews:
            return String(localized: "today.section.reviews", defaultValue: "New Reviews", comment: "Today section: new customer reviews of both stores.")
        }
    }

    var systemImage: String {
        switch self {
        case .live:      return "dot.radiowaves.left.and.right"
        case .attention: return "exclamationmark.triangle.fill"
        case .numbers:   return "chart.bar.fill"
        case .activity:  return "clock.arrow.circlepath"
        case .reviews:   return "star.bubble.fill"
        }
    }

    var tint: Color {
        switch self {
        case .live:      return .blue
        case .attention: return .orange
        case .numbers:   return .purple
        case .activity:  return .teal
        case .reviews:   return .yellow
        }
    }

    /// The accessibility identifier of the section (UI tests).
    var identifier: String { "today.section.\(analyticsValue)" }
}
