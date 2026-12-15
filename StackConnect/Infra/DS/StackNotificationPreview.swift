import SwiftUI

// Drawings of notifications, for screens that explain alerts (the push
// onboarding): a banner as the lock screen or a list shows it, and the
// expanded ("rich") form with its action rows. Illustrations, not system
// UI: the caller describes them to VoiceOver as a whole.

// MARK: - Banner

/// `{tile} title ——— when` / `body`, on a card.
struct StackNotificationBannerRow: View {

    enum Style {
        /// Over a wallpaper: translucent light card, compact tile.
        case lockScreen
        /// In a list: grouped-background card, bigger tile.
        case list
    }

    let monogram: String
    let color: Color
    let title: String
    let message: String
    let when: String
    var style: Style = .list

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StackMonogramTile(text: monogram, color: color, size: style == .lockScreen ? 30 : 34)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Text(when)
                        .font(.caption)
                        .foregroundStyle(style == .lockScreen ? Color(white: 0.42) : .secondary)
                }
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(style == .lockScreen ? Color(white: 0.11) : .secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(style == .lockScreen ? Color(white: 0.11) : .primary)
        .padding(.horizontal, 12)
        .padding(.vertical, style == .lockScreen ? 10 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var background: Color {
        switch style {
        case .lockScreen: return Color(white: 0.96).opacity(0.97)
        case .list:       return Color(.secondarySystemGroupedBackground)
        }
    }
}

// MARK: - Rich notification

/// What an expanded notification shows.
struct StackRichNotificationContent: Equatable {

    struct Meta: Equatable, Hashable {
        let key: String
        let value: String
    }

    struct LogLine: Equatable, Hashable {
        enum Tone: Equatable, Hashable {
            case plain
            case failure
            case secondary
        }
        let text: String
        let tone: Tone
    }

    struct Action: Equatable, Hashable {
        let title: String
        var hint: String?
        var isDestructive = false
    }

    let monogram: String
    let color: Color
    /// The app line of the header ("App Store Connect", "Revenue · Checkout").
    let app: String
    let title: String
    var stars: String?
    var quote: String?
    var log: [LogLine] = []
    /// A tester's screenshot (drawn) with their comment.
    var screenshotQuote: String?
    var meta: [Meta] = []
    var actions: [Action] = []
}

/// The expanded notification card, then its actions below, as iOS shows a
/// pressed notification. Light, whatever the appearance: it sits on a
/// drawn lock screen.
struct StackRichNotificationCard: View {

    let content: StackRichNotificationContent
    /// "now".
    let when: String

    private let ink = Color(white: 0.11)
    private let secondaryInk = Color(white: 0.42)
    private let surface = Color(white: 0.96).opacity(0.98)
    private let hairline = Color(white: 0.9)

    var body: some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                buildHeader()
                Rectangle().fill(hairline).frame(height: 1)
                buildBody()
            }
            .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

            if !content.actions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(content.actions.enumerated()), id: \.offset) { index, action in
                        if index > 0 { Rectangle().fill(hairline).frame(height: 1) }
                        buildAction(action)
                    }
                }
                .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .foregroundStyle(ink)
        .environment(\.colorScheme, .light)
    }

    private func buildHeader() -> some View {
        HStack(spacing: 10) {
            StackMonogramTile(text: content.monogram, color: content.color, size: 26)
            Text(content.app)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color(white: 0.23))
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(when)
                .font(.caption)
                .foregroundStyle(secondaryInk)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func buildBody() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(content.title)
                .font(.subheadline.weight(.semibold))
            if let stars = content.stars {
                Text(verbatim: stars)
                    .font(.title3)
                    .foregroundStyle(Color(red: 194 / 255, green: 65 / 255, blue: 12 / 255))
            }
            if let quote = content.quote {
                Text(quote)
                    .font(.footnote)
            }
            if !content.log.isEmpty {
                buildLog()
            }
            if let screenshotQuote = content.screenshotQuote {
                HStack(alignment: .top, spacing: 10) {
                    buildScreenshot()
                    Text(screenshotQuote)
                        .font(.footnote)
                }
            }
            if !content.meta.isEmpty {
                VStack(spacing: 0) {
                    ForEach(content.meta, id: \.self) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(row.key)
                                .foregroundStyle(secondaryInk)
                            Spacer(minLength: 8)
                            Text(row.value)
                                .fontWeight(.medium)
                                .multilineTextAlignment(.trailing)
                        }
                        .font(.footnote)
                        .padding(.vertical, 3)
                        .overlay(alignment: .top) { Rectangle().fill(Color(white: 0.93)).frame(height: 1) }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildLog() -> some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(content.log, id: \.self) { line in
                Text(verbatim: line.text)
                    .foregroundStyle(color(of: line.tone))
            }
        }
        .font(.system(.caption2, design: .monospaced))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func buildScreenshot() -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.82)], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(ink, lineWidth: 3))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.red, lineWidth: 2).frame(width: 34, height: 22))
            .frame(width: 64, height: 120)
    }

    private func buildAction(_ action: StackRichNotificationContent.Action) -> some View {
        HStack {
            Text(action.title)
                .foregroundStyle(action.isDestructive ? Color.red : Color(red: 0, green: 98 / 255, blue: 204 / 255))
            Spacer(minLength: 8)
            if let hint = action.hint {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(Color(white: 0.56))
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
    }

    private func color(of tone: StackRichNotificationContent.LogLine.Tone) -> Color {
        switch tone {
        case .plain:     return Color(white: 0.9)
        case .failure:   return Color(red: 1, green: 105 / 255, blue: 97 / 255)
        case .secondary: return Color(white: 0.68)
        }
    }
}

#Preview {
    VStack(spacing: 16) {
        StackNotificationBannerRow(monogram: "AS", color: .blue, title: "Checkout 2.4 was approved",
                                   message: "Ready for Distribution.", when: "2m")
        StackRichNotificationCard(content: StackRichNotificationContent(
            monogram: "AS", color: .blue, app: "App Store Connect", title: "Checkout 2.4 was approved",
            meta: [.init(key: "Version", value: "2.4 (512)")],
            actions: [.init(title: "Release Now", hint: "Requires Face ID"), .init(title: "Open in StackConnect")]), when: "now")
    }
    .padding()
    .background(Color.indigo)
}
