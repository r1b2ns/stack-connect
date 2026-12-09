import SwiftUI

// MARK: - Factory

@MainActor
struct StoreBuildsViewFactory {
    static func build(app: StoreApp, account: AccountModel) -> some View {
        StoreBuildsEntry(app: app, account: account)
    }
}

private struct StoreBuildsEntry: View {
    let app: StoreApp
    @StateObject private var viewModel: StoreSectionViewModel<StoreBuild>

    init(app: StoreApp, account: AccountModel) {
        self.app = app
        _viewModel = StateObject(wrappedValue: StoreSectionViewModels.builds(app: app, account: account))
    }

    var body: some View {
        StoreBuildsView(viewModel: viewModel, app: app)
    }
}

// MARK: - View

/// The uploaded builds of an app (App Store builds, Google Play app
/// bundles), newest first. An App Store build opens the TestFlight build
/// screen (expire, groups, beta review); a Play bundle has no screen.
struct StoreBuildsView<ViewModel: StoreSectionViewModelProtocol>: View where ViewModel.Record == StoreBuild {

    @ObservedObject var viewModel: ViewModel
    let app: StoreApp
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        StoreSectionScreen(
            viewModel: viewModel,
            screen: .storeBuilds,
            title: String(localized: "Builds", comment: "Stores app menu: the app's uploaded builds (App Store builds, Google Play app bundles)."),
            emptyTitle: String(localized: "No Builds"),
            emptyIcon: "hammer",
            emptyMessage: String(localized: "This app has no uploaded builds.", comment: "Stores builds screen empty state."),
            footer: StoreSectionFooter.playEditNote(for: app.origin.provider)
        ) {
            Section {
                ForEach(viewModel.uiState.records) { build in
                    if build.origin.provider == .apple {
                        StackTrackedButton(.build, on: .storeBuilds) {
                            Task {
                                if let route = await viewModel.route(for: build) { homeCoordinator.push(route) }
                            }
                        } label: {
                            StoreBuildRow(build: build, showsChevron: true)
                        }
                        .foregroundStyle(.primary)
                    } else {
                        StoreBuildRow(build: build, showsChevron: false)
                    }
                }
            }
        }
    }
}

struct StoreBuildRow: View {
    let build: StoreBuild
    let showsChevron: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.body)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    StackCapsuleBadge(title: build.state.displayName, color: build.state.color)
                }
                if let line = subtitle {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }

    /// "2.6.0 (42)" / "Version code 42".
    private var title: String {
        if let version = build.versionName {
            return "\(version) (\(build.buildNumber))"
        }
        return String(localized: "Version code \(build.buildNumber)")
    }

    /// "iOS · Uploaded Dec 1, 2026".
    private var subtitle: String? {
        var parts: [String] = []
        if let platform = build.platform, platform != .unknown { parts.append(platform.displayName) }
        if let date = build.uploadedDate {
            parts.append(String(localized: "Uploaded \(date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: .app)))", comment: "Stores build row: upload date."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
