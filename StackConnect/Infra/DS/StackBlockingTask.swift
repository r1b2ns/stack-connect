import SwiftUI

// The pieces of a screen that blocks the app while a long, best-effort
// operation runs, then shows its result: the account deletion screen
// (`AccountDeletionView`) and the webhook removal after a lapsed push
// subscription (`PushWebhookRemovalView`).

// MARK: - Layout

/// The running phase: header and progress pinned at the top, the footer at
/// the bottom, `content` (rows, steps) scrolling in between.
struct StackBlockingTaskRunningLayout<Header: View, Progress: View, Content: View, Footer: View>: View {

    @ViewBuilder let header: () -> Header
    @ViewBuilder let progress: () -> Progress
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header()
            progress()
            content()
            footer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 32)
        .padding(.bottom, 16)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }
}

/// The result phase: the icon, title, body and `details` scrolling, the
/// `actions` pinned at the bottom.
struct StackBlockingTaskResultLayout<Details: View, Actions: View>: View {

    let outcome: StackBlockingTaskOutcome?
    let title: String
    let message: String
    @ViewBuilder let details: () -> Details
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let outcome {
                        StackBlockingTaskResultIcon(outcome: outcome)
                    }
                    Text(title)
                        .font(.title.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text(message)
                        .font(.body)
                        .foregroundStyle(.secondary)
                    details()
                }
                .padding(.top, 48)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            actions()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Running

/// The running phase's header: a provider tile, an optional eyebrow, the
/// title and what is being done.
struct StackBlockingTaskHeader: View {

    let iconName: String
    let iconColor: Color
    var eyebrow: String?
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StackIconTile(systemName: iconName, color: iconColor, size: 56, font: .title)
                .accessibilityHidden(true)
            if let eyebrow {
                Text(eyebrow)
                    .font(.footnote.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.orange)
            }
            Text(title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

/// The bar over everything the operation runs, with "Step 2 of 5" and the
/// percentage; one VoiceOver element.
struct StackBlockingTaskProgress: View {

    /// 0…1.
    let progress: Double
    let counterText: String
    let percentText: String
    let accessibilityIdentifier: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 6) {
            ProgressView(value: progress)
                .tint(.accentColor)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.4), value: progress)
            HStack {
                Text(counterText)
                Spacer()
                Text(percentText)
                    .monospacedDigit()
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(counterText)
        .accessibilityValue(percentText)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

/// "StackConnect is locked until this finishes."
struct StackBlockingTaskFooter: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "lock.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
    }
}

/// The rounded grouped card the rows and steps sit on.
struct StackBlockingTaskCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, 14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Result

/// How the operation ended.
enum StackBlockingTaskOutcome: Equatable {
    case success
    /// Done, with something left to check.
    case warning
    case failed
}

/// The result's 64 pt symbol: a green check, an orange triangle or a red
/// cross.
struct StackBlockingTaskResultIcon: View {
    let outcome: StackBlockingTaskOutcome

    var body: some View {
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .frame(width: 64, height: 64)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch outcome {
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .failed:  return "xmark.circle.fill"
        }
    }

    private var color: Color {
        switch outcome {
        case .success: return .green
        case .warning: return .orange
        case .failed:  return .red
        }
    }
}

/// A result summary line: "Push webhooks removed · 3 of 4".
struct StackBlockingTaskSummaryRow: Equatable, Identifiable {
    enum Tone: Equatable {
        case normal
        case success
        case warning
        case danger
        case secondary

        var color: Color {
            switch self {
            case .normal:    return .primary
            case .success:   return .green
            case .warning:   return .orange
            case .danger:    return .red
            case .secondary: return .secondary
            }
        }
    }

    var id: String { label }
    let label: String
    let value: String
    var tone: Tone = .normal
}

/// The result's summary lines, on a card.
struct StackBlockingTaskSummary: View {
    let rows: [StackBlockingTaskSummaryRow]

    var body: some View {
        StackBlockingTaskCard {
            ForEach(rows) { row in
                HStack(spacing: 12) {
                    Text(row.label)
                    Spacer()
                    Text(row.value)
                        .foregroundStyle(row.tone.color)
                        .monospacedDigit()
                }
                .frame(minHeight: 40)
                .accessibilityElement(children: .combine)
                if row.id != rows.last?.id {
                    Divider()
                }
            }
        }
    }
}

/// Something left to check (a webhook that stayed on a provider), with a
/// link to the page where the user can remove it.
struct StackBlockingTaskLeftover: View {
    let message: String
    var linkTitle: String?
    var url: URL?
    let linkIdentifier: String
    let onOpen: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            StackNoteBox(text: message, systemImage: "exclamationmark.triangle.fill", tint: .orange)
            if let linkTitle, let url {
                Button(linkTitle) {
                    onOpen()
                    openURL(url)
                }
                .accessibilityIdentifier(linkIdentifier)
            }
        }
    }
}

/// The result's buttons: "Try Again" (prominent) over the bordered close
/// button when the operation can run again, otherwise the close button
/// alone, prominent.
struct StackBlockingTaskActions: View {

    let showsTryAgain: Bool
    let tryAgainTitle: String
    let tryAgainIdentifier: String
    let closeTitle: String
    let closeIdentifier: String
    let onTryAgain: () -> Void
    let onClose: () -> Void

    var body: some View {
        if showsTryAgain {
            Button(action: onTryAgain) {
                Text(tryAgainTitle)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(tryAgainIdentifier)
            Button(action: onClose) {
                Text(closeTitle)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier(closeIdentifier)
        } else {
            Button(action: onClose) {
                Text(closeTitle)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(closeIdentifier)
        }
    }
}
