import SwiftUI

// MARK: - Factory

@MainActor
struct DeliveryTrackerViewFactory {
    static func build(delivery: Delivery, account: AccountModel) -> some View {
        DeliveryTrackerEntry(delivery: delivery, account: account)
    }
}

// MARK: - Entry

private struct DeliveryTrackerEntry: View {
    @StateObject private var viewModel: DeliveryTrackerViewModel

    init(delivery: Delivery, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: DeliveryTrackerViewModel(delivery: delivery, account: account))
    }

    var body: some View {
        DeliveryTrackerView(viewModel: viewModel)
    }
}

// MARK: - View

/// One delivery (plan `today.md` §7, prototype board 9): the app, its
/// version and branch, the total time and the state; a vertical timeline of
/// Push, CI, Upload, Processing and Ready, each with its time and status
/// (later stages "Not started" after a failure); how the stages were linked;
/// and where to open it. Read only.
struct DeliveryTrackerView<ViewModel: DeliveryTrackerViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator

    private var state: DeliveryTrackerUiState { viewModel.uiState }
    private var delivery: Delivery { state.delivery }

    var body: some View {
        List {
            buildHeaderSection()
            buildTimelineSection()
            buildOpenSection()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(DeliveryTrackerCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.deliveryTracker)
        .task { await viewModel.load() }
        .refreshable { await viewModel.refresh() }
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                TodayCardLeadingView(leading: TodayDeliveryPresentation.leading(delivery), size: 48)
                VStack(alignment: .leading, spacing: 6) {
                    Text(TodayDeliveryPresentation.title(delivery))
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if let branch = delivery.run.branch {
                            Label(branch, systemImage: "arrow.triangle.branch")
                                .font(.caption.monospaced())
                                .lineLimit(1)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                                .accessibilityIdentifier("deliveryTracker.branch")
                        }
                        StackCapsuleBadge(title: DeliveryTrackerCopy.state(delivery.state),
                                          color: TodayDeliveryPresentation.tint(delivery.state))
                            .accessibilityIdentifier("deliveryTracker.state")
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(DeliveryTrackerCopy.total(TodayDeliveryPresentation.elapsedText(delivery.totalDuration(now: context.date))))
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("deliveryTracker.header")
            DeliveryStageStrip(delivery: delivery)
                .padding(.vertical, 4)
        }
    }

    // MARK: - Timeline

    private func buildTimelineSection() -> some View {
        Section {
            ForEach(delivery.stages, id: \.kind) { stage in
                if stage.kind == .ci, stage.status != .notStarted {
                    StackTrackedButton(.deliveryRun, on: .deliveryTracker) {
                        coordinator.navigateToPipelineRunDetail(run: delivery.run, repository: delivery.repository, account: state.account)
                    } label: {
                        buildStageRow(stage, showsChevron: true)
                    }
                    .foregroundStyle(.primary)
                    .accessibilityLabel(Text(stageAccessibilityLabel(stage)))
                    .accessibilityValue(Text(DeliveryTrackerCopy.status(stage.status)))
                    .accessibilityIdentifier("deliveryTracker.stage.ci")
                } else {
                    buildStageRow(stage, showsChevron: false)
                        .accessibilityIdentifier("deliveryTracker.stage.\(stage.kind.rawValue)")
                }
            }
        } header: {
            Text(DeliveryTrackerCopy.stages)
        } footer: {
            Text(DeliveryTrackerCopy.footnote(delivery, shortSHA: state.shortSHA))
                .accessibilityIdentifier("deliveryTracker.footnote")
        }
    }

    private func buildStageRow(_ stage: DeliveryStage, showsChevron: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DeliveryStageMarker(status: stage.status, state: delivery.state)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(TodayDeliveryPresentation.stageTitle(stage.kind))
                        .font(.body.weight(stage.status == .current || stage.status == .failed ? .semibold : .regular))
                    Spacer(minLength: 8)
                    buildStageTime(stage)
                }
                // Text colours keep the contrast; the marker carries the
                // stage's colour.
                Text(DeliveryTrackerCopy.status(stage.status))
                    .font(.caption.weight(stage.status == .current || stage.status == .failed ? .semibold : .medium))
                    .foregroundStyle(stage.status == .notStarted || stage.status == .skipped ? Color.secondary : Color.primary)
                ForEach(details(of: stage), id: \.self) { line in
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        // The stage and what happened in it as the label; its status
        // ("Done", "Not started"…) as the value, read on its own.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(stageAccessibilityLabel(stage)))
        .accessibilityValue(Text(DeliveryTrackerCopy.status(stage.status)))
    }

    /// "CI, Deploy QA #8123, Job: Archive, 14:02": the stage's name, its
    /// lines and its start time.
    private func stageAccessibilityLabel(_ stage: DeliveryStage) -> String {
        var parts = [TodayDeliveryPresentation.stageTitle(stage.kind)]
        parts += details(of: stage)
        if let start = stage.startedAt, stage.status != .notStarted, stage.status != .skipped {
            parts.append(start.formatted(.dateTime.hour().minute().locale(.app)))
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private func buildStageTime(_ stage: DeliveryStage) -> some View {
        if let start = stage.startedAt, stage.status != .notStarted, stage.status != .skipped {
            HStack(spacing: 4) {
                Text(start, format: .dateTime.hour().minute().locale(.app))
                if stage.status == .current {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(verbatim: "· \(TodayDeliveryPresentation.elapsedText(context.date.timeIntervalSince(start)))")
                    }
                } else if let end = stage.endedAt, end > start {
                    Text(verbatim: "· \(TodayDeliveryPresentation.elapsedText(end.timeIntervalSince(start)))")
                }
            }
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
        }
    }

    /// The lines under a stage.
    private func details(of stage: DeliveryStage) -> [String] {
        guard stage.status != .notStarted else { return [] }
        let run = delivery.run
        switch stage.kind {
        case .push:
            let who = [state.shortSHA, run.author].compactMap { $0 }.joined(separator: " · ")
            return [who, run.title].compactMap { $0 }.filter { !$0.isEmpty }
        case .ci:
            var lines = [DeliveryTrackerCopy.pipeline(name: run.name ?? PipelineRunDetailCopy.untitled, id: run.id)]
            if let job = state.currentJob {
                lines.append(DeliveryTrackerCopy.job(job.name))
            }
            return lines
        case .upload:
            if delivery.targets.isEmpty { return [DeliveryTrackerCopy.waitingForStore] }
            return delivery.targets.map { target in
                let name = [target.app.name, target.versionLabel].compactMap { $0 }.joined(separator: " ")
                return DeliveryTrackerCopy.uploaded(name, to: Self.destination(of: target))
            }
        case .processing:
            switch stage.status {
            case .current: return [DeliveryTrackerCopy.processingUsually]
            case .skipped: return [DeliveryTrackerCopy.noProcessing]
            default:       return []
            }
        case .ready:
            guard let testers = state.testers, delivery.targets.contains(where: { $0.store == .testFlight }) else { return [] }
            return [testers.groupsText]
        }
    }

    private static func destination(of target: DeliveryTarget) -> String {
        switch target.store {
        case .testFlight:      return "TestFlight"
        case .appDistribution: return "App Distribution"
        case .googlePlay:
            let track = target.build.track.map { GooglePlayTrackKind(track: $0).displayName }
            return track.map { "Google Play · \($0)" } ?? "Google Play"
        }
    }

    // MARK: - Open

    @ViewBuilder
    private func buildOpenSection() -> some View {
        Section {
            if let item = state.testFlightBuild {
                StackTrackedButton(.openTestFlightBuild, on: .deliveryTracker) {
                    coordinator.navigateToBuildDetail(build: Self.buildModel(of: item.target), appId: item.target.app.appId, account: item.account)
                } label: {
                    Label(DeliveryTrackerCopy.openInTestFlight, systemImage: "airplane")
                }
                .accessibilityIdentifier("deliveryTracker.open.testFlight")
            }
            if let url = state.playConsoleURL {
                StackExternalLink(title: DeliveryTrackerCopy.openInPlayConsole, systemImage: "safari", destination: url,
                                  button: .openPlayConsole, screen: .deliveryTracker)
                    .accessibilityIdentifier("deliveryTracker.open.playConsole")
            }
            if let url = state.firebaseURL {
                StackExternalLink(title: DeliveryTrackerCopy.openInFirebase, systemImage: "safari", destination: url,
                                  button: .openFirebaseConsole, screen: .deliveryTracker)
                    .accessibilityIdentifier("deliveryTracker.open.firebase")
            }
            if let url = state.hostURL {
                StackExternalLink(title: PipelineRunDetailCopy.openIn(delivery.repository.host), systemImage: "safari", destination: url,
                                  button: .openPipelineRun, screen: .deliveryTracker)
                    .accessibilityIdentifier("deliveryTracker.open.host")
            }
        }
    }

    private static func buildModel(of target: DeliveryTarget) -> BuildModel {
        BuildModel(id: target.build.id, version: target.build.buildNumber, marketingVersion: target.build.version,
                   processingState: "VALID", uploadedDate: target.build.latest, iconUrl: target.app.iconUrl, platform: target.app.platform)
    }
}

// MARK: - Stage marker

/// A stage's dot on the timeline: a check when done, a filled dot when
/// current, a cross when failed, an empty circle otherwise.
private struct DeliveryStageMarker: View {
    let status: DeliveryStageStatus
    let state: DeliveryState

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3)
            .foregroundStyle(status == .notStarted || status == .skipped ? Color.secondary : TodayDeliveryPresentation.tint(status, state: state))
            .frame(width: 26)
            .accessibilityHidden(true)
    }

    private var systemImage: String {
        switch status {
        case .done:       return "checkmark.circle.fill"
        case .current:    return "circle.dotted.circle.fill"
        case .failed:     return "xmark.circle.fill"
        case .notStarted: return "circle"
        case .skipped:    return "minus.circle"
        }
    }
}

// MARK: - Copy

enum DeliveryTrackerCopy {
    static let title = String(localized: "today.delivery.tracker.title", defaultValue: "Delivery",
                              comment: "Delivery tracker: screen title (a build followed from the push to the store).")
    static let stages = String(localized: "today.delivery.tracker.stages", defaultValue: "Stages",
                               comment: "Delivery tracker: header of the timeline of stages (push, CI, upload, processing, ready).")
    static let waitingForStore = String(localized: "today.delivery.tracker.waitingForStore", defaultValue: "Waiting for the build to appear in the store",
                                        comment: "Delivery tracker, upload stage: CI finished; the build is not in the store yet.")
    static let processingUsually = String(localized: "today.delivery.tracker.processingUsually", defaultValue: "Usually 10–25 min",
                                          comment: "Delivery tracker, processing stage: how long App Store Connect usually takes to process a build.")
    static let noProcessing = String(localized: "today.delivery.tracker.noProcessing", defaultValue: "No processing on this store",
                                     comment: "Delivery tracker, processing stage: Google Play and Firebase App Distribution make a build available without processing.")
    static let openInTestFlight = String(localized: "today.delivery.tracker.openTestFlight", defaultValue: "Open in TestFlight",
                                         comment: "Delivery tracker: opens the ready build in the app's TestFlight screen.")
    static let openInPlayConsole = String(localized: "today.delivery.tracker.openPlayConsole", defaultValue: "Open in Google Play Console",
                                          comment: "Delivery tracker: opens Google Play Console in the browser.")
    static let openInFirebase = String(localized: "today.delivery.tracker.openFirebase", defaultValue: "Open in Firebase",
                                       comment: "Delivery tracker: opens the release in the Firebase console (App Distribution) in the browser.")

    static func total(_ elapsed: String) -> String {
        String(localized: "today.delivery.tracker.total", defaultValue: "Total \(elapsed)",
               comment: "Delivery tracker: the delivery's total time so far, from the push. The argument is a duration like 18:40.")
    }

    static func state(_ state: DeliveryState) -> String {
        switch state {
        case .running:
            return String(localized: "today.delivery.state.running", defaultValue: "CI running", comment: "Delivery status pill: the CI pipeline is running.")
        case .waitingForStore:
            return String(localized: "today.delivery.state.waiting", defaultValue: "Waiting for the store", comment: "Delivery status pill: CI done, the build hasn't appeared in the store yet.")
        case .processing:
            return String(localized: "today.delivery.state.processing", defaultValue: "Processing", comment: "Delivery status pill: App Store Connect is processing the build.")
        case .ready:
            return String(localized: "today.delivery.state.ready", defaultValue: "Ready", comment: "Delivery status pill: the build is available to testers.")
        case .failed:
            return String(localized: "today.delivery.state.failed", defaultValue: "Failed", comment: "Delivery status pill: the CI run or the processing failed.")
        }
    }

    static func status(_ status: DeliveryStageStatus) -> String {
        switch status {
        case .done:
            return String(localized: "today.delivery.status.done", defaultValue: "Done", comment: "Delivery tracker: a stage that finished.")
        case .current:
            return String(localized: "today.delivery.status.current", defaultValue: "In progress", comment: "Delivery tracker: the stage happening now.")
        case .failed:
            return String(localized: "today.delivery.status.failed", defaultValue: "Failed", comment: "Delivery tracker: the stage that failed.")
        case .notStarted:
            return String(localized: "today.delivery.status.notStarted", defaultValue: "Not started", comment: "Delivery tracker: a stage that has not started (or never will, after a failure).")
        case .skipped:
            return String(localized: "today.delivery.status.skipped", defaultValue: "Not needed", comment: "Delivery tracker: a stage this store doesn't have (no processing on Google Play).")
        }
    }

    static func pipeline(name: String, id: String) -> String {
        String(localized: "today.delivery.tracker.pipeline", defaultValue: "\(name) #\(id)",
               comment: "Delivery tracker, CI stage: the pipeline's name and its run id, e.g. Deploy QA #8123.")
    }

    static func job(_ name: String) -> String {
        String(localized: "today.delivery.tracker.job", defaultValue: "Job: \(name)",
               comment: "Delivery tracker, CI stage: the job running now (or the one that failed). The argument is its name.")
    }

    static func uploaded(_ app: String, to store: String) -> String {
        String(localized: "today.delivery.tracker.uploaded", defaultValue: "\(app) to \(store)",
               comment: "Delivery tracker, upload stage: one build that reached a store. Arguments: the app with its version, e.g. Amperia QA 3.6.0 (2041); the store, e.g. TestFlight or Google Play · Internal testing.")
    }

    /// How the stages were linked.
    static func footnote(_ delivery: Delivery, shortSHA: String?) -> String {
        let commit = shortSHA ?? "—"
        let run = delivery.run.id
        switch delivery.link {
        case .project(let name):
            return String(localized: "today.delivery.tracker.footnoteProject", defaultValue: "Linked through the project \(name): commit \(commit) → run #\(run) → a build of an app of the project that reached the store after the run started (within 30 minutes of its end).",
                          comment: "Delivery tracker footnote: how the stages were linked. Arguments: the project's name; the commit (7 characters); the run id.")
        case .strongMatch:
            return String(localized: "today.delivery.tracker.footnoteName", defaultValue: "Linked because the repository is named like the app: commit \(commit) → run #\(run) → a build that reached the store after the run started (within 30 minutes of its end).",
                          comment: "Delivery tracker footnote: the repository is in no project; it is linked to the app by name. Arguments: the commit (7 characters); the run id.")
        }
    }
}
