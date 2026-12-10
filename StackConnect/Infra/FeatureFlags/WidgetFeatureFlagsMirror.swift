import Combine
import Foundation
import WidgetKit

/// Mirrors the flags the widget extension needs (`googlePlayAccounts`,
/// `projects`) into the App Group (`SharedFeatureFlags`): the extension can't
/// read `FeatureFlags`. Runs at launch and again whenever the remote flags
/// change (`FeatureFlagsStore.changes`), so a Remote Config update reaches
/// the widgets without a relaunch.
///
/// The Google Play value written here is the raw flag; each dashboard
/// snapshot write then widens it to "flag ON or a stored Google Play account"
/// (`WidgetDashboardSnapshotWriter.write`), so a change of that flag
/// rewrites the snapshot too.
@MainActor
final class WidgetFeatureFlagsMirror {

    static let shared = WidgetFeatureFlagsMirror()

    /// What changed in the last mirror.
    struct Change: Equatable {
        var googlePlayAccounts = false
        var projects = false

        var isEmpty: Bool { !googlePlayAccounts && !projects }
    }

    private let featureFlags: FeatureFlags
    private let flagChanges: AnyPublisher<Void, Never>?
    private let setGooglePlayAccountsEnabled: (Bool) -> Void
    private let setProjectsEnabled: (Bool) -> Void
    private let onChange: @MainActor (Change) -> Void
    private var lastGooglePlayAccounts: Bool?
    private var lastProjects: Bool?
    private var cancellables = Set<AnyCancellable>()

    /// - Parameters:
    ///   - flagChanges: emits after a flag change; `FeatureFlagsStore.shared.changes` when `nil`.
    ///   - onChange: what follows a mirrored change once the app runs (rewrite
    ///     the snapshots, reload the timelines). Injected in tests.
    init(
        featureFlags: FeatureFlags = .shared,
        flagChanges: AnyPublisher<Void, Never>? = nil,
        setGooglePlayAccountsEnabled: @escaping (Bool) -> Void = { SharedFeatureFlags.setGooglePlayAccountsEnabled($0) },
        setProjectsEnabled: @escaping (Bool) -> Void = { SharedFeatureFlags.setProjectsEnabled($0) },
        onChange: (@MainActor (Change) -> Void)? = nil
    ) {
        self.featureFlags = featureFlags
        self.flagChanges = flagChanges
        self.setGooglePlayAccountsEnabled = setGooglePlayAccountsEnabled
        self.setProjectsEnabled = setProjectsEnabled
        self.onChange = onChange ?? Self.refreshWidgets
    }

    /// Mirrors now (the value resolved at launch), then after every flag change.
    func start() {
        mirror()
        guard cancellables.isEmpty else { return }
        (flagChanges ?? FeatureFlagsStore.shared.changes)
            .sink { [weak self] in
                guard let self else { return }
                let change = self.mirror()
                guard !change.isEmpty else { return }
                Log.print.info("[FeatureFlags] Widget flags changed (googlePlayAccounts: \(change.googlePlayAccounts), projects: \(change.projects))")
                self.onChange(change)
            }
            .store(in: &cancellables)
    }

    /// Writes both values to the App Group; returns which of them changed
    /// since the previous mirror (nothing on the first one).
    @discardableResult
    func mirror() -> Change {
        let googlePlayAccounts = featureFlags.isEnabled(.googlePlayAccounts)
        let projects = featureFlags.isEnabled(.projects)
        setGooglePlayAccountsEnabled(googlePlayAccounts)
        setProjectsEnabled(projects)
        let change = Change(
            googlePlayAccounts: lastGooglePlayAccounts.map { $0 != googlePlayAccounts } ?? false,
            projects: lastProjects.map { $0 != projects } ?? false
        )
        lastGooglePlayAccounts = googlePlayAccounts
        lastProjects = projects
        return change
    }

    /// The app's reaction to a change: the project widget's snapshot is
    /// written (ON) or deleted (OFF); a Google Play change rewrites the
    /// dashboard snapshot (re-widening the mirrored value). Every timeline
    /// reloads, so the widget gallery follows too.
    private static func refreshWidgets(_ change: Change) {
        if change.projects {
            ProjectWidgetSnapshotRefresher.shared.start()
        }
        if change.googlePlayAccounts {
            Task { @MainActor in
                // Reloads every timeline when done.
                await WidgetDashboardSnapshotWriter.write(storage: SwiftDataStorable.shared)
            }
        } else {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
