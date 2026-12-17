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
