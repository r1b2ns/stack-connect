import SwiftUI

// MARK: - First load

/// A placeholder card per account loading for the first time (prototype
/// board 6).
struct TodaySkeletonCard: View {

    let account: TodayAccountState

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 9)
                .fill(Color.gray.opacity(0.2))
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 8) {
                Text(String(localized: "today.loading", defaultValue: "Loading \(account.name)…",
                            comment: "Today: placeholder card while an account loads for the first time. The argument is the account's name."))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.gray.opacity(0.15))
                    .frame(height: 10)
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.gray.opacity(0.15))
                    .frame(width: 140, height: 10)
            }
            Spacer(minLength: 0)
            ProgressView()
        }
        .stackSurface()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today.loading")
    }
}

// MARK: - Account alert row

/// A discreet row at the top of Now about one account: an icon, a title,
/// the account's service and a trailing button. Shared by the "Couldn't
/// update" and "Sign in again" rows.
struct TodayAccountAlertRow: View {

    let systemImage: String
    let tint: Color
    let title: String
    let subtitle: String
    let buttonTitle: String
    let analyticsButton: AnalyticsButton
    let identifier: String
    let buttonIdentifier: String
    let action: () -> Void
    /// The whole row is tappable too (same action, the button alone tracks).
    var isRowTappable = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.footnote.weight(.medium))
                    .lineLimit(2)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            StackTrackedButton(analyticsButton, on: .today, action: action) {
                Text(buttonTitle)
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 30)
            }
            .buttonStyle(.bordered)
            .tint(isRowTappable ? tint : nil)
            .accessibilityIdentifier(buttonIdentifier)
        }
        .stackSurface(cornerRadius: 12, padding: 10)
        .contentShape(Rectangle())
        .onTapGesture { if isRowTappable { action() } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: - Failed account

/// The discreet row of an account whose sync failed, with "Try again"; the
/// rest of Today fills in (§9 rule 9).
struct TodayFailedAccountRow: View {

    let account: TodayAccountState
    let onRetry: () -> Void

    var body: some View {
        TodayAccountAlertRow(
            systemImage: "exclamationmark.arrow.circlepath",
            tint: .orange,
            title: String(localized: "today.failed.title", defaultValue: "Couldn't update \(account.name)",
                          comment: "Today: discreet row of an account whose last sync failed. The argument is the account's name."),
            subtitle: account.provider.displayName,
            buttonTitle: String(localized: "Try Again"),
            analyticsButton: .tryAgain,
            identifier: "today.failed",
            buttonIdentifier: "today.failed.retry",
            action: onRetry
        )
    }
}

// MARK: - Sign in again

/// The row of an account whose personal sign-in (Apple ID, Google) must be
/// entered again (restored from a backup, or expired): opens the reconnect
/// wizard. Neutral wording: it never names the Apple ID.
struct TodaySignInAccountRow: View {

    let account: TodayAccountState
    let onSignIn: () -> Void

    var body: some View {
        TodayAccountAlertRow(
            systemImage: "person.crop.circle.badge.exclamationmark",
            tint: .orange,
            title: TodaySignInCopy.title(account.name),
            subtitle: account.provider.displayName,
            buttonTitle: String(localized: "Sign In"),
            analyticsButton: .signInAgain,
            identifier: "today.signInRow.\(account.id)",
            buttonIdentifier: "today.signInRow.button",
            action: onSignIn,
            isRowTappable: true
        )
    }
}

// MARK: - No accounts

/// No account at all: what Today is, and the account wizard (§9 rule 8).
struct TodayNoAccountsCard: View {

    let onConnect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StackIconTile(systemName: "dot.radiowaves.left.and.right", color: .blue, size: 44, font: .title2)
            Text(String(localized: "today.empty.title", defaultValue: "Your day across every account",
                        comment: "Today with no account: title of the card that explains the screen."))
                .font(.title3.weight(.semibold))
            Text(String(localized: "today.empty.message",
                        defaultValue: "Connect an account to see what's live, what needs your attention, your numbers and new reviews, all in one place.",
                        comment: "Today with no account: what the screen shows once an account is connected."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            StackTrackedButton(.addAccount, on: .today, action: onConnect) {
                Text(String(localized: "today.empty.connect", defaultValue: "Connect an Account",
                            comment: "Today with no account: button that opens the account wizard."))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .accessibilityIdentifier("today.empty.connect")
        }
        .stackSurface(padding: 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("today.empty")
    }
}

// MARK: - Quiet

/// Accounts are connected and nothing has data right now.
struct TodayQuietCard: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.largeTitle)
                .foregroundStyle(.green)
                .accessibilityHidden(true)
            Text(String(localized: "today.quiet.title", defaultValue: "Nothing needs you right now",
                        comment: "Today when no card has data: title."))
                .font(.headline)
            Text(String(localized: "today.quiet.message",
                        defaultValue: "Releases, reviews and numbers show up here as soon as your accounts have something new.",
                        comment: "Today when no card has data: message."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .stackSurface(padding: 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("today.quiet")
    }
}

// MARK: - All apps and accounts

/// The row at the top of Now: the Accounts list (same screen as Settings ›
/// Accounts).
struct TodayAllAppsRow: View {

    let action: () -> Void

    var body: some View {
        // Tracked by the view model (`now_all_apps_opened`).
        Button(action: action) {
            HStack(spacing: 12) {
                StackIconTile(systemName: "apps.iphone", color: .blue, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(TodayCopy.allAppsAndAccounts)
                        .font(.subheadline.weight(.semibold))
                    Text(String(localized: "now.allApps.subtitle", defaultValue: "Every connected account",
                                comment: "Now: subtitle of the row at the top that opens the accounts list (the same screen as Settings › Accounts)."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .stackSurface(padding: 12)
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityIdentifier("today.allApps")
    }
}

// MARK: - Copy

enum TodayCopy {
    /// The screen title, same text as the tab (`RootTab.title(featureFlags:)`).
    static var title: String {
        String(localized: "today.tab.title", defaultValue: "Now", comment: "Now tab title and screen title (flag today): the board of widgets with what is live, what needs attention and the numbers of every account. Kept as \"Now\" in every language (product name).")
    }

    /// Stands for an author the host doesn't name.
    static var someone: String {
        String(localized: "today.activity.someone", defaultValue: "Someone",
               comment: "Today: stands for the author of a comment or event when the host doesn't name them.")
    }

    /// "May be related to the 2.5.9 crash spike" (a low review's card and
    /// its Review Detail).
    static func relatedCrashSpike(appVersion: String) -> String {
        String(localized: "today.review.relatedCrashSpike", defaultValue: "May be related to the \(appVersion) crash spike",
               comment: "Today: under a low customer review written while that app version crashes clearly more than the one before. The argument is the app version, e.g. 2.5.9.")
    }

    /// "4 stars": a review's rating as VoiceOver reads it.
    static func stars(_ rating: Int) -> String {
        String(localized: "today.review.stars", defaultValue: "\(rating) stars",
               comment: "Today New reviews card, read by VoiceOver: the review's star rating (1 to 5). The argument is the number of stars.")
    }

    static var allAppsAndAccounts: String {
        String(localized: "today.allApps.title", defaultValue: "All Apps and Accounts",
               comment: "Today: row, toolbar button and screen title of the Apps Home (every account and the customizable widgets).")
    }

    /// "Live: 2 · Needs attention: 1 · New: 3", or "All quiet…".
    static func summary(_ summary: TodaySummary) -> String {
        guard !summary.isQuiet else {
            return String(localized: "today.summary.quiet", defaultValue: "All quiet across your accounts",
                          comment: "Today summary line when nothing is live and nothing needs attention.")
        }
        var parts: [String] = []
        if summary.liveCount > 0 {
            parts.append(String(localized: "today.summary.live", defaultValue: "Live: \(summary.liveCount)",
                                comment: "Today summary line: how many things are live. The argument is a count."))
        }
        if summary.attentionCount > 0 {
            parts.append(String(localized: "today.summary.attention", defaultValue: "Needs attention: \(summary.attentionCount)",
                                comment: "Today summary line: how many things need attention. The argument is a count."))
        }
        if summary.newCount > 0 {
            parts.append(String(localized: "today.summary.new", defaultValue: "New: \(summary.newCount)",
                                comment: "Today summary line: how many cards are new since the last visit. The argument is a count."))
        }
        return parts.joined(separator: " · ")
    }

    /// Offline: "Offline · Updated 12 min ago".
    static func freshness(_ freshness: TodayFreshness) -> String {
        switch freshness {
        case .updated(let minutes) where minutes < 1:
            return String(localized: "today.freshness.justNow", defaultValue: "Offline · Updated just now",
                          comment: "Today, offline: the stored data was synced less than a minute ago.")
        case .updated(let minutes) where minutes >= 60:
            let hours = minutes / 60
            return String(localized: "today.freshness.hours", defaultValue: "Offline · Updated \(hours) h ago",
                          comment: "Today, offline: how many hours ago the stored data was synced. The argument is a number of hours.")
        case .updated(let minutes):
            return String(localized: "today.freshness.minutes", defaultValue: "Offline · Updated \(minutes) min ago",
                          comment: "Today, offline: how many minutes ago the stored data was synced. The argument is a number of minutes.")
        }
    }
}
