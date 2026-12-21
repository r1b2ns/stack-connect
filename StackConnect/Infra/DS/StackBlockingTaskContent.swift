import SwiftUI

// The running phase's content shared by the app-blocking screens (account
// deletion, the full backup's export and import progress): the accounts
// card with a status per account, the steps card, the scroll that keeps the
// running account in view, and their words.

// MARK: - Copy

/// Words every blocking screen says the same way.
enum StackBlockingTaskCopy {

    static func stepCounter(_ current: Int, of total: Int) -> String {
        String(localized: "Step \(current) of \(total)", comment: "Account deletion screen: which step of how many is running.")
    }

    static var lockedFooter: String {
        String(localized: "StackConnect is locked until this finishes. Keep the app open.", comment: "Account deletion screen: footer while the deletion runs and the app takes no input.")
    }

    static var waiting: String {
        String(localized: "Waiting", comment: "Account deletion screen (Delete All Accounts): status of an account not deleted yet.")
    }

    /// VoiceOver's word for a step's state.
    static func stateDescription(_ state: StackStepState) -> String {
        switch state {
        case .pending:
            return waiting
        case .active:
            return String(localized: "In progress", comment: "Account deletion step state (VoiceOver): running now.")
        case .done:
            return String(localized: "Done")
        case .warning:
            return String(localized: "Needs attention", comment: "Account deletion step state (VoiceOver): finished, but something couldn't be removed.")
        case .failed:
            return String(localized: "Failed")
        }
    }

    /// "42%".
    static func percent(_ progress: Double) -> String {
        progress.formatted(.percent.precision(.fractionLength(0)))
    }
}

// MARK: - Steps

/// One step of the steps card.
struct StackBlockingTaskStep: Equatable, Identifiable {
    let id: String
    var title: String
    var detail: String?
    var state: StackStepState = .pending
}

/// The steps of the operation on a card, divided rows.
struct StackBlockingTaskStepsCard: View {

    let steps: [StackBlockingTaskStep]
    /// Shows the detail of pending steps too; otherwise only the running
    /// step's and a warning's.
    var showsPendingDetail = true
    let accessibilityIdentifier: String

    var body: some View {
        StackBlockingTaskCard {
            ForEach(steps) { step in
                StackProgressStepRow(
                    title: step.title,
                    detail: step.detail,
                    state: step.state,
                    stateDescription: StackBlockingTaskCopy.stateDescription(step.state),
                    showsPendingDetail: showsPendingDetail
                )
                if step.id != steps.last?.id {
                    Divider()
                        .padding(.leading, 34)
                }
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

// MARK: - Accounts

/// One account of the accounts card: its tile, name and where it stands.
struct StackBlockingTaskAccountRow: Equatable, Identifiable {

    enum Tone: Equatable {
        case waiting
        case running
        case success
        case warning
        case danger

        var color: Color {
            switch self {
            case .waiting: return .secondary
            case .running: return .accentColor
            case .success: return .green
            case .warning: return .orange
            case .danger:  return .red
            }
        }
    }

    let id: String
    let name: String
    let iconName: String
    let iconColor: Color
    var statusText: String
    var tone: Tone

    var isRunning: Bool { tone == .running }
}

/// The accounts the operation goes through, one status each (Delete All
/// Accounts, a backup import with several accounts).
struct StackBlockingTaskAccountsCard: View {

    let rows: [StackBlockingTaskAccountRow]
    var accessibilityIdentifier: String?

    var body: some View {
        StackBlockingTaskCard {
            ForEach(rows) { row in
                HStack(spacing: 10) {
                    StackIconTile(systemName: row.iconName, color: row.iconColor, size: 24, font: .caption)
                        .accessibilityHidden(true)
                    Text(row.name)
                        .fontWeight(row.isRunning ? .semibold : .regular)
                        .lineLimit(1)
                    Spacer()
                    Text(row.statusText)
                        .font(.footnote)
                        .foregroundStyle(row.tone.color)
                        .lineLimit(1)
                }
                .frame(minHeight: 40)
                .accessibilityElement(children: .combine)
                .id(row.id)
                if row.id != rows.last?.id {
                    Divider()
                }
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier ?? "")
    }
}

// MARK: - Scrolling

/// The running phase's scrolling middle: `content` scrolls between the pinned
/// header and footer, and the row whose id is `scrollTarget` (the running
/// account) is kept in view, without animation under Reduce Motion.
struct StackBlockingTaskScroll<Content: View>: View {

    let scrollTarget: String?
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 20, content: content)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: scrollTarget) { _, id in
                guard let id else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    proxy.scrollTo(id)
                }
            }
        }
    }
}
