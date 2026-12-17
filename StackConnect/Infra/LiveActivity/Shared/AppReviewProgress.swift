import Foundation

// Compiled into BOTH the app and the widget extension (project.yml lists
// this file in the extension's sources), like `AppReviewActivityAttributes`:
// the extension draws it (`AppReviewLiveActivity`), the app's tests cover it
// (`AppReviewProgressTests`). Keep it free of SwiftUI and app types
// (`StackStageStrip.Tone` is a plain enum).

/// The app review Live Activity's steps bar, folded from its content state:
/// Submitted · In Review · Approved · Live. Finished steps are done, the
/// current one active (it fills on its own, see `fillDuration`), a rejected
/// review fails the In Review step, the rest wait.
struct AppReviewProgress: Equatable {

    /// The four steps, in order.
    enum Step: Int, CaseIterable, Identifiable, Sendable {
        case submitted, inReview, approved, live

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .submitted: return String(localized: "Submitted", comment: "App review Live Activity: the first step of the steps bar (the version was sent to App Review).")
            case .inReview:  return String(localized: "In Review")
            case .approved:  return String(localized: "Approved", comment: "App review Live Activity: App Review approved the version.")
            case .live:      return String(localized: "Live", comment: "App review Live Activity: the last step of the steps bar (the version is on the App Store).")
            }
        }
    }

    enum Status: Equatable, Sendable {
        case done
        /// The step the version is in now.
        case active
        /// App Review rejected the version in this step.
        case failed
        case pending
    }

    /// What happens after approval, by the raw App Store state.
    enum Release: Equatable, Sendable {
        /// Approved, nothing more known (`ACCEPTED`).
        case approved
        /// `PENDING_DEVELOPER_RELEASE`: waits for the developer to release.
        case waitingForRelease
        /// `PENDING_APPLE_RELEASE`, `PROCESSING_FOR_DISTRIBUTION`.
        case releasing
    }

    /// The line under the bar, with the time in the current step ticking
    /// after it; `nil` once the review is over (rejected, live).
    enum Caption: Equatable, Sendable {
        /// "Waiting for review · 1:32:05".
        case waitingForReview
        /// "In review for 0:42".
        case inReview
        /// "Approved · 3:10".
        case approved
        /// "Approved · waiting for release · 3:10".
        case approvedWaitingForRelease
        /// "Approved · releasing · 3:10".
        case approvedReleasing
    }

    struct Item: Equatable, Identifiable, Sendable {
        let step: Step
        let status: Status
        var id: Int { step.rawValue }
        var title: String { step.title }
    }

    let items: [Item]
    /// The step the version is in (the last one once live): highlighted.
    let current: Step
    /// The colour of the current step, the badge and the Dynamic Island.
    let tone: StackStageStrip.Tone
    /// The badge: "In Review", "Approved", "Metadata Rejected", "Live"…
    let badgeTitle: String
    let caption: Caption?
    /// How long the current step's animated fill takes to (almost) fill,
    /// from `since`: a soft, typical duration so the bar visibly moves while
    /// nothing else changes; the view never fills it all the way. `nil`: no
    /// fill (the step waits on the developer, or the review is over).
    let fillDuration: TimeInterval?

    init(state: AppReviewActivityAttributes.ContentState) {
        self.init(phase: state.phase, rawState: state.state)
    }

    init(phase: AppReviewActivityAttributes.Phase, rawState: String) {
        let current: Step
        var failed: Step?
        switch phase {
        case .waiting:  current = .submitted
        case .inReview: current = .inReview
        case .approved: current = .approved
        case .rejected: current = .inReview; failed = .inReview
        case .ready:    current = .live
        }
        self.current = current
        items = Step.allCases.map { step in
            let status: Status
            if step == failed {
                status = .failed
            } else if step.rawValue < current.rawValue || (phase == .ready && step == current) {
                status = .done
            } else if step == current && failed == nil {
                status = .active
            } else {
                status = .pending
            }
            return Item(step: step, status: status)
        }

        let release = Self.release(rawState: rawState)
        switch phase {
        case .waiting:
            tone = .attention
            badgeTitle = String(localized: "Waiting for Review")
            caption = .waitingForReview
            fillDuration = 24 * 3600
        case .inReview:
            tone = .running
            badgeTitle = String(localized: "In Review")
            caption = .inReview
            fillDuration = 3600
        case .approved:
            badgeTitle = String(localized: "Approved", comment: "App review Live Activity: App Review approved the version.")
            switch release {
            case .approved:
                tone = .done
                caption = .approved
                fillDuration = 3600
            case .waitingForRelease:
                // Waits on the developer: orange, no fill.
                tone = .attention
                caption = .approvedWaitingForRelease
                fillDuration = nil
            case .releasing:
                tone = .done
                caption = .approvedReleasing
                fillDuration = 3600
            }
        case .rejected:
            tone = .failed
            badgeTitle = Self.rejectionTitle(rawState: rawState)
            caption = nil
            fillDuration = nil
        case .ready:
            tone = .done
            // "Live" for READY_FOR_DISTRIBUTION and READY_FOR_SALE alike,
            // like the bar's last step.
            badgeTitle = Step.live.title
            caption = nil
            fillDuration = nil
        }
    }

    /// The share of the current step's fill already drawn when the step
    /// begins: a timer fill starts empty, and a 1 h fill stays a sliver for
    /// minutes, so the step starts visibly under way.
    static let fillHeadStart = 0.2

    /// The colour of a step: done green, failed red, pending grey, the
    /// current step in the progress's `tone`.
    func tone(of status: Status) -> StackStageStrip.Tone {
        switch status {
        case .done:    return .done
        case .active:  return tone
        case .failed:  return .failed
        case .pending: return .pending
        }
    }

    /// The interval the current step's timer fill runs over: from a bit
    /// before `since` (`fillHeadStart` of it already drawn) to `since` +
    /// `fillDuration`. `nil` without a fill, or when stale (the activity
    /// is no longer updated: a solid segment instead).
    func fillInterval(since: Date, isStale: Bool) -> ClosedRange<Date>? {
        guard !isStale, let fillDuration, fillDuration > 0 else { return nil }
        let headStart = fillDuration * Self.fillHeadStart / (1 - Self.fillHeadStart)
        return since.addingTimeInterval(-headStart)...since.addingTimeInterval(fillDuration)
    }

    /// "In Review, step 2 of 4": VoiceOver's label for the bar.
    var accessibilityLabel: String {
        String(localized: "\(current.title), step \(current.rawValue + 1) of \(Step.allCases.count)",
               comment: "App review Live Activity: VoiceOver label of the steps bar. The placeholders are the current step's name, its position and the number of steps (In Review, step 2 of 4).")
    }

    static func release(rawState: String) -> Release {
        switch rawState {
        case "PENDING_DEVELOPER_RELEASE": return .waitingForRelease
        case "PENDING_APPLE_RELEASE", "PROCESSING_FOR_DISTRIBUTION": return .releasing
        default: return .approved
        }
    }

    /// The badge of a rejected review: the rejection's own name.
    static func rejectionTitle(rawState: String) -> String {
        switch rawState {
        case "METADATA_REJECTED": return String(localized: "Metadata Rejected")
        case "INVALID_BINARY":    return String(localized: "Invalid Binary")
        default:                  return String(localized: "Rejected")
        }
    }
}
