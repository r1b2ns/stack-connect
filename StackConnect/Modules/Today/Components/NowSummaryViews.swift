import SwiftUI

// MARK: - Realtime

/// Realtime: the pinned project's users of the last 30 minutes, big, with a
/// bar per minute. The number and the bars are one button (the Analytics
/// dashboard).
struct NowRealtimeView: View {

    let project: NowFirebaseProject
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NowRealtimeCopy.value(project))
                        .font(.largeTitle.weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(NowRealtimeCopy.caption)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let updatedAt = project.metrics?.updatedAt {
                        Text(NowSummaryCopy.updated(updatedAt))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .layoutPriority(1)
                NowMinuteBars(values: project.metrics?.realtimePerMinute ?? [], tint: NowWidgetCopy.tint(.realtime))
                    .frame(height: 52)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .stackSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NowRealtimeCopy.caption))
        .accessibilityValue(Text(NowRealtimeCopy.value(project)))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("now.widget.realtime.value")
    }
}

/// Users per minute, oldest first, as thin bars; the latest one solid.
struct NowMinuteBars: View {

    let values: [Int]
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let peak = max(values.max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(tint.opacity(index == values.count - 1 ? 1 : 0.45))
                        .frame(height: max(2, proxy.size.height * CGFloat(value) / CGFloat(peak)))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .bottomTrailing)
        }
    }
}

// MARK: - Copy

enum NowRealtimeCopy {

    static func value(_ project: NowFirebaseProject) -> String {
        (project.metrics?.realtimeTotal ?? 0).formatted(.number)
    }

    static var caption: String {
        String(localized: "now.realtime.caption", defaultValue: "Users in the last 30 minutes",
               comment: "Now, Realtime widget: what the big number counts (Firebase users of the last 30 minutes).")
    }
}

enum NowSummaryCopy {

    /// "Updated 5 min ago": when the numbers were fetched.
    static func updated(_ date: Date, now: Date = Date()) -> String {
        let relative = date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
        return String(localized: "now.summary.updated", defaultValue: "Updated \(relative)",
                      comment: "Now, a Growth widget: when its numbers were fetched. The argument is a relative time such as \"5 min ago\".")
    }
}

// MARK: - Stability

/// Stability: the pinned project's crash-free users (last 30 days), big and
/// coloured by level, then its versions that crash the most. The number and
/// each version row open the Analytics dashboard (no crashes-by-version
/// screen yet, Q13).
struct NowStabilityView: View {

    let project: NowFirebaseProject
    var rowLimit = NowFirebaseProject.stabilityRowLimit
    let onValue: () -> Void
    let onRow: () -> Void

    private var versions: [FirebaseVersionStabilityRow] { Array(project.worstVersions.prefix(rowLimit)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let rate = project.metrics?.crashFreeRate {
                Button(action: onValue) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(NowStabilityCopy.percent(rate))
                            .font(.largeTitle.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(NowStabilityCopy.tint(rate))
                            .lineLimit(1)
                        Text(NowStabilityCopy.caption)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let updatedAt = project.metrics?.updatedAt {
                            Text(NowSummaryCopy.updated(updatedAt))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(NowStabilityCopy.caption))
                .accessibilityValue(Text(NowStabilityCopy.percent(rate)))
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("now.widget.stability.value")
            }
            if !versions.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(NowStabilityCopy.versionsTitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    ForEach(versions, id: \.self) { version in
                        buildRow(version)
                    }
                }
            }
        }
        .stackSurface()
    }

    private func buildRow(_ version: FirebaseVersionStabilityRow) -> some View {
        let rate = version.crashFreeRate ?? 1
        return Button(action: onRow) {
            HStack(spacing: 10) {
                Text(NowStabilityCopy.versionLabel(version))
                    .font(.subheadline)
                    .lineLimit(1)
                    .frame(minWidth: 90, alignment: .leading)
                ProgressView(value: rate)
                    .tint(NowStabilityCopy.tint(rate))
                    .accessibilityHidden(true)
                Text(NowStabilityCopy.percent(rate))
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(NowStabilityCopy.tint(rate))
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(NowStabilityCopy.versionLabel(version)))
        .accessibilityValue(Text(NowStabilityCopy.percent(rate)))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("now.widget.stability.version")
    }
}

enum NowStabilityCopy {

    static func percent(_ rate: Double) -> String {
        rate.formatted(.percent.precision(.fractionLength(1)))
    }

    /// Green at 99.5 % and above, orange from 98 %, red below.
    static func tint(_ rate: Double) -> Color {
        switch CrashFreeLevel(rate: rate) {
        case .good:     return .green
        case .warning:  return .orange
        case .critical: return .red
        }
    }

    static var caption: String {
        String(localized: "now.stability.caption", defaultValue: "Crash-free users · last 30 days",
               comment: "Now, Stability widget: what the big percentage measures (Firebase crash-free users over the last 30 days).")
    }

    static var versionsTitle: String {
        String(localized: "now.stability.versions", defaultValue: "Versions that crash the most · 7 days",
               comment: "Now, Stability widget: heading of the app versions with the lowest crash-free users over the last 7 days.")
    }

    /// "iOS 2.6.1".
    static func versionLabel(_ version: FirebaseVersionStabilityRow) -> String {
        let platform = DashboardPlatform(raw: version.platform)?.displayName ?? version.platform
        return "\(platform) \(version.appVersion)"
    }
}

// MARK: - Remote Config

/// Remote Config: the pinned project's active template, as one row: its
/// version, when and by whom it was published, its parameters and
/// conditions. Opens the Remote Config screen (the current template; no
/// version history, Q12).
struct NowRemoteConfigView: View {

    let summary: RemoteConfigSummary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(NowRemoteConfigCopy.version(summary))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(NowRemoteConfigCopy.active)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                }
                if let published = NowRemoteConfigCopy.published(summary) {
                    Text(published)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(NowRemoteConfigCopy.contents(summary))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .stackSurface()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("now.widget.remoteConfig.version")
    }
}

enum NowRemoteConfigCopy {

    /// "Version 42", or "Template" when Google gives no number.
    static func version(_ summary: RemoteConfigSummary) -> String {
        guard let number = summary.versionNumber, !number.isEmpty else {
            return String(localized: "now.remoteConfig.template", defaultValue: "Current template",
                          comment: "Now, Remote Config widget: the active template when Google gives no version number.")
        }
        return String(localized: "now.remoteConfig.version", defaultValue: "Version \(number)",
                      comment: "Now, Remote Config widget: the active template's version. The argument is the version number.")
    }

    static var active: String {
        String(localized: "now.remoteConfig.active", defaultValue: "Active",
               comment: "Now, Remote Config widget: badge of the template version currently served to apps.")
    }

    /// "Published 2 hr ago by ana@example.com", or without who.
    static func published(_ summary: RemoteConfigSummary) -> String? {
        guard let date = summary.updateTime else { return nil }
        let relative = date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
        if let who = summary.updatedBy, !who.isEmpty {
            return String(localized: "now.remoteConfig.publishedBy", defaultValue: "Published \(relative) by \(who)",
                          comment: "Now, Remote Config widget: when and by whom the active template was published. Arguments: a relative time (\"2 hr ago\"), then an e-mail or a name.")
        }
        return String(localized: "now.remoteConfig.published", defaultValue: "Published \(relative)",
                      comment: "Now, Remote Config widget: when the active template was published. The argument is a relative time (\"2 hr ago\").")
    }

    /// "Parameters: 12 · Conditions: 3".
    static func contents(_ summary: RemoteConfigSummary) -> String {
        String(localized: "now.remoteConfig.contents", defaultValue: "Parameters: \(summary.parameterCount) · Conditions: \(summary.conditionCount)",
               comment: "Now, Remote Config widget: how many parameters and conditions the active template has. Arguments: two numbers.")
    }
}
