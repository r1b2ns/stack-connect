import SwiftUI

/// The Releases segment of a project's home (plan `projects.md` §7, screen
/// 7): chips of the versions found (newest first) and the picked version's
/// timeline across App Store, TestFlight, Google Play and Remote Config.
/// Each row opens the existing screen of its item. Embedded in the project
/// home's scroll view, which owns the pull to refresh.
struct ProjectReleasesView<ViewModel: ProjectReleasesViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    let scope: ProjectScope
    let onLinkServices: () -> Void
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @Environment(\.openURL) private var openURL

    private var state: ProjectReleasesUiState { viewModel.uiState }

    /// Only stores and Firebase feed the timeline (code hosts in phase 5).
    private var hasSources: Bool {
        !scope.services.isDisjoint(with: [.appStore, .googlePlay, .firebase])
    }

    var body: some View {
        buildContent()
            .task(id: scope) {
                guard hasSources else { return }
                await viewModel.load(scope: scope)
            }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if !hasSources {
            buildNoSources()
        } else if state.showsLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .accessibilityIdentifier("projectReleases.loading")
        } else if state.showsEmpty {
            buildEmpty()
        } else {
            VStack(alignment: .leading, spacing: 12) {
                buildVersionPicker()
                buildTimeline()
            }
        }
    }

    // MARK: - States

    private func buildNoSources() -> some View {
        VStack(spacing: 12) {
            Text(String(localized: "Link App Store or Google Play apps to follow their versions here.",
                        comment: "Project home: Releases when the project links no store app."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button(action: onLinkServices) {
                Label(String(localized: "Linked Services", comment: "Project home: opens the project's linked services."), systemImage: "link")
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityIdentifier("projectHome.releases.empty")
    }

    private func buildEmpty() -> some View {
        ContentUnavailableView(
            String(localized: "No Releases Yet", comment: "Project releases: no version found across the project's links."),
            systemImage: "shippingbox",
            description: Text(String(
                localized: "Versions show up here once the project's apps have an App Store version, a build or a Google Play release.",
                comment: "Project releases: no version found across the project's links."
            ))
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityIdentifier("projectReleases.empty")
    }

    // MARK: - Versions

    private func buildVersionPicker() -> some View {
        StackFilterChips(
            items: state.versions.map(\.key),
            selection: state.selectedVersion ?? "",
            title: { key in state.versions.first { $0.key == key }?.display ?? key },
            onSelect: { viewModel.selectVersion($0) }
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectReleases.versions")
    }

    // MARK: - Timeline

    private func buildTimeline() -> some View {
        StackCard(
            title: state.selected.map {
                String(localized: "Version \($0.display)", comment: "Project releases: header of the picked version's timeline.")
            } ?? "",
            systemImage: "clock.arrow.circlepath"
        ) {
            VStack(alignment: .leading, spacing: 0) {
                if state.timeline.isEmpty {
                    HomeWidgetEmptyRow(icon: "clock", text: String(localized: "No events for this version", comment: "Project releases: the picked version has no event."))
                }
                ForEach(Array(state.timeline.enumerated()), id: \.element.id) { index, event in
                    buildRow(event)
                        .padding(.vertical, 8)
                    if index < state.timeline.count - 1 {
                        Divider()
                    }
                }
                if state.isFetching {
                    ProjectWidgetLoadingRow()
                        .padding(.top, 4)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("projectReleases.timeline")
    }

    @ViewBuilder
    private func buildRow(_ event: ProjectReleaseEvent) -> some View {
        if let target = event.target {
            StackTrackedButton(.releaseEvent, onCurrentScreenOr: .projectHome) {
                if case .webURL(let url) = target {
                    // Only a web page: never another app's scheme.
                    if CodeHostWebURL.isWebPage(url) { openURL(url) }
                } else {
                    homeCoordinator.open(target)
                }
            } label: {
                ProjectReleaseEventRow(event: event, isTappable: true)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.primary)
            .accessibilityIdentifier("projectReleases.event")
        } else {
            ProjectReleaseEventRow(event: event, isTappable: false)
                .accessibilityIdentifier("projectReleases.event")
        }
    }
}

// MARK: - Row

/// A timeline row: service badge, title with a status dot, detail, and the
/// date with what it means ("Uploaded 2 days ago").
struct ProjectReleaseEventRow: View {
    let event: ProjectReleaseEvent
    let isTappable: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            StackIconTile(systemName: event.badge.systemImage, color: event.badge.color, size: 28, font: .system(size: 13, weight: .semibold))
                .accessibilityLabel(event.badge.displayName)
            VStack(alignment: .leading, spacing: 2) {
                StackStatusLine(color: event.statusColor.color, text: event.title, wraps: true)
                    .font(.subheadline)
                if let detail = event.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let date = event.date {
                    Text(Self.dateText(date, kind: event.dateKind))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
            if isTappable {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func dateText(_ date: Date, kind: ProjectReleaseEventDateKind) -> String {
        let relative = date.formatted(.relative(presentation: .named).locale(.app))
        switch kind {
        case .created:
            return String(localized: "Version created \(relative)", comment: "Release timeline: when an App Store version was created (relative date, e.g. \"2 days ago\").")
        case .uploaded:
            return String(localized: "Build uploaded \(relative)", comment: "Release timeline and TestFlight widget: when a build was uploaded (relative date, e.g. \"2 days ago\").")
        case .started:
            return String(localized: "Phased release started \(relative)", comment: "Release timeline: when a phased release started (relative date, e.g. \"2 days ago\").")
        case .published:
            return String(localized: "Published \(relative)", comment: "Release timeline and Remote Config widget: when a Remote Config template was published (relative date, e.g. \"2 days ago\").")
        case .asOf:
            return String(localized: "State as of \(relative)", comment: "Release timeline: when a Google Play release state was read (relative date, e.g. \"2 days ago\"; Google lists no release dates).")
        case .tagged:
            return String(localized: "Tagged \(relative)", comment: "Release timeline: when a repository tag was made (relative date, e.g. \"2 days ago\").")
        case .committed:
            return String(localized: "Committed \(relative)", comment: "Release timeline: when the commits of a version were made (relative date, e.g. \"2 days ago\").")
        }
    }
}
