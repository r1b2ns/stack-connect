import SwiftUI

// MARK: - Factory

@MainActor
struct StoreTesterGroupsViewFactory {
    static func build(app: StoreApp, account: AccountModel) -> some View {
        StoreTesterGroupsEntry(app: app, account: account)
    }
}

private struct StoreTesterGroupsEntry: View {
    let app: StoreApp
    @StateObject private var viewModel: StoreSectionViewModel<TesterGroup>

    init(app: StoreApp, account: AccountModel) {
        self.app = app
        _viewModel = StateObject(wrappedValue: StoreSectionViewModels.testerGroups(app: app, account: account))
    }

    var body: some View {
        StoreTesterGroupsView(viewModel: viewModel, app: app)
    }
}

// MARK: - View

/// The tester groups of an app: TestFlight groups or Google Play testing
/// tracks. A group opens the store's own screen (TestFlight group: testers,
/// builds, public link; Play: the tracks).
struct StoreTesterGroupsView<ViewModel: StoreSectionViewModelProtocol>: View where ViewModel.Record == TesterGroup {

    @ObservedObject var viewModel: ViewModel
    let app: StoreApp
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        StoreSectionScreen(
            viewModel: viewModel,
            screen: .storeTesterGroups,
            title: String(localized: "Testers", comment: "Stores app menu: the app's tester groups (TestFlight groups, Google Play testing tracks)."),
            emptyTitle: String(localized: "No Tester Groups", comment: "Stores testers screen: the app has no tester group."),
            emptyIcon: "person.2",
            emptyMessage: String(localized: "This app has no tester groups yet.", comment: "Stores testers screen empty state."),
            footer: StoreSectionFooter.playEditNote(for: app.origin.provider)
        ) {
            Section {
                ForEach(viewModel.uiState.records) { group in
                    StackTrackedButton(.testerGroup, on: .storeTesterGroups) {
                        Task {
                            if let route = await viewModel.route(for: group) { homeCoordinator.push(route) }
                        }
                    } label: {
                        buildRow(group)
                    }
                    .foregroundStyle(.primary)
                }
            } header: {
                Text(app.origin.provider == .apple ? String(localized: "TestFlight") : String(localized: "Testing Tracks", comment: "Stores testers screen header on Google Play."))
            }
        }
    }

    private func buildRow(_ group: TesterGroup) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(group.name.isEmpty ? "–" : group.name)
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    StackCapsuleBadge(title: group.level.displayName, color: group.level.color)
                }
                if let line = subtitle(group) {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 2)
    }

    private func subtitle(_ group: TesterGroup) -> String? {
        if let releases = group.details?.googlePlay?.releaseCount {
            return String(localized: "\(releases) releases", comment: "Stores testers row: releases on a Google Play testing track.")
        }
        if let count = group.testerCount {
            return String(localized: "\(count) testers", comment: "Stores testers row: testers in a group.")
        }
        if group.publicLink != nil {
            return String(localized: "Public link enabled", comment: "Stores testers row: the TestFlight group has a public link.")
        }
        return nil
    }
}
