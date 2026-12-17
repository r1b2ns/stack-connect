import SwiftUI

// MARK: - Widget header

/// A widget's title with its glyph, and for a widget that pins a target the
/// target's name ("Realtime · Orbit"). With `onTap` the whole title is a
/// button with a chevron (Now's widget headers open the widget's screen,
/// plan `now-tab.md` §4.2).
struct NowWidgetHeader: View {

    let kind: NowWidgetKind
    /// The pinned Firebase project or project, shown after the title.
    var subtitle: String?
    var onTap: (() -> Void)?

    private var identifier: String { kind.section?.identifier ?? "now.widget.\(kind.analyticsValue)" }

    var body: some View {
        if let onTap {
            Button(action: onTap) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    buildTitle()
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("\(identifier).header")
        } else {
            HStack(alignment: .firstTextBaseline) {
                buildTitle()
                Spacer(minLength: 8)
            }
            .padding(.horizontal, 4)
        }
    }

    private func buildTitle() -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Label(NowWidgetCopy.title(kind), systemImage: NowWidgetCopy.systemImage(kind))
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .labelStyle(TodaySectionLabelStyle(tint: NowWidgetCopy.tint(kind)))
                .lineLimit(1)
                .layoutPriority(1)
            if let subtitle, !subtitle.isEmpty {
                Text(verbatim: "· \(subtitle)")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct TodaySectionLabelStyle: LabelStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon
                .font(.subheadline)
                .foregroundStyle(tint)
            configuration.title
        }
    }
}

// MARK: - Feed card

/// A Live, Needs attention or Activity card in the view its content needs:
/// a delivery's tracker card, a live run's card, or the event card. Now and
/// the full lists share it.
struct TodayFeedCardView: View {

    let item: TodayFeedCard
    let action: () -> Void

    var body: some View {
        switch item.card.content {
        case .delivery(let delivery):
            TodayDeliveryCardView(item: item, delivery: delivery, action: action)
        case .pipelineRun(let pipeline) where pipeline.run.isLive:
            TodayRunCardView(item: item, pipeline: pipeline, action: action)
        default:
            TodayEventCardView(item: item, action: action)
        }
    }
}

// MARK: - Event card

/// A Live, Needs attention or Activity card: icon, title, status, time and
/// provider, optional progress bar. The whole card is one button.
struct TodayEventCardView: View {

    let item: TodayFeedCard
    let action: () -> Void
    /// The swipe the card sits in (Live, Needs attention): a tap ending a
    /// swipe, or on an open one, does not open the card.
    @Environment(\.nowSwipeTapGate) private var tapGate
    @Environment(\.nowSwipeTracker) private var swipeTracker
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var presentation: TodayCardPresentation { TodayCardPresentation(card: item.card) }
    /// Accessibility text sizes wrap what is cut to one line otherwise.
    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        Button { tapGate.perform(action, tracker: swipeTracker) } label: {
            buildContent()
                .stackSurface()
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("today.card.\(item.card.content.analyticsKind)")
    }

    private func buildContent() -> some View {
        let presentation = self.presentation
        return HStack(alignment: .top, spacing: 12) {
            buildLeading(presentation.leading)

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(presentation.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(isLarge ? 3 : 1)
                    if let platform = presentation.platform {
                        StackPlatformGlyphView(platform: platform)
                    }
                    Spacer(minLength: 0)
                    if item.isNew {
                        StackNewBadge()
                    }
                }
                // The dot sits on the first line; the text takes the height
                // its lines need (in a two-column layout it was measured
                // one line tall and cut short).
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(presentation.tint)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(presentation.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .lineLimit(isLarge ? 5 : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let detail = presentation.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(isLarge ? 3 : 1)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let progress = presentation.progress {
                    HomeDashboardProgressView(progress: progress)
                        .padding(.top, 2)
                }
                if let hint = presentation.hint {
                    TodayHintLabel(text: hint)
                }
                buildFooter(presentation)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func buildLeading(_ leading: TodayCardPresentation.Leading) -> some View {
        TodayCardLeadingView(leading: leading, size: 40)
    }

    /// "GitHub · 5 min ago · 3 new comments"; stacked at accessibility
    /// text sizes, where one line can't hold it.
    private func buildFooter(_ presentation: TodayCardPresentation) -> some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(presentation.footerLabel)
                .lineLimit(isLarge ? 2 : 1)
            if let date = presentation.date {
                if !isLarge { Text(verbatim: "·").accessibilityHidden(true) }
                Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
            }
            if let note = presentation.footerNote {
                if !isLarge { Text(verbatim: "·").accessibilityHidden(true) }
                Text(note)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Hint

/// A card's line about another card's cause (a review that may come from a
/// crash spike).
struct TodayHintLabel: View {
    let text: String

    var body: some View {
        // The flame carries the colour; the text stays primary so a caption
        // keeps its contrast (red text on a light card is under 4.5:1).
        Label {
            Text(text)
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: "flame.fill")
                .foregroundStyle(.red)
                .accessibilityHidden(true)
        }
        .font(.caption.weight(.medium))
        .lineLimit(3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
        .accessibilityIdentifier("today.card.hint")
    }
}

// MARK: - Leading

/// A card's leading glyph: the app icon, a symbol tile or the code host's
/// badge (Today's cards and All activity's rows).
struct TodayCardLeadingView: View {

    let leading: TodayCardPresentation.Leading
    var size: CGFloat = 40

    var body: some View {
        switch leading {
        case .appIcon(let url):
            HomeAppIconView(url: url, size: size)
        case .symbol(let name, let color):
            StackIconTile(systemName: name, color: color, size: size, font: size >= 40 ? .title3 : .body)
        case .codeHost(let host):
            CodeHostBadge(host: host, size: size)
        }
    }
}

// MARK: - Metric tile

/// One tile of the numbers grid.
struct TodayMetricTileView: View {

    let metric: TodayMetric
    /// Every tile opens a screen (plan `now-tab.md` §4.2).
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var presentation: TodayMetricPresentation { TodayMetricPresentation(metric: metric) }
    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        Button(action: action) { buildContent() }
            .buttonStyle(.plain)
            .hoverEffect(.highlight)
            .accessibilityIdentifier("today.metric.\(metric.kind.rawValue)")
    }

    private func buildContent() -> some View {
        let presentation = self.presentation
        return VStack(alignment: .leading, spacing: 6) {
            Label(presentation.title, systemImage: presentation.systemImage)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .labelStyle(TodaySectionLabelStyle(tint: presentation.tint))
                .lineLimit(isLarge ? 3 : 1)
            Text(presentation.value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(presentation.caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(isLarge ? nil : 2)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .stackSurface(padding: 12)
        // "Active users, 1,284, last 7 days": the title, then the number
        // with its caption as one value.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(presentation.title))
        .accessibilityValue(Text(TodayMetricPresentation.accessibilityValue(value: presentation.value, caption: presentation.caption)))
    }
}

// MARK: - Review card

/// One card of the New reviews carousel.
struct TodayReviewCardView: View {

    let item: TodayFeedCard
    let review: DashboardReview
    /// The full-list screen: the card takes the row's width and grows to fit
    /// (the widget's carousel keeps fixed-size cards).
    var fillsWidth = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HomeAppIconView(url: review.iconURL, size: 24)
                    Text(review.appName)
                        .font(.caption.weight(.medium))
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    Spacer(minLength: 0)
                    if item.isNew {
                        StackNewBadge()
                    }
                }
                HomeStarsView(rating: review.review.rating)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(TodayCopy.stars(review.review.rating)))
                if let title = review.review.title, !title.isEmpty {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                if let body = review.review.body, !body.isEmpty {
                    Text(body)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(item.card.hint == nil ? 3 : 1)
                        .multilineTextAlignment(.leading)
                }
                if let hint = item.card.hint {
                    TodayHintLabel(text: TodayCardPresentation.hintText(hint))
                }
                Spacer(minLength: 0)
                if let date = review.review.createdDate {
                    Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated).locale(.app))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            // Accessibility text sizes: a wider card that grows to fit
            // instead of a fixed height that clips.
            .frame(width: fillsWidth ? nil : (dynamicTypeSize.isAccessibilitySize ? 300 : 250),
                   height: fillsWidth || dynamicTypeSize.isAccessibilitySize ? nil : 150, alignment: .topLeading)
            .frame(maxWidth: fillsWidth ? .infinity : nil, alignment: .topLeading)
            .stackSurface(padding: 12)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today.card.review")
    }
}
