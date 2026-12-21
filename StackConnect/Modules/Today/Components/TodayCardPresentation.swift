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
    /// What the footer names before the time: the provider, or the
    /// repository of a comments card.
    private(set) var footerLabel: String
    /// What the footer adds after the time ("3 new comments", "4 pushes").
    private(set) var footerNote: String?
    /// A line about another card's cause ("May be related to the 2.5.9
    /// crash spike").
    let hint: String?

    init(card: TodayCard) {
        providerName = card.source.provider.displayName
        date = card.date == .distantPast ? nil : card.date
        footerLabel = providerName
        footerNote = nil
        hint = card.hint.map(Self.hintText)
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
        case .pullRequestComments(let item):
            let target = item.target
            leading = .codeHost(target.repository.host)
            title = Self.commentedLine(author: item.latest?.author, reference: target.repository.host.pullRequestReference(target.number))
            let excerpt = item.latest.map { Self.singleLine($0.body) }
            if let pullTitle = target.title, !pullTitle.isEmpty {
                subtitle = pullTitle
                detail = excerpt
            } else {
                subtitle = excerpt ?? ""
                detail = nil
            }
            tint = .indigo
            platform = nil
            progress = nil
            footerLabel = target.repository.name
            if item.comments.count > 1 {
                footerNote = Self.newComments(item.comments.count)
            }
        case .codeActivity(let item):
            leading = .codeHost(item.repository.host)
            title = item.repository.name
            subtitle = Self.activityLine(item)
            detail = item.event.title.flatMap { $0.isEmpty ? nil : Self.singleLine($0) }
            tint = Self.tint(item.event.kind)
            platform = nil
            progress = nil
            if item.event.kind == .push, item.count > 1 {
                footerNote = Self.pushes(item.count)
            }
        case .delivery(let delivery):
            leading = TodayDeliveryPresentation.leading(delivery)
            title = TodayDeliveryPresentation.title(delivery)
            subtitle = TodayDeliveryPresentation.statusLine(delivery, now: card.date)
            detail = nil
            tint = TodayDeliveryPresentation.tint(delivery.state)
            platform = nil
            progress = nil
            footerLabel = delivery.repository.name
        case .certificateExpiry(let item):
            let urgent = item.isExpired || item.daysLeft <= CertificatesTodayProvider.urgentDays
            leading = .symbol("checkmark.seal.fill", urgent ? .red : .orange)
            title = item.certificate.displayName.isEmpty ? item.certificate.name : item.certificate.displayName
            subtitle = [Self.expiryLine(item), item.dependentProfiles > 0 ? Self.dependentsLine(item.dependentProfiles) : nil]
                .compactMap { $0 }.joined(separator: " · ")
            detail = item.dependentProfileNames.isEmpty ? item.certificate.typeDisplayName
                : item.dependentProfileNames.prefix(3).joined(separator: ", ")
            tint = urgent ? .red : .orange
            platform = nil
            progress = nil
        case .crashSpike(let item):
            leading = .symbol("flame.fill", .red)
            title = item.projectName
            subtitle = Self.crashSpikeLine(item.spike)
            detail = Self.crashSpikeDetail(item.spike)
            tint = .red
            platform = item.platform
            progress = nil
        case .signInRequired(let item):
            leading = .symbol("person.crop.circle.badge.exclamationmark", .red)
            title = TodaySignInCopy.title(item.accountName)
            subtitle = TodaySignInCopy.reason(item)
            detail = nil
            tint = .red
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

    // MARK: Certificates

    /// "Expires in 9 days", "Expires today", "Expired 3 days ago".
    static func expiryLine(_ item: TodayCertificateExpiry) -> String {
        let days = abs(item.daysLeft)
        if item.isExpired {
            if days == 0 {
                return String(localized: "today.certificate.expiredToday", defaultValue: "Expired today",
                              comment: "Today Needs attention card: an App Store Connect certificate expired today.")
            }
            return String(localized: "today.certificate.expiredAgo", defaultValue: "Expired \(days) days ago",
                          comment: "Today Needs attention card: an App Store Connect certificate expired. The argument is a number of days (1 or more).")
        }
        if days == 0 {
            return String(localized: "today.certificate.expiresToday", defaultValue: "Expires today",
                          comment: "Today Needs attention card: an App Store Connect certificate expires today.")
        }
        return String(localized: "today.certificate.expiresIn", defaultValue: "Expires in \(days) days",
                      comment: "Today Needs attention card: an App Store Connect certificate expires soon. The argument is a number of days (1 or more).")
    }

    /// "2 profiles depend on it".
    static func dependentsLine(_ count: Int) -> String {
        String(localized: "today.certificate.dependents", defaultValue: "\(count) profiles depend on it",
               comment: "Today Needs attention card: how many provisioning profiles are signed with the expiring certificate. The argument is a number (1 or more).")
    }

    // MARK: Hints

    static func hintText(_ hint: TodayCardHint) -> String {
        switch hint {
        case .relatedCrashSpike(let appVersion):
            return TodayCopy.relatedCrashSpike(appVersion: appVersion)
        }
    }

    // MARK: Crash spikes

    /// "Crashes 3× higher in 2.5.9 · 120 users affected".
    static func crashSpikeLine(_ spike: CrashSpike) -> String {
        let version = spike.appVersion
        let headline: String
        if let ratio = spike.ratio {
            // "3×", "2.5×": one decimal below 3.
            let rounded = (ratio * 10).rounded() / 10
            let times = rounded.formatted(.number.precision(.fractionLength(rounded >= 3 ? 0 : 1)))
            headline = String(localized: "today.crashSpike.higher", defaultValue: "Crashes \(times)× higher in \(version)",
                              comment: "Today Needs attention card: users of an app version crash more than on the version before. Arguments: how many times more (e.g. 3 or 2.5); the app version, e.g. 2.5.9.")
        } else {
            headline = String(localized: "today.crashSpike.started", defaultValue: "Crash spike in \(version)",
                              comment: "Today Needs attention card: users of an app version crash while the version before had no crash. The argument is the app version, e.g. 2.5.9.")
        }
        let affected = spike.affectedUsers
        let users = String(localized: "today.crashSpike.affected", defaultValue: "\(affected) users affected",
                           comment: "Today crash spike card: how many users of the version crashed in the last 7 days. The argument is a number.")
        return "\(headline) · \(users)"
    }

    /// "Crash-free users 96.1 %, 99.4 % in 2.5.8".
    static func crashSpikeDetail(_ spike: CrashSpike) -> String {
        let rate = spike.crashFreeRate.formatted(.percent.precision(.fractionLength(0...1)))
        let baseline = spike.baselineCrashFreeRate.formatted(.percent.precision(.fractionLength(0...1)))
        if let version = spike.baselineVersion {
            return String(localized: "today.crashSpike.detailVersion", defaultValue: "Crash-free users \(rate), \(baseline) in \(version)",
                          comment: "Today crash spike card: the version's crash-free users, then the previous version's. Arguments: two percentages and the previous version, e.g. 2.5.8.")
        }
        return String(localized: "today.crashSpike.detailOthers", defaultValue: "Crash-free users \(rate), \(baseline) on other versions",
                      comment: "Today crash spike card: the version's crash-free users, then the other versions' together. Arguments: two percentages.")
    }

    // MARK: Comments and activity

    /// "ana commented on #42".
    static func commentedLine(author: String?, reference: String) -> String {
        let author = author ?? TodayCopy.someone
        return String(localized: "today.comments.title", defaultValue: "\(author) commented on \(reference)",
                      comment: "Today Activity card: someone commented on a pull / merge request. Arguments: a login or name; the request's number, e.g. #42 or !42.")
    }

    /// "3 new comments".
    static func newComments(_ count: Int) -> String {
        String(localized: "today.comments.newCount", defaultValue: "\(count) new comments",
               comment: "Today Activity card footer: how many recent comments the pull request has. The argument is a number (2 or more).")
    }

    /// "4 pushes".
    static func pushes(_ count: Int) -> String {
        String(localized: "today.activity.pushes", defaultValue: "\(count) pushes",
               comment: "Today Activity card footer: how many pushes of the same person to the same branch the card stands for. The argument is a number (2 or more).")
    }

    /// "ana pushed 3 commits to main", "bo merged #42", "ana published v2.0.0"…
    static func activityLine(_ item: TodayCodeActivity) -> String {
        let event = item.event
        let actor = event.actor ?? TodayCopy.someone
        let reference = event.number.map(item.repository.host.pullRequestReference) ?? ""
        let ref = event.ref ?? ""
        switch event.kind {
        case .push:
            if let commits = event.commitCount, commits > 1, item.count == 1 {
                return String(localized: "today.activity.pushCommits", defaultValue: "\(actor) pushed \(commits) commits to \(ref)",
                              comment: "Today Activity card: commits pushed to a branch. Arguments: a login or name; the number of commits (2 or more); the branch.")
            }
            return String(localized: "today.activity.push", defaultValue: "\(actor) pushed to \(ref)",
                          comment: "Today Activity card: someone pushed to a branch. Arguments: a login or name; the branch.")
        case .merge:
            return String(localized: "today.activity.merge", defaultValue: "\(actor) merged \(reference)",
                          comment: "Today Activity card: a pull / merge request was merged. Arguments: a login or name; its number, e.g. #42 or !42.")
        case .pullRequestOpened:
            return String(localized: "today.activity.opened", defaultValue: "\(actor) opened \(reference)",
                          comment: "Today Activity card: a pull / merge request was opened. Arguments: a login or name; its number, e.g. #42 or !42.")
        case .tag:
            return String(localized: "today.activity.tag", defaultValue: "\(actor) pushed tag \(ref)",
                          comment: "Today Activity card: a tag was pushed. Arguments: a login or name; the tag, e.g. v3.2.0.")
        case .release:
            return String(localized: "today.activity.release", defaultValue: "\(actor) published \(ref)",
                          comment: "Today Activity card: a release was published. Arguments: a login or name; the release's tag, e.g. v3.2.0.")
        case .comment:
            return commentedLine(author: event.actor, reference: reference)
        }
    }

    static func tint(_ kind: CodeActivityKind) -> Color {
        switch kind {
        case .push:              return .blue
        case .merge:             return .purple
        case .pullRequestOpened: return .green
        case .tag, .release:     return .purple
        case .comment:           return .indigo
        }
    }

    /// `text` on one line (a comment's line breaks become spaces).
    static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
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

    /// What VoiceOver reads after a tile's title: "1,284, Last 7 days" (a
    /// caption on two lines reads as one).
    static func accessibilityValue(value: String, caption: String) -> String {
        ([value] + caption.split(separator: "\n").map(String.init)).filter { !$0.isEmpty }.joined(separator: ", ")
    }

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

// MARK: - Sign in again

/// Needs attention's "Sign in again" card. Names the Apple ID only with
/// flag `appleIdSignIn` ON (`TodaySignInRequired.namesAppleId`).
enum TodaySignInCopy {

    static func title(_ accountName: String) -> String {
        String(localized: "today.signIn.title", defaultValue: "Sign in again to \(accountName)",
               comment: "Now Needs attention card: an account must sign in again before it can sync. The argument is the account's name.")
    }

    static func reason(_ item: TodaySignInRequired) -> String {
        switch (item.reason, item.login) {
        case (.expired, .google):
            return String(localized: "today.signIn.googleExpired", defaultValue: "Google sign-in expired",
                          comment: "Now Needs attention card: why the account must sign in again (its Google sign-in expired).")
        case (.expired, .appleId) where item.namesAppleId:
            return String(localized: "today.signIn.appleIdExpired", defaultValue: "The Apple ID session expired",
                          comment: "Now Needs attention card: why the account must sign in again (its Apple ID session expired).")
        case (.expired, .appleId):
            return String(localized: "today.signIn.expired", defaultValue: "The sign-in expired",
                          comment: "Now Needs attention card: why the account must sign in again (its sign-in expired).")
        case (.missingLogin, .google):
            return String(localized: "today.signIn.googleMissing", defaultValue: "Sign in with Google again to reconnect",
                          comment: "Now Needs attention card: the account has no Google sign-in on this device (e.g. restored from a backup).")
        case (.missingLogin, .appleId) where item.namesAppleId:
            return String(localized: "today.signIn.appleIdMissing", defaultValue: "Sign in with your Apple ID again to reconnect",
                          comment: "Now Needs attention card: the account has no Apple ID sign-in on this device (e.g. restored from a backup).")
        case (.missingLogin, .appleId):
            return String(localized: "today.signIn.missing", defaultValue: "Sign in again to reconnect",
                          comment: "Now Needs attention card: the account has no sign-in on this device (e.g. restored from a backup).")
        }
    }
}
