import SwiftUI

// MARK: - Factory

@MainActor
struct StoreReleasesViewFactory {
    static func build(app: StoreApp, account: AccountModel) -> some View {
        StoreReleasesEntry(app: app, account: account)
    }
}

private struct StoreReleasesEntry: View {
    let app: StoreApp
    @StateObject private var viewModel: StoreSectionViewModel<StoreRelease>

    init(app: StoreApp, account: AccountModel) {
        self.app = app
        _viewModel = StateObject(wrappedValue: StoreSectionViewModels.releases(app: app, account: account))
    }

    var body: some View {
        StoreReleasesView(viewModel: viewModel, app: app)
    }
}

// MARK: - View

/// The releases of an app, grouped by channel (production, then the testing
/// channels), whatever the store.
struct StoreReleasesView<ViewModel: StoreSectionViewModelProtocol>: View where ViewModel.Record == StoreRelease {

    @ObservedObject var viewModel: ViewModel
    let app: StoreApp
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        StoreSectionScreen(
            viewModel: viewModel,
            screen: .storeReleases,
            title: String(localized: "Releases", comment: "Stores app menu: the app's releases (App Store versions, Google Play track releases)."),
            emptyTitle: String(localized: "No Releases", comment: "Stores releases screen: the app has no release yet."),
            emptyIcon: "shippingbox",
            emptyMessage: String(localized: "This app has no releases yet.", comment: "Stores releases screen empty state."),
            footer: StoreSectionFooter.playEditNote(for: app.origin.provider)
        ) {
            ForEach(StoreReleaseOrdering.grouped(viewModel.uiState.records)) { group in
                Section {
                    ForEach(group.releases) { release in
                        StackTrackedButton(.release, on: .storeReleases) {
                            homeCoordinator.push(.storeReleaseDetail(release: release, app: app, account: viewModel.uiState.account))
                        } label: {
                            StoreReleaseRow(release: release)
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text(group.channel.displayName)
                }
            }
        }
    }
}

/// `{version} [status]` over the build numbers and, while it rolls out, the
/// rollout.
struct StoreReleaseRow: View {
    let release: StoreRelease

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(release.displayVersion ?? String(localized: "Untitled release", comment: "Stores release row: a release without a version name."))
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    StackCapsuleBadge(title: release.status.displayName, color: release.status.color)
                }

                if let builds = StoreReleaseText.buildNumbers(release.buildNumbers) {
                    Text(builds)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let rollout = release.rollout {
                    Text(StoreReleaseText.rollout(rollout))
                        .font(.caption)
                        .foregroundStyle(rollout.isPaused ? .orange : .secondary)
                }
            }

            Spacer()

            if let platform = release.platform, platform != .unknown {
                Text(platform.displayName)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }
}

enum StoreReleaseText {

    /// "Build 42" / "Builds 41, 42"; `nil` without builds.
    static func buildNumbers(_ numbers: [String]) -> String? {
        switch numbers.count {
        case 0: return nil
        case 1: return String(localized: "Build \(numbers[0])", comment: "Stores release row: its one build number (ASC build / Play version code).")
        default: return String(localized: "Builds \(numbers.joined(separator: ", "))", comment: "Stores release row: its build numbers (Play version codes).")
        }
    }

    /// "Rollout: 20% · day 4" / "Rollout paused at 20%".
    static func rollout(_ rollout: Rollout) -> String {
        let percent = rollout.percentText ?? "–"
        if rollout.isPaused {
            return String(localized: "Rollout paused at \(percent)", comment: "Stores release row: a halted staged rollout / paused phased release.")
        }
        if let phase = rollout.phase {
            return String(localized: "Rollout: \(percent) · day \(phase) of 7", comment: "Stores release row: an App Store phased release on a given day.")
        }
        return String(localized: "Rollout: \(percent)", comment: "Stores release row: a Google Play staged rollout.")
    }
}
