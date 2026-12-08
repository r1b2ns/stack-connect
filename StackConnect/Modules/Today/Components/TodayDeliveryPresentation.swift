import SwiftUI

/// How a delivery reads (Today's card, All activity's row and the delivery
/// tracker): "Amperia QA 3.6.0 (2041) on its way to TestFlight", the stage
/// strip and "CI for 4:12 · push by avery on deploy/qa/amperia".
enum TodayDeliveryPresentation {

    // MARK: Title

    static func title(_ delivery: Delivery) -> String {
        let name = subject(delivery)
        let store = storeName(delivery.store)
        switch delivery.state {
        case .running, .waitingForStore, .processing:
            return String(localized: "today.delivery.title.onItsWay", defaultValue: "\(name) on its way to \(store)",
                          comment: "Today delivery card: a build is on its way to a store. Arguments: the app with its version (e.g. Amperia QA 3.6.0 (2041)) or the repository's name; the store (TestFlight, Google Play, App Distribution or 'the stores').")
        case .ready:
            return String(localized: "today.delivery.title.ready", defaultValue: "\(name) ready in \(store)",
                          comment: "Today delivery card: the build reached the store and can be tested. Arguments: the app with its version; the store (TestFlight, Google Play…).")
        case .failed:
            return String(localized: "today.delivery.title.failed", defaultValue: "\(name) delivery failed",
                          comment: "Today delivery card: the CI run or the store processing failed. The argument is the app with its version, or the repository's name.")
        }
    }

    /// The first target with its version (and how many more apps), else
    /// the only linked app, else the repository.
    static func subject(_ delivery: Delivery) -> String {
        if let first = delivery.targets.first {
            let named = [first.app.name, first.versionLabel].compactMap { $0 }.joined(separator: " ")
            let others = delivery.targets.count - 1
            guard others > 0 else { return named }
            return String(localized: "today.delivery.moreApps", defaultValue: "\(named) +\(others)",
                          comment: "Today delivery card: a white label run delivered several apps, e.g. Amperia QA 3.6.0 (2041) +1. Arguments: the first app with its version; how many other apps (1 or more).")
        }
        if delivery.apps.count == 1, let app = delivery.apps.first { return app.name }
        return delivery.repository.name
    }

    static func storeName(_ store: DeliveryApp.Store?) -> String {
        switch store {
        case .testFlight?:      return "TestFlight"
        case .googlePlay?:      return "Google Play"
        case .appDistribution?: return "App Distribution"
        case nil:
            return String(localized: "today.delivery.store.several", defaultValue: "the stores",
                          comment: "Today delivery card: the build goes to more than one store (e.g. TestFlight and Google Play). Used as 'X on its way to the stores'.")
        }
    }

    // MARK: Stages

    static func stageTitle(_ kind: DeliveryStageKind) -> String {
        switch kind {
        case .push:
            return String(localized: "today.delivery.stage.push", defaultValue: "Push", comment: "Delivery stage: the push to the repository that started it.")
        case .ci:
            return String(localized: "today.delivery.stage.ci", defaultValue: "CI", comment: "Delivery stage: the CI pipeline run (continuous integration). Keep it short.")
        case .upload:
            return String(localized: "today.delivery.stage.upload", defaultValue: "Upload", comment: "Delivery stage: the build uploaded to the store.")
        case .processing:
            return String(localized: "today.delivery.stage.processing", defaultValue: "Processing", comment: "Delivery stage: App Store Connect processing the uploaded build.")
        case .ready:
            return String(localized: "today.delivery.stage.ready", defaultValue: "Ready", comment: "Delivery stage: the build is available to testers.")
        }
    }

    /// "CI, stage 2 of 5": the current stage (the failed one, the last one
    /// once ready) and where it sits among the delivery's stages.
    static func stageProgress(_ delivery: Delivery) -> String {
        let stages = delivery.stages
        let current = delivery.currentStage ?? stages.last
        let kind = current?.kind ?? .ci
        let position = (stages.firstIndex { $0.kind == kind } ?? 0) + 1
        return stageProgress(title: stageTitle(kind), position: position, count: stages.count)
    }

    static func stageProgress(title: String, position: Int, count: Int) -> String {
        String(localized: "today.delivery.stageProgress", defaultValue: "\(title), stage \(position) of \(count)",
               comment: "Delivery stage strip, read by VoiceOver and shown at large text sizes: the current stage and its position. Arguments: the stage (CI, Upload, Processing…); its position (1-based); how many stages there are.")
    }

    static func tint(_ state: DeliveryState) -> Color {
        switch state {
        case .running, .waitingForStore: return .blue
        case .processing:                return .orange
        case .ready:                     return .green
        case .failed:                    return .red
        }
    }

    static func tint(_ status: DeliveryStageStatus, state: DeliveryState) -> Color {
        switch status {
        case .done:       return .green
        case .current:    return tint(state)
        case .failed:     return .red
        case .notStarted, .skipped: return Color(.systemFill)
        }
    }

    // MARK: Status line

    /// "CI for 4:12 · push by avery on deploy/qa/amperia".
    static func statusLine(_ delivery: Delivery, now: Date) -> String {
        [stageLine(delivery, now: now), pushLine(delivery)].compactMap { $0 }.joined(separator: " · ")
    }

    /// "CI for 4:12", "Ready after 18:40", "Failed at CI".
    static func stageLine(_ delivery: Delivery, now: Date) -> String {
        switch delivery.state {
        case .running, .waitingForStore, .processing:
            let stage = delivery.currentStage
            let title = stageTitle(stage?.kind ?? .ci)
            let elapsed = elapsedText(now.timeIntervalSince(stage?.startedAt ?? delivery.startedAt))
            return String(localized: "today.delivery.line.inProgress", defaultValue: "\(title) for \(elapsed)",
                          comment: "Today delivery card: the current stage and how long it has lasted. Arguments: the stage (CI, Upload, Processing…); a duration like 4:12.")
        case .ready:
            let elapsed = elapsedText(delivery.totalDuration(now: now))
            return String(localized: "today.delivery.line.ready", defaultValue: "Ready after \(elapsed)",
                          comment: "Today delivery card: the build is ready; how long the whole delivery took. The argument is a duration like 18:40 or 1:02:05.")
        case .failed:
            let title = stageTitle(delivery.currentStage?.kind ?? .ci)
            return String(localized: "today.delivery.line.failed", defaultValue: "Failed at \(title)",
                          comment: "Today delivery card: the stage that failed. The argument is the stage (CI or Processing).")
        }
    }

    /// "push by avery on deploy/qa/amperia".
    static func pushLine(_ delivery: Delivery) -> String? {
        guard let branch = delivery.run.branch else { return nil }
        if let author = delivery.run.author, !author.isEmpty {
            return String(localized: "today.delivery.line.push", defaultValue: "push by \(author) on \(branch)",
                          comment: "Today delivery card: who pushed and to which branch. Arguments: a login or name; the branch (e.g. deploy/qa/voltta). Lowercase: it follows a ' · '.")
        }
        return String(localized: "today.delivery.line.pushNoAuthor", defaultValue: "push on \(branch)",
                      comment: "Today delivery card: the branch pushed to, when the author is unknown. The argument is the branch. Lowercase: it follows a ' · '.")
    }

    /// "4:12", "1:02:05".
    static func elapsedText(_ interval: TimeInterval) -> String {
        let seconds = max(0, interval.rounded())
        let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3600 ? .hourMinuteSecond : .minuteSecond
        return Duration.seconds(seconds).formatted(.time(pattern: pattern))
    }

    /// The card's leading glyph: the first target's (or linked app's) icon,
    /// else the code host's badge.
    static func leading(_ delivery: Delivery) -> TodayCardPresentation.Leading {
        let icon = delivery.targets.first?.app.iconUrl ?? (delivery.apps.count == 1 ? delivery.apps.first?.iconUrl : nil)
        if let icon, let url = URL(string: icon) { return .appIcon(url) }
        return .codeHost(delivery.repository.host)
    }
}
