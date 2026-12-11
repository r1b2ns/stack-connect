import SwiftUI

/// How a live CI run reads on Today's Live card, whatever it builds
/// (plan `today.md` §7): "ios-release #20261209.3" with its state (Queued,
/// Running, Waiting for approval), the run's stages (or jobs) as a strip,
/// "Test · Run UI tests · 10:55" and "push by Rubens Machion on
/// deploy/qa/contoso". No store wording: a delivery's run reads the same until
/// its build shows up in a store.
enum TodayRunPresentation {

    // MARK: Title

    /// "ios-release #20261209.3"; the workflow alone without a number; the
    /// repository without a workflow name.
    static func title(_ run: CodePipelineRun, repository: CodeRepository) -> String {
        guard let name = run.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return repository.name }
        guard let number = run.runNumber, !number.isEmpty else { return name }
        return "\(name) #\(number)"
    }

    // MARK: State

    enum Phase: Equatable {
        case queued
        case running
        /// Nothing runs: a stage waits for someone to approve it.
        case awaitingApproval
    }

    static func phase(_ run: CodePipelineRun, progress: CodePipelineRunProgress?) -> Phase {
        if progress?.isAwaitingApproval == true { return .awaitingApproval }
        let somethingRuns = progress?.segments.contains { $0.state == .running } ?? false
        if run.state == .queued && !somethingRuns { return .queued }
        return .running
    }

    static func stateTitle(_ phase: Phase) -> String {
        switch phase {
        case .queued:  return CodePipelineStatus.queued.title
        case .running: return CodePipelineStatus.running.title
        case .awaitingApproval:
            return String(localized: "today.run.state.awaitingApproval", defaultValue: "Waiting for approval",
                          comment: "Today live run card: the CI run waits for someone to approve its next stage (a compact state label).")
        }
    }

    static func tint(_ phase: Phase) -> Color {
        switch phase {
        case .queued:           return .gray
        case .running:          return .blue
        case .awaitingApproval: return .orange
        }
    }

    // MARK: Strip

    /// The run's stages (or jobs): done green, running blue, failed red,
    /// waiting for approval orange, not started grey; the current one
    /// highlighted. One indeterminate segment when the stages are unknown.
    static func segments(_ run: CodePipelineRun, progress: CodePipelineRunProgress?) -> [StackStageStrip.Segment] {
        guard let progress, !progress.segments.isEmpty else {
            let phase = phase(run, progress: progress)
            return [StackStageStrip.Segment(id: "run", title: nil, color: tint(phase), isHighlighted: true,
                                            isActive: phase == .running)]
        }
        return StackStageStrip.segments(stages(progress))
    }

    /// The run's stages (or jobs) as plain values, the current one
    /// highlighted: what `segments` draws, and what the CI run Live Activity
    /// stores (`CILiveActivityContent`), so both read the same. Empty when
    /// the stages are unknown.
    static func stages(_ progress: CodePipelineRunProgress?) -> [StackStageStrip.Stage] {
        guard let progress else { return [] }
        let current = progress.currentIndex
        return progress.segments.enumerated().map { index, segment in
            StackStageStrip.Stage(title: segmentTitle(segment), tone: tone(segment.state),
                                  isHighlighted: index == current, isActive: index == current && segment.state == .running)
        }
    }

    /// The stage's (or job's) name; "+3" for the folded tail.
    static func segmentTitle(_ segment: CodePipelineRunProgress.Segment) -> String {
        if let name = segment.name { return name }
        return "+\(segment.foldedCount ?? 0)"
    }

    static func color(_ state: CodePipelineJobDisplayState) -> Color {
        tone(state).color
    }

    static func tone(_ state: CodePipelineJobDisplayState) -> StackStageStrip.Tone {
        switch state {
        case .succeeded, .neutral:                             return .done
        case .running:                                         return .running
        case .failed:                                          return .failed
        case .manual:                                          return .attention
        case .queued, .waiting, .notRun, .cancelled, .skipped: return .pending
        }
    }

    /// "Test, stage 2 of 3" (stages), "Archive, job 2 of 2" (jobs), or the
    /// state alone when the stages are unknown.
    static func stripLabel(_ run: CodePipelineRun, progress: CodePipelineRunProgress?) -> String {
        guard let progress, !progress.segments.isEmpty else { return stateTitle(phase(run, progress: progress)) }
        let index = progress.currentIndex ?? progress.segments.count - 1
        let segment = progress.segments[index]
        let title = segment.name ?? segment.job ?? segmentTitle(segment)
        if progress.isStages {
            return TodayDeliveryPresentation.stageProgress(title: title, position: index + 1, count: progress.segments.count)
        }
        let position = index + 1
        let count = progress.segments.count
        return String(localized: "today.run.jobProgress", defaultValue: "\(title), job \(position) of \(count)",
                      comment: "Today live run card, read by VoiceOver and shown at large text sizes: the CI job running and its position among the run's jobs. Arguments: the job's name; its position (1-based); how many jobs there are.")
    }

    // MARK: Status line

    /// "Test · Run UI tests · 10:55" (the stage, its job, the run's time),
    /// "Archive and upload · 3:20" (a job), or "10:55 elapsed" when the
    /// stages are unknown.
    static func statusLine(_ run: CodePipelineRun, progress: CodePipelineRunProgress?, now: Date) -> String {
        let elapsed = TodayDeliveryPresentation.elapsedText(now.timeIntervalSince(run.startedAt ?? now))
        guard let current = progress?.current else {
            return String(localized: "today.run.line.elapsed", defaultValue: "\(elapsed) elapsed",
                          comment: "Today live run card: how long the CI run has been going, when its stages are unknown. The argument is a duration like 10:55 or 1:02:05.")
        }
        let parts = [current.name, current.job].compactMap { $0 }.filter { !$0.isEmpty }
        return (parts + [elapsed]).joined(separator: " · ")
    }

    /// "push by Rubens Machion on deploy/qa/contoso", "scheduled on main",
    /// "PR #12 by avery on feature/maps"; the branch alone when the host
    /// says neither what nor who started it.
    /// `host` picks the merge request form ("!12 by avery" on GitLab).
    static func triggerLine(_ run: CodePipelineRun, host: CodeHostKind) -> String? {
        let trigger = CodeBrowsingCopy.trigger(of: run, host: host)
        switch (trigger, run.branch) {
        case let (trigger?, branch?):
            return String(localized: "today.run.triggerOnBranch", defaultValue: "\(trigger) on \(branch)",
                          comment: "Today run and delivery cards: what started the CI run and on which branch. Arguments: e.g. 'push by Rubens', 'manual by avery', 'scheduled', 'PR #12 by avery' (lowercase); the branch, e.g. deploy/qa/contoso.")
        case let (trigger?, nil):
            return trigger
        case let (nil, branch?):
            return branch
        case (nil, nil):
            return nil
        }
    }
}
