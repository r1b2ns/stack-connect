import SwiftUI
import UIKit
import StackCore

// Home-screen widget pieces (prototype screen 20). Rows come ready to draw from
// the app's dashboard snapshot; these views only lay them out.

// MARK: - Header

/// Tinted title on the left, "3 apps" (or a trailing view) on the right.
struct WidgetSectionHeader<Trailing: View>: View {
    let title: String
    let tint: Color
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            // One line, laid out first: the trailing view adapts to what's left
            // (a wrapped title would make the header taller than budgeted).
            Text(title)
                .font(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(tint)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            trailing
        }
    }
}

extension WidgetSectionHeader where Trailing == WidgetCountLabel {
    /// Header with the full list count ("3 apps"), followed by "+N more" when
    /// `remaining` rows are left out (the medium widget has no room for a
    /// separate "+N more" row).
    init(title: String, tint: Color, count: Int, remaining: Int = 0, moreURL: URL? = nil) {
        self.title = title
        self.tint = tint
        self.trailing = WidgetCountLabel(count: count, remaining: remaining, moreURL: moreURL)
    }
}

/// "3 apps", or "5 apps · +2 more ›" (just "+2 more ›" when the title leaves
/// no room for both).
struct WidgetCountLabel: View {
    let count: Int
    var remaining: Int = 0
    var moreURL: URL?

    var body: some View {
        if remaining > 0 {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    countText
                    Text(verbatim: "·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    WidgetMoreRow(remaining: remaining, url: moreURL, fillsWidth: false)
                }
                WidgetMoreRow(remaining: remaining, url: moreURL, fillsWidth: false)
            }
        } else {
            countText
        }
    }

    private var countText: some View {
        Text(String(localized: "\(count) apps", comment: "Home-screen widget header: number of apps in the list."))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

// MARK: - Empty Row

struct WidgetEmptyRow: View {
    let icon: String
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }
}

// MARK: - No Account

/// Any widget while the app has no account: its tinted title, then a neutral
/// "Open StackConnect to connect your account". The caller's `widgetURL`
/// (`WidgetDeepLink.connectAccount`) opens the Home, whose empty state
/// connects one. Never names a sign-in
/// method: the extension can't read the app's remote flags.
struct WidgetConnectAccountView: View {
    let title: String
    let tint: Color

    static var message: String {
        String(localized: "Open StackConnect to connect your account",
               comment: "Home-screen widget while the app has no account yet; tapping it opens the app.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote)
                .fontWeight(.semibold)
                .foregroundStyle(tint)
                .lineLimit(1)
            Spacer(minLength: 0)
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .font(.title3)
                    .foregroundStyle(tint)
                Text(Self.message)
                    .font(.subheadline)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - App Icon

/// Cached icon bytes from the App Group (WidgetKit can't load remote images at
/// render time), or a gray placeholder.
struct WidgetAppIcon: View {
    var data: Data?
    var size: CGFloat = 28

    private var cornerRadius: CGFloat { size * 0.227 }

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.gray.opacity(0.15))
                    .overlay(
                        Image(systemName: "app.fill")
                            .font(.system(size: size * 0.4))
                            .foregroundStyle(.gray.opacity(0.5))
                    )
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

// MARK: - Platform Glyph

/// The Apple logo (or device symbol) in gray, the Android robot head in green
/// (prototype `.pi`), never the platform name as text.
struct WidgetPlatformGlyph: View {
    let platform: DashboardPlatform

    static let androidGreen = Color(red: 0.10, green: 0.50, blue: 0.22)

    var body: some View {
        Group {
            if let symbol = platform.systemImage {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
            } else {
                Image("AndroidGlyph")
                    .renderingMode(.template)
                    .foregroundStyle(Self.androidGreen)
            }
        }
        .font(.caption2)
        .accessibilityLabel(platform.displayName)
    }
}

// MARK: - Status Line

struct WidgetStatusLine: View {
    let color: Color
    let text: String
    var detail: String?

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(text)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let detail {
                Text("(\(detail))")
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .font(.caption2)
    }
}

// MARK: - App Row

struct WidgetAppRow: View {
    let row: WidgetDashboardRow
    let iconData: Data?
    var iconSize: CGFloat = 28

    var body: some View {
        HStack(spacing: 10) {
            WidgetAppIcon(data: iconData, size: iconSize)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(row.name)
                        .font(.caption)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if let platform = row.platform {
                        WidgetPlatformGlyph(platform: platform)
                    }
                }
                HStack(spacing: 4) {
                    WidgetStatusLine(color: row.statusColor.color, text: row.statusText, detail: row.versionText)
                    // "Day x of 7" on the status line, right above the end of
                    // the bar: a separate line cost a medium widget its second row.
                    if case let .phased(day, total, paused) = row.progress {
                        Spacer(minLength: 4)
                        WidgetPhaseLabel(day: day, total: total, paused: paused)
                    }
                }
                if let progress = row.progress {
                    WidgetProgressBar(value: progress.value, color: progress.barColor)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Progress

/// "Day x of 7" of a phased release (with a pause icon when paused), shown at
/// the trailing end of the status line. A staged rollout has no label: its
/// percentage is already in the status text.
struct WidgetPhaseLabel: View {
    let day: Int
    let total: Int
    let paused: Bool

    var body: some View {
        HStack(spacing: 3) {
            if paused {
                Image(systemName: "pause.circle.fill")
                    .foregroundStyle(.orange)
            }
            Text(String(localized: "Day \(day) of \(total)"))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .font(.caption2)
        // Never truncated: the status text gives way first.
        .fixedSize()
        .layoutPriority(1)
    }
}

/// A 4 pt rounded bar on a gray track (prototype `.prog`).
struct WidgetProgressBar: View {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.2))
                Capsule().fill(color).frame(width: proxy.size.width * min(max(value, 0), 1))
            }
        }
        .frame(height: 4)
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

// MARK: - Overflow Row

struct WidgetMoreRow: View {
    let remaining: Int
    /// The full list in the app; without one the tap falls through to the
    /// widget's `widgetURL`.
    var url: URL?
    /// A row of its own spans the width (all of it is tappable); inside the
    /// header it is just the label.
    var fillsWidth = true

    var body: some View {
        if let url = url.map(WidgetLinkSource.marked) {
            Link(destination: url) { label }
                .tint(.blue)
        } else {
            label
        }
    }

    private var label: some View {
        HStack(spacing: 3) {
            Text(String(localized: "+\(remaining) more"))
                .font(.caption2)
                .fontWeight(.semibold)
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .semibold))
            if fillsWidth {
                Spacer(minLength: 0)
            }
        }
        .lineLimit(1)
        .foregroundStyle(.blue)
    }
}

// MARK: - Updated

struct WidgetUpdatedFooter: View {
    let date: Date

    var body: some View {
        Text(String(localized: "Updated \(date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: .app)))",
                    comment: "Home-screen widget footer: when the app last refreshed the data."))
            .font(.caption2)
            .foregroundStyle(.tertiary)
    }
}

// MARK: - Stars

struct WidgetStars: View {
    let rating: Int

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0..<5, id: \.self) { index in
                Image(systemName: index < rating ? "star.fill" : "star")
                    .font(.system(size: 9))
                    .foregroundStyle(.yellow)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(rating) out of 5 stars"))
    }
}

// MARK: - Review Row

struct WidgetReviewRow: View {
    let review: WidgetDashboardReview
    let iconData: Data?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            WidgetAppIcon(data: iconData, size: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(review.appName)
                        .font(.caption)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if let platform = review.platform {
                        WidgetPlatformGlyph(platform: platform)
                    }
                    if review.hasResponse {
                        Image(systemName: "checkmark.bubble.fill")
                            .font(.caption2)
                            .foregroundStyle(.green)
                    }
                    Spacer(minLength: 4)
                    WidgetStars(rating: review.rating)
                }

                if let text = review.title.flatMap({ $0.isEmpty ? nil : $0 }) ?? review.body {
                    Text(text)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// Marks the URLs the widget opens so the app can tell a widget tap from any
/// other `stackconnect://` URL (`DeepLinkSource` in the app, which reads the
/// same `source=widget` query item; deep-link parsing ignores it).
enum WidgetLinkSource {
    static let name = "source"
    static let value = "widget"
    static let queryItem = "\(name)=\(value)"
    /// The `source` of a tap on a widget while the app has no account
    /// (`WidgetConnectAccountView`), so it is measured apart from any other
    /// widget tap (`app_opened_from` `source=widget_connect_account`).
    static let connectAccountValue = "widget_connect_account"

    /// What a no-account widget opens: the Home (whose empty state connects
    /// an account), marked `source=widget_connect_account`.
    static let connectAccountURL = URL(string: "stackconnect://home?\(name)=\(connectAccountValue)")

    /// `url` with `source=widget` added (unchanged if it can't be parsed).
    static func marked(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        if !items.contains(where: { $0.name == name }) {
            items.append(URLQueryItem(name: name, value: value))
        }
        components.queryItems = items
        return components.url ?? url
    }
}

/// Opens `url` when tapped, or does nothing without one.
struct WidgetRowLink<Content: View>: View {
    let url: String?
    @ViewBuilder var content: Content

    var body: some View {
        // Explicit primary style: a link would otherwise tint its label.
        if let url = url.flatMap(URL.init(string:)).map(WidgetLinkSource.marked) {
            Link(destination: url) { content.foregroundStyle(.primary) }
                .tint(.primary)
        } else {
            content
        }
    }
}
