import StackCore
import SwiftUI
import WidgetKit

// The app review Live Activity's pieces (lock screen, banner, Dynamic
// Island). The relay writes ids and states only (D3); the app's name, icon
// and version string are read from the App Group here.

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

    /// "Version 2.4.0", or nothing.
    var versionLine: String? {
        version.map { String(localized: "Version \($0)", comment: "App review Live Activity: the App Store version under review. The placeholder is the version string (2.4.0).") }
    }
}

// MARK: - Phase style

extension AppReviewActivityAttributes.Phase {

    var title: String {
        switch self {
        case .waiting:  return String(localized: "Waiting for Review")
        case .inReview: return String(localized: "In Review")
        case .approved: return String(localized: "Approved", comment: "App review Live Activity: App Review approved the version.")
        case .rejected: return String(localized: "Rejected")
        case .ready:    return String(localized: "Ready for Distribution", comment: "App review Live Activity: the version is live (or ready to go live) on the App Store.")
        }
    }

    var systemImage: String {
        switch self {
        case .waiting:  return "hourglass"
        case .inReview: return "eye.fill"
        case .approved: return "checkmark.seal.fill"
        case .rejected: return "xmark.octagon.fill"
        case .ready:    return "checkmark.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .waiting:  return .orange
        case .inReview: return .blue
        case .approved, .ready: return .green
        case .rejected: return .red
        }
    }
}

// MARK: - Status

/// The phase's symbol in its color (Dynamic Island compact / minimal).
struct AppReviewStatusGlyph: View {
    let phase: AppReviewActivityAttributes.Phase

    var body: some View {
        Image(systemName: phase.systemImage)
            .foregroundStyle(phase.color)
            .accessibilityLabel(phase.title)
    }
}

/// Live: the time in this phase, counting on its own. Final: nothing.
/// Never `.fixedSize()` (see `CIRunTimeText`).
struct AppReviewTimeText: View {
    let state: AppReviewActivityAttributes.ContentState

    var body: some View {
        Self.text(state)
            .monospacedDigit()
    }

    static func text(_ state: AppReviewActivityAttributes.ContentState) -> Text {
        guard !state.isFinal else { return Text(verbatim: "") }
        return Text(timerInterval: state.since...Date.distantFuture, countsDown: false)
    }
}

/// "Version 2.4.0 · 1:32:05" (the time in the phase, ticking), or "Open
/// the app to refresh" when stale. One `Text` (see `CIRunStatusLine`).
struct AppReviewStatusLine: View {
    let display: AppReviewActivityDisplay
    let state: AppReviewActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if isStale && !state.isFinal {
            Label(String(localized: "Open the app to refresh", comment: "CI run Live Activity: not updated for a while; opening the app updates it."),
                  systemImage: "arrow.clockwise")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            (Text(verbatim: prefix) + AppReviewTimeText.text(state))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
    }

    /// "Version 2.4.0 · ", "Version 2.4.0" once final, or nothing.
    private var prefix: String {
        guard let line = display.versionLine else { return "" }
        return state.isFinal ? line : line + " · "
    }
}

// MARK: - Lock screen / banner

/// The app's icon; then its name and the phase pill, "Version 2.4.0 ·
/// 1:32:05" and "App Store Connect".
struct AppReviewLockScreenView: View {
    let display: AppReviewActivityDisplay
    let state: AppReviewActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            WidgetAppIcon(data: display.iconData, size: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(display.appName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    StackCapsuleBadge(title: state.phase.title, color: state.phase.color)
                        .lineLimit(1)
                }
                AppReviewStatusLine(display: display, state: state, isStale: isStale)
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
