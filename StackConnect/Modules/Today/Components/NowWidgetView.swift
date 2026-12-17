import SwiftUI

/// The frame every widget of Now shares (plan `now-tab.md` §4): a header
/// (the widget's name, a button to the widget's screen), the content, and an
/// optional footer ("See all").
struct NowWidgetView<Content: View, Footer: View>: View {

    let kind: NowWidgetKind
    /// The pinned target's name, after the title.
    private let subtitle: String?
    private let onHeaderTap: (() -> Void)?
    private let content: Content
    private let footer: Footer
    @Environment(\.nowEnterEditMode) private var enterEditMode

    init(
        kind: NowWidgetKind,
        subtitle: String? = nil,
        onHeaderTap: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.kind = kind
        self.subtitle = subtitle
        self.onHeaderTap = onHeaderTap
        self.content = content()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NowWidgetHeader(kind: kind, subtitle: subtitle, onTap: onHeaderTap)
                // Live and Needs attention: a long press on a card shows its
                // context menu, so the header is where it enters edit mode
                // (Now adds that to every other widget as a whole).
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.5).onEnded { _ in enterEditMode?(.longPress) },
                    including: kind.hasDismissibleCards && enterEditMode != nil ? .all : .subviews
                )
            content
            footer
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(kind.section?.identifier ?? "now.widget.\(kind.analyticsValue)")
    }
}

extension NowWidgetView where Footer == EmptyView {

    init(kind: NowWidgetKind, subtitle: String? = nil, onHeaderTap: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.init(kind: kind, subtitle: subtitle, onHeaderTap: onHeaderTap, content: content, footer: { EmptyView() })
    }
}

// MARK: - See all

/// A list widget's footer: "See All · 12", the widget's full list.
struct NowWidgetSeeAllButton: View {

    let kind: NowWidgetKind
    let total: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(NowWidgetCopy.seeAll(total: total))
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("now.widget.\(kind.analyticsValue).seeAll")
    }
}

// MARK: - Empty

/// A widget with nothing to show: its empty text in a card (edit mode shows
/// every widget of the layout, an empty one included).
struct NowWidgetEmptyView: View {

    let kind: NowWidgetKind

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: NowWidgetCopy.systemImage(kind))
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(NowWidgetCopy.empty(kind))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .stackSurface(padding: 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("now.widget.\(kind.analyticsValue).empty")
    }
}

// MARK: - Copy

enum NowWidgetCopy {

    /// The widget's empty text (the widget on Now in edit mode, its full
    /// list).
    static func empty(_ kind: NowWidgetKind) -> String {
        switch kind {
        case .numbers:
            return String(localized: "now.widget.empty.numbers", defaultValue: "No numbers yet. They show once your accounts have synced.",
                          comment: "Now: the Numbers widget with nothing to show (edit mode shows it so it can be moved or removed).")
        default:
            return NowWidgetListCopy.emptyMessage(kind)
        }
    }

    /// The widget's symbol.
    static func systemImage(_ kind: NowWidgetKind) -> String {
        if let section = kind.section { return section.systemImage }
        switch kind {
        case .releaseRadar: return "airplane.departure"
        case .betaFeedback: return "bubble.left.and.text.bubble.right.fill"
        case .realtime:     return "person.2.wave.2.fill"
        case .stability:    return "checkmark.shield.fill"
        case .remoteConfig: return "slider.horizontal.3"
        case .projectSpotlight: return "folder.fill"
        case .pipelinesHealth: return "arrow.triangle.2.circlepath"
        case .pullRequests: return "arrow.triangle.pull"
        case .expirations: return "key.fill"
        case .ratings: return "star.fill"
        default:            return "square.grid.2x2"
        }
    }

    /// The widget's glyph colour.
    static func tint(_ kind: NowWidgetKind) -> Color {
        if let section = kind.section { return section.tint }
        switch kind {
        case .releaseRadar: return .blue
        case .betaFeedback: return .purple
        case .realtime:     return .teal
        case .stability:    return .green
        case .remoteConfig: return .teal
        case .projectSpotlight: return .blue
        case .pipelinesHealth: return .purple
        case .pullRequests: return .green
        case .expirations: return .orange
        case .ratings: return .orange
        default:            return .accentColor
        }
    }

    /// "See All · 12": opens the widget's full list.
    static func seeAll(total: Int) -> String {
        String(localized: "now.widget.seeAll", defaultValue: "See All · \(total)",
               comment: "Now: footer button of a list widget that opens its full list. The argument is the number of items in the list.")
    }

    /// The widget's name (the full list's title).
    static func title(_ kind: NowWidgetKind) -> String {
        if let section = kind.section { return section.title }
        switch kind {
        case .releaseRadar:
            return String(localized: "now.widget.title.releaseRadar", defaultValue: "Release Radar",
                          comment: "Now: title of the widget that shows where each app version stands in the stores (in review, rejected, rolling out, live).")
        case .betaFeedback:
            return String(localized: "now.widget.title.betaFeedback", defaultValue: "Beta Feedback",
                          comment: "Now: title of the widget that shows the latest feedback and crashes sent by TestFlight testers.")
        case .realtime:
            return String(localized: "now.widget.title.realtime", defaultValue: "Realtime",
                          comment: "Now: title of the widget that shows a Firebase project's users of the last 30 minutes. The project's name follows it.")
        case .stability:
            return String(localized: "now.widget.title.stability", defaultValue: "Stability",
                          comment: "Now: title of the widget that shows a Firebase project's crash-free users and its versions that crash the most. The project's name follows it.")
        case .remoteConfig:
            return String(localized: "now.widget.title.remoteConfig", defaultValue: "Remote Config",
                          comment: "Now: title of the widget that shows a Firebase project's active Remote Config template. Remote Config is a Firebase product name. The project's name follows it.")
        case .ratings:
            return String(localized: "now.widget.title.ratings", defaultValue: "Ratings",
                          comment: "Now: title of the widget that shows the average rating of the apps' reviews and how they spread over 1 to 5 stars.")
        case .expirations:
            return String(localized: "now.widget.title.expirations", defaultValue: "Expirations",
                          comment: "Now: title of the widget that shows the signing certificates and provisioning profiles that expire soon.")
        case .pullRequests:
            return String(localized: "now.widget.title.pullRequests", defaultValue: "Pull Requests",
                          comment: "Now: title of the widget that shows the open pull and merge requests of the watched repositories.")
        case .pipelinesHealth:
            return String(localized: "now.widget.title.pipelinesHealth", defaultValue: "CI/CD Health",
                          comment: "Now: title of the widget that shows the recent CI/CD runs of each watched repository.")
        case .projectSpotlight:
            return String(localized: "now.widget.title.projectSpotlight", defaultValue: "Project Spotlight",
                          comment: "Now: title of the widget that shows one of the user's projects: its current version, CI/CD and reviews. The project's name follows it.")
        default:
            return TodayCopy.title
        }
    }
}
