import SwiftUI

// MARK: - Section header

/// A section's title with its glyph, and "See all" when the section was cut.
struct TodaySectionHeader: View {

    let section: TodaySection
    var onSeeAll: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label(section.title, systemImage: section.systemImage)
                .font(.title3.weight(.semibold))
                .labelStyle(TodaySectionLabelStyle(tint: section.tint))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let onSeeAll {
                Button(String(localized: "See All"), action: onSeeAll)
                    .font(.subheadline)
                    .accessibilityIdentifier("\(section.identifier).seeAll")
            }
        }
        .padding(.horizontal, 4)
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

// MARK: - New badge

/// "New": the card happened after Today was last opened.
struct TodayNewBadge: View {
    var body: some View {
        StackCapsuleBadge(title: String(localized: "New"), color: .accentColor)
    }
}

// MARK: - Event card

/// A Live, Needs attention or Activity card: icon, title, status, time and
/// provider, optional progress bar. The whole card is one button.
struct TodayEventCardView: View {

    let item: TodayFeedCard
    let action: () -> Void

    private var presentation: TodayCardPresentation { TodayCardPresentation(card: item.card) }

    var body: some View {
        Button(action: action) {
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
                        .lineLimit(1)
                    if let platform = presentation.platform {
                        StackPlatformGlyphView(platform: platform)
                    }
                    Spacer(minLength: 0)
                    if item.isNew {
                        TodayNewBadge()
                    }
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(presentation.tint)
                        .frame(width: 7, height: 7)
                    Text(presentation.subtitle)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                if let detail = presentation.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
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

    private func buildFooter(_ presentation: TodayCardPresentation) -> some View {
        HStack(spacing: 4) {
            Text(presentation.footerLabel)
                .lineLimit(1)
            if let date = presentation.date {
                Text(verbatim: "·")
                Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
            }
            if let note = presentation.footerNote {
                Text(verbatim: "·")
                Text(note)
            }
        }
        .font(.caption2)
        .foregroundStyle(.tertiary)
    }
}

// MARK: - Hint

/// A card's line about another card's cause (a review that may come from a
/// crash spike).
struct TodayHintLabel: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "flame.fill")
            .font(.caption.weight(.medium))
            .foregroundStyle(.red)
            .lineLimit(2)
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
    let action: (() -> Void)?

    private var presentation: TodayMetricPresentation { TodayMetricPresentation(metric: metric) }

    var body: some View {
        if let action {
            Button(action: action) { buildContent() }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityIdentifier("today.metric.\(metric.kind.rawValue)")
        } else {
            buildContent()
                .accessibilityIdentifier("today.metric.\(metric.kind.rawValue)")
        }
    }

    private func buildContent() -> some View {
        let presentation = self.presentation
        return VStack(alignment: .leading, spacing: 6) {
            Label(presentation.title, systemImage: presentation.systemImage)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .labelStyle(TodaySectionLabelStyle(tint: presentation.tint))
                .lineLimit(1)
            Text(presentation.value)
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(presentation.caption)
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .stackSurface(padding: 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Review card

/// One card of the New reviews carousel.
struct TodayReviewCardView: View {

    let item: TodayFeedCard
    let review: DashboardReview
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HomeAppIconView(url: review.iconURL, size: 24)
                    Text(review.appName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if item.isNew {
                        TodayNewBadge()
                    }
                }
                HomeStarsView(rating: review.review.rating)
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
                    Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 250, height: 150, alignment: .topLeading)
            .stackSurface(padding: 12)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today.card.review")
    }
}
