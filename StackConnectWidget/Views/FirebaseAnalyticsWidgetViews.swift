import SwiftUI
import WidgetKit
import StackCore

// Layouts of the Firebase Analytics home-screen widgets (Realtime users,
// Active users, Stability), small and medium. They take the family and the
// state as values, so the tests can render them outside WidgetKit.

enum FirebaseWidgetMetric: CaseIterable {
    case realtime
    case activeUsers
    case stability

    var title: String {
        switch self {
        case .realtime:
            return String(localized: "Realtime Users", comment: "Widget name: a Firebase project's users in the last 30 minutes.")
        case .activeUsers:
            return String(localized: "Active Users", comment: "Widget name: a Firebase project's daily, weekly and monthly active users.")
        case .stability:
            return String(localized: "Stability", comment: "Widget name: a Firebase project's crash-free users rate.")
        }
    }

    var summary: String {
        switch self {
        case .realtime:
            return String(localized: "Users in the last 30 minutes of a Firebase project.", comment: "Home-screen widget gallery: description of the Realtime Users widget.")
        case .activeUsers:
            return String(localized: "Daily, weekly and monthly active users of a Firebase project.", comment: "Home-screen widget gallery: description of the Active Users widget.")
        case .stability:
            return String(localized: "Crash-free users of a Firebase project.", comment: "Home-screen widget gallery: description of the Stability widget.")
        }
    }

    var tint: Color {
        switch self {
        case .realtime:    return Color(red: 0.0, green: 0.38, blue: 0.80)
        case .activeUsers: return Color(red: 0.45, green: 0.20, blue: 0.72)
        case .stability:   return Color(red: 0.10, green: 0.50, blue: 0.22)
        }
    }

    var systemImage: String {
        switch self {
        case .realtime:    return "dot.radiowaves.left.and.right"
        case .activeUsers: return "person.2.fill"
        case .stability:   return "checkmark.shield.fill"
        }
    }

    /// The metric has a value in `metrics`.
    func hasValue(in metrics: FirebaseAnalyticsWidgetMetrics) -> Bool {
        switch self {
        case .realtime:    return metrics.hasRealtime
        case .activeUsers: return metrics.hasActiveUsers
        case .stability:   return metrics.hasStability
        }
    }
}

// MARK: - Root

/// One Firebase Analytics widget: the header (title, Firebase badge, project),
/// then the metric, or why there is none.
struct FirebaseAnalyticsWidgetView: View {
    let metric: FirebaseWidgetMetric
    let family: WidgetFamily
    let state: FirebaseAnalyticsWidgetState

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 4 : 6) {
            WidgetFirebaseHeader(title: metric.title, tint: metric.tint, projectName: state.projectName)
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .noSnapshot:
            WidgetFirebaseMessage(icon: "arrow.up.forward.app", tint: metric.tint, text: Self.noDataMessage)
        case .noAccount:
            WidgetFirebaseMessage(icon: "person.crop.circle.badge.plus", tint: metric.tint,
                                  text: String(localized: "Connect a Firebase account in StackConnect",
                                               comment: "Firebase Analytics home-screen widget: the app has no Firebase account."))
        case .notChosen:
            WidgetFirebaseMessage(icon: "hand.tap", tint: metric.tint,
                                  text: String(localized: "Edit the widget to choose a project",
                                               comment: "Firebase Analytics home-screen widget: no project picked yet (long-press › Edit Widget)."))
        case .unavailable:
            WidgetFirebaseMessage(icon: "questionmark.folder", tint: metric.tint,
                                  text: String(localized: "Project not available",
                                               comment: "Firebase Analytics home-screen widget: the picked project is no longer in the app."))
        case .noData:
            if state.needsAccess {
                WidgetFirebaseMessage(icon: "lock.fill", tint: metric.tint, text: Self.needsAccessMessage)
            } else {
                WidgetFirebaseMessage(icon: "arrow.up.forward.app", tint: metric.tint, text: Self.noDataMessage)
            }
        case let .ready(_, metrics):
            if metric.hasValue(in: metrics) {
                metricView(metrics)
            } else {
                WidgetFirebaseMessage(icon: "chart.bar.xaxis", tint: metric.tint,
                                      text: String(localized: "No data available"))
            }
            Spacer(minLength: 0)
            WidgetUpdatedFooter(date: metrics.updatedAt)
        }
    }

    static var noDataMessage: String {
        String(localized: "No data yet — open the app",
               comment: "Firebase Analytics home-screen widget: the app hasn't fetched the project's numbers yet.")
    }

    static var needsAccessMessage: String {
        String(localized: "Open StackConnect to grant access",
               comment: "Firebase Analytics home-screen widget: the Google sign-in must grant Analytics in the app.")
    }

    @ViewBuilder
    private func metricView(_ metrics: FirebaseAnalyticsWidgetMetrics) -> some View {
        switch metric {
        case .realtime:    WidgetRealtimeContent(family: family, metrics: metrics, tint: metric.tint)
        case .activeUsers: WidgetActiveUsersContent(family: family, metrics: metrics, tint: metric.tint)
        case .stability:   WidgetStabilityContent(family: family, metrics: metrics)
        }
    }
}

// MARK: - Header

struct WidgetFirebaseHeader: View {
    let title: String
    let tint: Color
    let projectName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.footnote)
                    .fontWeight(.semibold)
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .layoutPriority(1)
                Spacer(minLength: 2)
                WidgetFirebaseBadge()
            }
            if let projectName {
                Text(projectName)
                    .font(.caption2)
                    .fontWeight(.medium)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// The Firebase flame (the name is left to VoiceOver: no room in a small widget).
struct WidgetFirebaseBadge: View {
    var body: some View {
        Image(systemName: "flame.fill")
            .font(.caption2)
            .foregroundStyle(.orange)
            .padding(4)
            .background(Color.orange.opacity(0.14), in: Circle())
            .accessibilityLabel(Text(verbatim: "Firebase"))
    }
}

/// An icon and a short line, instead of the metric.
struct WidgetFirebaseMessage: View {
    let icon: String
    let tint: Color
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(tint)
                Text(text)
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Realtime

struct WidgetRealtimeContent: View {
    let family: WidgetFamily
    let metrics: FirebaseAnalyticsWidgetMetrics
    let tint: Color

    var body: some View {
        let total = metrics.realtimeTotal ?? 0
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 2) {
                number(total, font: .title)
                caption
                StackMiniBarChart(values: metrics.realtimePerMinute, tint: tint, spacing: 1)
                    .frame(height: 18)
                    .padding(.top, 2)
            }
        } else {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    number(total, font: .largeTitle)
                    caption
                }
                .fixedSize()
                StackMiniBarChart(values: metrics.realtimePerMinute, tint: tint)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
            }
            .padding(.top, 4)
        }
    }

    private func number(_ value: Int, font: Font) -> some View {
        Text(value.formatted())
            .font(font.weight(.bold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.6)
    }

    private var caption: some View {
        Text(String(localized: "Users in last 30 minutes"))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

// MARK: - Active users

struct WidgetActiveUsersContent: View {
    let family: WidgetFamily
    let metrics: FirebaseAnalyticsWidgetMetrics
    let tint: Color

    var body: some View {
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 2) {
                Text((metrics.dau ?? 0).formatted())
                    .font(.title.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(String(localized: "Daily active users", comment: "Active users home-screen widget: what the big number is (DAU)."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                sparkline(height: 16)
                Text(String(localized: "7d \(compact(metrics.wau)) · 28d \(compact(metrics.mau))",
                            comment: "Active users home-screen widget: users active in the last 7 and 28 days, compact numbers."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 8) {
                    column(String(localized: "Daily", comment: "Active users widget: users active in the last day (DAU)."), metrics.dau)
                    column(String(localized: "Weekly", comment: "Active users widget: users active in the last 7 days (WAU)."), metrics.wau)
                    column(String(localized: "Monthly", comment: "Active users widget: users active in the last 28 days (MAU)."), metrics.mau)
                }
                sparkline(height: 24)
            }
            .padding(.top, 2)
        }
    }

    private func column(_ title: String, _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(compact(value))
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func sparkline(height: CGFloat) -> some View {
        if metrics.dauSeries.count > 1 {
            StackSparkline(values: metrics.dauSeries, tint: tint)
                .frame(height: height)
        }
    }

    private func compact(_ value: Int?) -> String {
        guard let value else { return "–" }
        return value.formatted(.number.notation(.compactName))
    }
}

// MARK: - Stability

struct WidgetStabilityContent: View {
    let family: WidgetFamily
    let metrics: FirebaseAnalyticsWidgetMetrics

    var body: some View {
        let rate = metrics.crashFreeRate ?? 0
        let level = CrashFreeLevel(rate: rate)
        HStack(alignment: .center, spacing: 10) {
            if family != .systemSmall {
                Image(systemName: level.systemImage)
                    .font(.system(size: 34))
                    .foregroundStyle(level.color)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(FirebaseAnalyticsWidgetMetrics.formattedRate(rate))
                    .font((family == .systemSmall ? Font.title : .largeTitle).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(level.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(String(localized: "Crash-free users · last 30 days", comment: "Stability widget: what the percentage measures."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(family == .systemSmall ? 2 : 1)
                    .minimumScaleFactor(0.8)
                HStack(spacing: 3) {
                    if family == .systemSmall {
                        Image(systemName: level.systemImage)
                    }
                    Text(level.widgetTitle)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(level.color)
                .lineLimit(1)
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }
}

extension CrashFreeLevel {
    /// One word on how healthy the rate is.
    var widgetTitle: String {
        switch self {
        case .good:
            return String(localized: "Healthy", comment: "Stability widget: crash-free users at or above 99.5%.")
        case .warning:
            return String(localized: "Needs attention", comment: "Stability widget: crash-free users between 98% and 99.5%.")
        case .critical:
            return String(localized: "Critical", comment: "Stability widget: crash-free users below 98%.")
        }
    }
}

// MARK: - Samples

extension FirebaseAnalyticsWidgetState {
    /// The widget gallery's sample (and the placeholder).
    static let sample: FirebaseAnalyticsWidgetState = {
        let wave = (0..<30).map { 30 + Int(12 * sin(Double($0) / 4)) + ($0 % 3) * 4 }
        let days = (0..<30).map { 1_200 + Int(180 * sin(Double($0) / 3)) + $0 * 8 }
        let metrics = FirebaseAnalyticsWidgetMetrics(
            updatedAt: .now, realtimeTotal: 412, realtimePerMinute: wave,
            dau: 1_436, wau: 6_210, mau: 15_870, dauSeries: days, crashFreeRate: 0.9962
        )
        let project = FirebaseAnalyticsWidgetProject(accountId: "sample", projectId: "trailhead", displayName: "Trailhead", metrics: metrics)
        return .ready(project, metrics)
    }()
}
