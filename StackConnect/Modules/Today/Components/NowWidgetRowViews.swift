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

// MARK: - Copy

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
