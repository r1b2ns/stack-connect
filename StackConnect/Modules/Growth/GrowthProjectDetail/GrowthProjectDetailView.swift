import SwiftUI
import UIKit

// MARK: - Factory

@MainActor
struct GrowthProjectDetailViewFactory {
    static func build(project: GrowthProject, account: AccountModel) -> some View {
        GrowthProjectDetailEntry(project: project, account: account)
    }
}

// MARK: - Entry

private struct GrowthProjectDetailEntry: View {
    @StateObject private var viewModel: GrowthProjectDetailViewModel

    init(project: GrowthProject, account: AccountModel) {
        _viewModel = StateObject(wrappedValue: GrowthProjectDetailViewModel(project: project, account: account))
    }

    var body: some View {
        GrowthProjectDetailView(viewModel: viewModel)
    }
}

// MARK: - View

struct GrowthProjectDetailView<ViewModel: GrowthProjectDetailViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    var body: some View {
        List {
            buildProjectSection()
            buildMenuSection()
        }
        .navigationTitle(viewModel.uiState.project.name)
        .trackScreen(.growthProjectDetail)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { buildToolbar() }
        .task { await viewModel.load() }
    }

    // MARK: - Project

    private func buildProjectSection() -> some View {
        Section {
            HStack {
                Label(String(localized: "Project ID"), systemImage: "number")
                Spacer()
                Text(viewModel.uiState.project.origin.externalId)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                StackTrackedButton(.copy, on: .growthProjectDetail) {
                    UIPasteboard.general.string = viewModel.uiState.project.origin.externalId
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Copy \(String(localized: "Project ID"))"))
            }

            // Firebase-only details.
            if let location = viewModel.uiState.project.firebaseLocation {
                HStack {
                    Label(String(localized: "Location"), systemImage: "mappin.circle.fill")
                    Spacer()
                    Text(location)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let bucket = viewModel.uiState.project.firebaseStorageBucket {
                HStack {
                    Label(String(localized: "Storage"), systemImage: "externaldrive.fill")
                    Spacer()
                    Text(bucket)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(String(localized: "Project"))
        }
    }

    // MARK: - Menu

    private func buildMenuSection() -> some View {
        Section {
            ForEach(viewModel.uiState.sections) { section in
                StackTrackedButton(section.analyticsButton, on: .growthProjectDetail) {
                    homeCoordinator.navigateToGrowthSection(section, project: viewModel.uiState.project, account: viewModel.uiState.account)
                } label: {
                    StackListRow(
                        icon: section.icon,
                        iconColor: section.color,
                        title: section.title,
                        subtitle: viewModel.uiState.subtitle(for: section)
                    )
                }
                .foregroundStyle(.primary)
            }
            .onMove { source, destination in
                Task { await viewModel.moveSection(from: source, to: destination) }
            }
        } header: {
            Text(String(localized: "Services"))
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            EditButton()
        }
        ToolbarItem(placement: .secondaryAction) {
            let isFavorite = viewModel.uiState.isFavorite
            StackTrackedButton(.favorite, on: .growthProjectDetail) {
                Task { await viewModel.toggleFavorite() }
            } label: {
                Label(isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite"),
                      systemImage: isFavorite ? "star.slash" : "star")
            }
        }
    }
}
