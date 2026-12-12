import StackCore
import SwiftUI
import WidgetKit

// The app review Live Activity's pieces (lock screen, banner, Dynamic
// Island). The relay writes ids and states only (D3); the app's name, icon
// and version string are read from the App Group here. What the steps bar
// shows comes from `AppReviewProgress` (pure, tested in the app's tests).

// MARK: - Display

/// What the activity shows about the app: from the App Group directory by
/// `hookId` and `versionId`; "App Store Connect" and no version when the
/// hook isn't known on this device.
struct AppReviewActivityDisplay {
    let appName: String
    let version: String?
    let iconData: Data?
    let deepLink: URL

    init(attributes: AppReviewActivityAttributes, directory: AppStoreHookDirectory = .shared) {
        let entry = directory.entry(hookId: attributes.hookId)
        appName = entry?.appName ?? String(localized: "App Store Connect")
        version = entry?.versions[attributes.versionId]
        iconData = WidgetIconCache.iconData(forIconURL: entry?.iconUrl)
        deepLink = entry.map { DeepLink.app(accountId: $0.accountId, appId: $0.appId).url } ?? DeepLink.home.url
    }
}

// MARK: - Phase style

extension AppReviewActivityAttributes.Phase {

    var systemImage: String {
        switch self {
        case .waiting:  return "hourglass"
        case .inReview: return "eye.fill"
        case .approved: return "checkmark.seal.fill"
        case .rejected: return "xmark.octagon.fill"
        case .ready:    return "checkmark.circle.fill"
        }
    }
}

extension AppReviewProgress {

    var color: Color { tone.color }

    /// The bar's segments (`tone(of:)`): the current step highlighted; while
    /// it lasts, its track tinted and a timer fill on it (`fillInterval`).
    func segments(since: Date, isStale: Bool) -> [StackStageStrip.Segment] {
        items.map { item in
            StackStageStrip.Segment(id: "\(item.id)", title: item.title, color: tone(of: item.status).color,
                                    isHighlighted: item.step == current,
                                    isActive: item.status == .active,
                                    progressInterval: item.status == .active ? fillInterval(since: since, isStale: isStale) : nil)
        }
    }
}

// MARK: - Status

/// The phase's symbol in the progress's colour (Dynamic Island minimal).
struct AppReviewStatusGlyph: View {
    let state: AppReviewActivityAttributes.ContentState

    var body: some View {
        let progress = AppReviewProgress(state: state)
        Image(systemName: state.phase.systemImage)
            .foregroundStyle(progress.color)
            .accessibilityLabel(progress.badgeTitle)
    }
}

/// The four steps as tiny capsules (Dynamic Island compact trailing): done
/// green, the current one in the progress's colour, failed red, the rest
/// grey.
struct AppReviewMiniSteps: View {
    let progress: AppReviewProgress

    var body: some View {
        HStack(spacing: 2) {
            ForEach(progress.items) { item in
                Capsule()
                    .fill(color(item.status))
                    .frame(width: 6, height: item.step == progress.current ? 6 : 4)
            }
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.accessibilityLabel)
    }

    private func color(_ status: AppReviewProgress.Status) -> Color {
        status == .pending ? Color.secondary.opacity(0.4) : progress.tone(of: status).color
    }
}

/// The steps bar, with the step names under it.
struct AppReviewStepsBar: View {
    let state: AppReviewActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        let progress = AppReviewProgress(state: state)
        StackStageStrip(segments: progress.segments(since: state.since, isStale: isStale),
                        progressLabel: progress.accessibilityLabel,
                        identifier: "appReviewLiveActivity.steps")
    }
}

/// "In review for 0:42" (the time in the current step, ticking), nothing
/// once the review is over, or "Open the app to refresh" when stale. One
/// `Text`, never `.fixedSize()` (see `CIRunTimeText`).
struct AppReviewStatusLine: View {
    let state: AppReviewActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if isStale && !state.isFinal {
            Label(String(localized: "Open the app to refresh", comment: "CI run Live Activity: not updated for a while; opening the app updates it."),
                  systemImage: "arrow.clockwise")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if let caption = AppReviewProgress(state: state).caption {
            Self.text(caption, since: state.since)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    static func text(_ caption: AppReviewProgress.Caption, since: Date) -> Text {
        let timer = Text(timerInterval: since...Date.distantFuture, countsDown: false)
        switch caption {
        case .waitingForReview:
            return Text("Waiting for review · \(timer)", comment: "App review Live Activity: the version waits for App Review. The placeholder is the time waited so far, ticking (1:32:05).")
        case .inReview:
            return Text("In review for \(timer)", comment: "App review Live Activity: App Review is looking at the version. The placeholder is the time in review so far, ticking (0:42).")
        case .approved:
            return Text("Approved · \(timer)", comment: "App review Live Activity: the version was approved. The placeholder is the time since, ticking (3:10).")
        case .approvedWaitingForRelease:
            return Text("Approved · waiting for release · \(timer)", comment: "App review Live Activity: approved, waits for the developer to release it. The placeholder is the time since, ticking (3:10).")
        case .approvedReleasing:
            return Text("Approved · releasing · \(timer)", comment: "App review Live Activity: approved, Apple is releasing it to the App Store. The placeholder is the time since, ticking (3:10).")
        }
    }
}

// MARK: - Header

/// The app's name and version ("StackConnect 2.7.0"), the badge trailing.
struct AppReviewHeader: View {
    let display: AppReviewActivityDisplay
    let progress: AppReviewProgress

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            buildTitle()
                .lineLimit(1)
            Spacer(minLength: 0)
            StackCapsuleBadge(title: progress.badgeTitle, color: progress.color)
                .lineLimit(1)
        }
    }

    private func buildTitle() -> Text {
        let name = Text(display.appName).font(.subheadline.weight(.semibold))
        guard let version = display.version else { return name }
        return name + Text(verbatim: " " + version)
            .font(.subheadline)
            .foregroundColor(.secondary)
    }
}

// MARK: - Lock screen / banner

/// The app's icon; then its name and version with the badge, the steps bar
/// (Submitted · In Review · Approved · Live), "In review for 0:42" and
/// "App Store Connect".
struct AppReviewLockScreenView: View {
    let display: AppReviewActivityDisplay
    let state: AppReviewActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        let progress = AppReviewProgress(state: state)
        HStack(alignment: .top, spacing: 10) {
            WidgetAppIcon(data: display.iconData, size: 32)
            VStack(alignment: .leading, spacing: 6) {
                AppReviewHeader(display: display, progress: progress)
                AppReviewStepsBar(state: state, isStale: isStale)
                AppReviewStatusLine(state: state, isStale: isStale)
                Text(verbatim: "App Store Connect")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(14)
        .accessibilityElement(children: .combine)
    }
}
