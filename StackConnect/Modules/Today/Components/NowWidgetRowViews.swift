import SwiftUI

// MARK: - Rows

/// The rows of a Phase D list widget in one card, separated by hairlines
/// (Now's widget, its gallery preview and its full list). Each row is one
/// button.
struct NowWidgetRowsView: View {

    let rows: [NowWidgetRow]
    var onOpen: (NowWidgetRow) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().padding(.leading, 14)
                }
                NowWidgetRowView(row: row) { onOpen(row) }
            }
        }
        .stackSurface(padding: 0)
    }
}

/// One row: what the kind's presentation says, as one button.
struct NowWidgetRowView: View {

    let row: NowWidgetRow
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        Button(action: action) {
            buildContent()
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("now.row.\(row.id)")
    }

    @ViewBuilder
    private func buildContent() -> some View {
        switch row.content {
        case .release(let item):
            buildRelease(item)
        case .betaFeedback(let item):
            buildFeedback(item)
        case .projectFact(let fact):
            NowWidgetLineView(title: NowProjectFactCopy.title(fact), trailing: NowProjectFactCopy.trailing(fact),
                              trailingTint: NowProjectFactCopy.tint(fact), subtitle: NowProjectFactCopy.subtitle(fact))
        case .pipelineHealth(let item):
            NowWidgetLineView(title: item.repository.name, isPrivate: item.repository.visibility != .public,
                              trailing: NowRunStatusCopy.status(item.latest), trailingTint: NowRunStatusCopy.tint(item.latest),
                              subtitle: NowPipelinesHealthCopy.subtitle(item)) {
                if !item.strip.isEmpty {
                    NowRunStripView(statuses: item.strip)
                }
            }
        case .pullRequest(let item):
            NowWidgetLineView(title: NowPullRequestCopy.title(item), isPrivate: item.repository.visibility != .public,
                              trailing: NowPullRequestCopy.trailing(item), trailingTint: NowPullRequestCopy.tint(item),
                              subtitle: NowPullRequestCopy.subtitle(item))
        case .expiration(let item):
            NowWidgetLineView(title: NowExpirationCopy.title(item), trailing: NowExpirationCopy.date(item),
                              trailingTint: NowExpirationCopy.tint(item), subtitle: NowExpirationCopy.subtitle(item))
        case .pipelineRun(let item):
            NowWidgetLineView(title: item.repository.name, isPrivate: item.repository.visibility != .public,
                              trailing: NowRunStatusCopy.status(item.run.status), trailingTint: NowRunStatusCopy.tint(item.run.status),
                              subtitle: NowPipelineRunCopy.subtitle(item))
        }
    }

    // MARK: Beta feedback

    private func buildFeedback(_ item: NowBetaFeedbackItem) -> some View {
        let isCrash = item.feedback.kind == .crash
        return HStack(alignment: .top, spacing: 12) {
            StackIconTile(systemName: item.feedback.kind.icon, color: isCrash ? .red : .purple, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(NowBetaFeedbackCopy.title(item))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(isLarge ? 3 : 1)
                    if let platform = item.platform {
                        StackPlatformGlyphView(platform: platform)
                    }
                    Spacer(minLength: 0)
                    if let date = item.feedback.createdDate {
                        Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Text(NowBetaFeedbackCopy.subtitle(item))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(isLarge ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Release radar

    private func buildRelease(_ item: NowReleaseRadarItem) -> some View {
        let entry = item.entry
        let title = NowReleaseRadarCopy.title(entry)
        return HStack(alignment: .top, spacing: 12) {
            HomeAppIconView(url: entry.iconURL, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(isLarge ? 3 : 1)
                    if let platform = entry.platform {
                        StackPlatformGlyphView(platform: platform)
                    }
                    Spacer(minLength: 0)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(NowReleaseRadarCopy.tint(item))
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(entry.statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(isLarge ? 4 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let progress = entry.progress {
                    HomeDashboardProgressView(progress: progress)
                        .padding(.top, 2)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NowReleaseRadarCopy.accessibilityLabel(item)))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Line

/// The line most Phase D rows share (prototype `Widget.dc.html`): a title
/// (with a lock for a private repository, a platform chip), a coloured
/// value at the end, a secondary line, and an optional accessory under it
/// (a progress bar, a run strip). One VoiceOver element.
struct NowWidgetLineView<Accessory: View>: View {

    let title: String
    var isPrivate = false
    var platform: DashboardPlatform?
    var trailing: String?
    var trailingTint: Color = .secondary
    var subtitle: String?
    private let accessory: Accessory

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(title: String, isPrivate: Bool = false, platform: DashboardPlatform? = nil, trailing: String? = nil,
         trailingTint: Color = .secondary, subtitle: String? = nil, @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.isPrivate = isPrivate
        self.platform = platform
        self.trailing = trailing
        self.trailingTint = trailingTint
        self.subtitle = subtitle
        self.accessory = accessory()
    }

    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(isLarge ? 3 : 1)
                if isPrivate {
                    NowPrivateLockView()
                }
                if let platform {
                    StackPlatformGlyphView(platform: platform)
                }
                Spacer(minLength: 8)
                if let trailing, !trailing.isEmpty {
                    Text(trailing)
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(trailingTint)
                        .lineLimit(1)
                        .layoutPriority(1)
                }
            }
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(isLarge ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            accessory
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

extension NowWidgetLineView where Accessory == EmptyView {

    init(title: String, isPrivate: Bool = false, platform: DashboardPlatform? = nil, trailing: String? = nil,
         trailingTint: Color = .secondary, subtitle: String? = nil) {
        self.init(title: title, isPrivate: isPrivate, platform: platform, trailing: trailing, trailingTint: trailingTint,
                  subtitle: subtitle) { EmptyView() }
    }
}

/// The lock after a private repository's name.
struct NowPrivateLockView: View {

    var body: some View {
        Image(systemName: "lock.fill")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .accessibilityLabel(Text(NowWidgetRowCopy.privateRepository))
    }
}

/// A repository's latest runs as a strip of small bars, oldest first: green
/// passed, red failed, grey otherwise. Part of its row (no own VoiceOver
/// element: the row's text says the pass rate).
struct NowRunStripView: View {

    let statuses: [CodePipelineStatus]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(statuses.enumerated()), id: \.offset) { _, status in
                RoundedRectangle(cornerRadius: 2)
                    .fill(NowRunStatusCopy.tint(status))
                    .frame(height: 8)
                    .frame(maxWidth: 28)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityHidden(true)
    }
}

// MARK: - Copy

enum NowWidgetRowCopy {

    static var privateRepository: String {
        String(localized: "now.row.private", defaultValue: "Private repository",
               comment: "Now: VoiceOver label of the lock shown after the name of a private code repository.")
    }
}

enum NowProjectFactCopy {

    static func title(_ fact: NowProjectFact) -> String {
        switch fact {
        case .version:
            return String(localized: "now.project.version", defaultValue: "Current Version",
                          comment: "Now, Project Spotlight widget: title of the row with the project's app versions in review, rolling out or live.")
        case .pipelines:
            return String(localized: "now.project.pipelines", defaultValue: "CI/CD",
                          comment: "Now, Project Spotlight widget: title of the row with the project's repositories' CI/CD runs.")
        case .reviews:
            return String(localized: "now.project.reviews", defaultValue: "Reviews",
                          comment: "Now, Project Spotlight widget: title of the row with the project's apps' customer reviews.")
        }
    }

    /// "iOS 2.6.1: In Review · Android 2.6.1: Rolling out 20%".
    static func subtitle(_ fact: NowProjectFact) -> String {
        switch fact {
        case .version(let releases):
            guard !releases.isEmpty else {
                return String(localized: "now.project.version.none", defaultValue: "No version waiting for review, in review or rolling out.",
                              comment: "Now, Project Spotlight widget: the project's apps have no version on the move in the stores.")
            }
            return releases.prefix(3).map { item in
                let name = [item.entry.platform?.displayName, item.entry.versionText].compactMap { $0 }.joined(separator: " ")
                return name.isEmpty ? item.entry.statusText : "\(name): \(item.entry.statusText)"
            }
            .joined(separator: " · ")
        case .pipelines(let running, let failed, let passed, _):
            guard running + failed + passed > 0 else {
                return String(localized: "now.project.pipelines.none", defaultValue: "No runs in the last 24 hours.",
                              comment: "Now, Project Spotlight widget: the project's repositories had no CI/CD run in the last 24 hours.")
            }
            return String(localized: "now.project.pipelines.counts", defaultValue: "Running: \(running) · Failed: \(failed) · Passed: \(passed)",
                          comment: "Now, Project Spotlight widget: the project's CI/CD runs live now, then the latest run of each workflow of the last 24 hours that failed and that passed. Arguments: three numbers.")
        case .reviews(let average, let count, let unreplied):
            guard count > 0 else {
                return String(localized: "now.project.reviews.none", defaultValue: "No reviews synced yet.",
                              comment: "Now, Project Spotlight widget: the project's apps have no customer review synced yet.")
            }
            let rating = average.map(rating) ?? "–"
            return String(localized: "now.project.reviews.summary", defaultValue: "Average \(rating) · Without a reply: \(unreplied)",
                          comment: "Now, Project Spotlight widget: the average rating of the project's synced reviews, then how many have no reply. Arguments: a rating such as 4.6, then a number.")
        }
    }

    /// "4.6 ★", "Failing", "Passing"…
    static func trailing(_ fact: NowProjectFact) -> String? {
        switch fact {
        case .version:
            return nil
        case .pipelines(let running, let failed, let passed, _):
            if failed > 0 {
                return String(localized: "now.project.pipelines.failing", defaultValue: "Failing",
                              comment: "Now, Project Spotlight widget: a run of the project's repositories failed.")
            }
            if running > 0 {
                return String(localized: "now.project.pipelines.running", defaultValue: "Running",
                              comment: "Now, Project Spotlight widget: a run of the project's repositories is running.")
            }
            guard passed > 0 else { return nil }
            return String(localized: "now.project.pipelines.passing", defaultValue: "Passing",
                          comment: "Now, Project Spotlight widget: every recent run of the project's repositories passed.")
        case .reviews(let average, _, _):
            return average.map { "\(rating($0)) ★" }
        }
    }

    static func tint(_ fact: NowProjectFact) -> Color {
        switch fact {
        case .version:
            return .secondary
        case .pipelines(let running, let failed, _, _):
            return failed > 0 ? .red : (running > 0 ? .blue : .green)
        case .reviews:
            return .orange
        }
    }

    /// "4.6".
    static func rating(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(.app))
    }
}

enum NowRunStatusCopy {

    /// A run's status in one word.
    static func status(_ status: CodePipelineStatus) -> String {
        switch status {
        case .queued:
            return String(localized: "now.run.queued", defaultValue: "Queued",
                          comment: "Now, a CI/CD run waiting to start.")
        case .running:
            return String(localized: "now.run.running", defaultValue: "Running",
                          comment: "Now, a CI/CD run in progress.")
        case .succeeded:
            return String(localized: "now.run.passed", defaultValue: "Passed",
                          comment: "Now, a CI/CD run that succeeded.")
        case .failed:
            return String(localized: "now.run.failed", defaultValue: "Failed",
                          comment: "Now, a CI/CD run that failed.")
        case .cancelled:
            return String(localized: "now.run.cancelled", defaultValue: "Cancelled",
                          comment: "Now, a CI/CD run that was cancelled.")
        case .skipped, .neutral:
            return String(localized: "now.run.skipped", defaultValue: "Skipped",
                          comment: "Now, a CI/CD run that was skipped or ended without a result.")
        }
    }

    static func tint(_ status: CodePipelineStatus) -> Color {
        switch status {
        case .succeeded:          return .green
        case .failed:             return .red
        case .running:            return .blue
        case .queued, .cancelled, .skipped, .neutral: return Color(.systemGray3)
        }
    }
}

enum NowPipelinesHealthCopy {

    /// "main · 90% passed · GitHub", the branch left out when the strip
    /// mixes every branch.
    static func subtitle(_ item: NowPipelineHealthItem) -> String {
        var parts: [String] = []
        if let branch = item.branch, !branch.isEmpty { parts.append(branch) }
        if let rate = item.passRate {
            let percent = rate.formatted(.percent.precision(.fractionLength(0)).locale(.app))
            parts.append(String(localized: "now.pipelines.passRate", defaultValue: "\(percent) passed",
                                comment: "Now, CI/CD Health widget: the share of a repository's latest runs that passed. The argument is a percentage such as 90%."))
        }
        parts.append(item.repository.host.displayName)
        return parts.joined(separator: " · ")
    }
}

enum NowPipelineRunCopy {

    /// "Build · main · 2 hr ago": the workflow, the branch and when it
    /// started, each left out when unknown.
    static func subtitle(_ item: NowPipelineRunItem) -> String {
        var parts: [String] = []
        if let name = item.run.name, !name.isEmpty { parts.append(name) }
        if let branch = item.run.branch, !branch.isEmpty { parts.append(branch) }
        parts.append(item.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(.app)))
        return parts.joined(separator: " · ")
    }
}

enum NowPullRequestCopy {

    /// "#212 Fix login with passkey" ("!88 …" on GitLab).
    static func title(_ item: NowPullRequestItem) -> String {
        "\(item.repository.host.pullRequestReference(item.pull.number)) \(item.pull.title)"
    }

    /// "To Review", "Draft", else how long it has been open.
    static func trailing(_ item: NowPullRequestItem) -> String? {
        if item.role == .reviewRequested {
            return String(localized: "now.pullRequest.toReview", defaultValue: "To Review",
                          comment: "Now, Pull Requests widget: a pull request the user is asked to review.")
        }
        if item.pull.isDraft {
            return String(localized: "now.pullRequest.draft", defaultValue: "Draft",
                          comment: "Now, Pull Requests widget: a draft pull request.")
        }
        return item.pull.createdAt?.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
    }

    static func tint(_ item: NowPullRequestItem) -> Color {
        item.role == .reviewRequested ? .blue : .secondary
    }

    /// "orbit-ios · Awaiting your review", "orbit-ios · Opened by you",
    /// "orbit-ios · octocat".
    static func subtitle(_ item: NowPullRequestItem) -> String {
        var parts = [item.repository.name]
        switch item.role {
        case .reviewRequested:
            parts.append(String(localized: "now.pullRequest.awaitingReview", defaultValue: "Awaiting your review",
                                comment: "Now, Pull Requests widget: the user is asked to review this pull request."))
        case .mine:
            parts.append(String(localized: "now.pullRequest.mine", defaultValue: "Opened by you",
                                comment: "Now, Pull Requests widget: the user opened this pull request."))
        case .other:
            if let author = item.pull.author, !author.isEmpty { parts.append(author) }
        }
        return parts.joined(separator: " · ")
    }
}

enum NowExpirationCopy {

    static func title(_ item: NowExpirationItem) -> String {
        switch item.asset {
        case .certificate(let certificate, _): return certificate.displayName.isEmpty ? certificate.name : certificate.displayName
        case .profile(let profile):            return profile.name
        }
    }

    /// The expiry day ("Dec 23").
    static func date(_ item: NowExpirationItem) -> String {
        item.expiresAt.formatted(.dateTime.day().month(.abbreviated).locale(.app))
    }

    /// Red expired or within 7 days, orange otherwise.
    static func tint(_ item: NowExpirationItem) -> Color {
        item.isUrgent ? .red : .orange
    }

    /// "Expires in 6 days · Certificate · 3 profiles depend on it",
    /// "Expired 2 days ago · iOS App Store profile".
    static func subtitle(_ item: NowExpirationItem) -> String {
        var parts = [expiry(item)]
        switch item.asset {
        case .certificate(let certificate, let dependents):
            parts.append(String(localized: "now.expiration.certificate", defaultValue: "Certificate",
                                comment: "Now, Expirations widget: the row is a signing certificate."))
            parts.append(certificate.typeDisplayName)
            if dependents > 0 { parts.append(TodayCardPresentation.dependentsLine(dependents)) }
        case .profile(let profile):
            parts.append(String(localized: "now.expiration.profile", defaultValue: "Provisioning profile",
                                comment: "Now, Expirations widget: the row is a provisioning profile."))
            parts.append(profile.typeDisplayName)
        }
        return parts.joined(separator: " · ")
    }

    /// The same words as Today's certificate card.
    static func expiry(_ item: NowExpirationItem) -> String {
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
}

enum NowReleaseRadarCopy {

    /// "Orbit 2.6.1", or the app's name when the version is unknown.
    static func title(_ entry: DashboardEntry) -> String {
        guard let version = entry.versionText, !version.isEmpty else { return entry.name }
        return "\(entry.name) \(version)"
    }

    /// The stage's dot: red refused, orange in the store's review, blue
    /// waiting to go out, green out (orange again for a halted rollout).
    static func tint(_ item: NowReleaseRadarItem) -> Color {
        switch item.stage {
        case .rejected:                    return .red
        case .waitingForReview, .inReview: return .orange
        case .awaitingRelease:             return .blue
        case .rollout:                     return item.entry.progress?.isPaused == true ? .orange : .green
        case .published:                   return .green
        }
    }

    /// "Orbit 2.6.1, iOS, In Review".
    static func accessibilityLabel(_ item: NowReleaseRadarItem) -> String {
        [title(item.entry), item.entry.platform?.displayName, item.entry.statusText]
            .compactMap { $0 }
            .joined(separator: ", ")
    }
}

enum NowBetaFeedbackCopy {

    /// The tester's comment in quotes, else the kind ("Crash Feedback").
    static func title(_ item: NowBetaFeedbackItem) -> String {
        guard let comment = item.feedback.trimmedComment else { return item.feedback.kind.title }
        return String(localized: "now.betaFeedback.comment", defaultValue: "“\(comment)”",
                      comment: "Now, Beta Feedback row: a tester's comment, quoted. Use the language's quotation marks.")
    }

    /// "Orbit · Build 1811 · Jane Appleseed".
    static func subtitle(_ item: NowBetaFeedbackItem) -> String {
        var parts = [item.appName]
        if let build = item.feedback.buildNumber, !build.isEmpty {
            parts.append(String(localized: "now.betaFeedback.build", defaultValue: "Build \(build)",
                                comment: "Now, Beta Feedback row: the TestFlight build the feedback was sent from. The argument is the build number."))
        }
        parts.append(item.feedback.testerDisplayName)
        return parts.joined(separator: " · ")
    }
}
