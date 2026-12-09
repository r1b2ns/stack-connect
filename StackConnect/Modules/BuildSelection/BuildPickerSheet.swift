import SwiftUI

// MARK: - Build Picker Sheet

/// Reusable sheet for picking a build to run some action on. Standalone and
/// closure-driven so any flow can present it: the caller supplies the list of
/// builds and handles `onSelect` (e.g. add to a beta group in TestFlight, or
/// attach to an App Store version in Version Detail).
///
/// - `title`: navigation title, tailored to the action ("Add Build",
///   "Select Build", …).
/// - `assignedBuildIds`: builds to mark as already-in-use / current (shown with
///   a checkmark). Callers that want to hide them should filter `builds` instead.
/// - `isBusy`: an action is in flight — disables the list and shows a spinner.
struct BuildPickerSheet: View {

    let title: String
    let appId: String
    let account: AccountModel
    /// When non-nil, only builds for this platform are listed; nil lists every
    /// platform. Useful when the action targets one platform (e.g. attaching a
    /// build to an iOS App Store version should only offer iOS builds).
    var platform: AppPlatform? = nil
    let assignedBuildIds: Set<String>
    let builds: [BuildModel]
    let isLoading: Bool
    var isBusy: Bool = false
    let onSelect: (BuildModel) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()
    @State private var searchQuery = ""

    /// Filters `builds` to `platform` (matched by App Store Connect raw value);
    /// returns all builds when `platform` is nil.
    static func builds(_ builds: [BuildModel], matching platform: AppPlatform?) -> [BuildModel] {
        guard let platform else { return builds }
        return builds.filter { $0.platform == platform.rawValue }
    }

    /// `builds` whose version ("3.0.0(1232)") matches `query`.
    static func builds(_ builds: [BuildModel], matchingSearch query: String) -> [BuildModel] {
        StackSearch.filter(builds, query: query) { [$0.displayVersion] }
    }

    private var filteredBuilds: [BuildModel] {
        Self.builds(builds, matching: platform)
    }

    private var isSearching: Bool { StackSearch.isActive(searchQuery) }

    private var searchedBuilds: [BuildModel] {
        Self.builds(filteredBuilds, matchingSearch: searchQuery)
    }

    private var buildsByPlatform: [PlatformBuildGroup] {
        let sorted = searchedBuilds.sorted { ($0.uploadedDate ?? .distantPast) > ($1.uploadedDate ?? .distantPast) }
        let dict = Dictionary(grouping: sorted) { $0.platform ?? "" }
        return dict
            .map { PlatformBuildGroup(platform: $0.key, builds: $0.value) }
            .sorted { BuildPlatform.sortOrder($0.platform) < BuildPlatform.sortOrder($1.platform) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredBuilds.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "No Builds"), systemImage: "hammer")
                    } description: {
                        Text(String(localized: "No builds are available."))
                    }
                } else if searchedBuilds.isEmpty {
                    ContentUnavailableView.search(text: searchQuery)
                } else {
                    buildList
                }
            }
            .navigationTitle(title)
            .trackScreen(.buildPicker)
            .navigationBarTitleDisplayMode(.inline)
            .stackSearchable(
                text: $searchQuery,
                prompt: String(localized: "Search builds"),
                resultCount: searchedBuilds.count,
                on: .buildPicker
            )
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    StackTrackedButton(String(localized: "Cancel"), button: .cancel, on: .buildPicker) {
                        dismiss()
                        onCancel()
                    }
                }
            }
            .stackNavigationDestination(for: BuildPickerPlatformRoute.self) { route in
                AvailableBuildsForPlatformViewFactory.build(
                    appId: appId,
                    platform: route.platform,
                    account: account,
                    assignedBuildIds: assignedBuildIds,
                    isAdding: isBusy,
                    onSelect: onSelect
                )
            }
            .overlay {
                if isBusy {
                    ZStack {
                        Color.black.opacity(0.1)
                        ProgressView()
                            .scaleEffect(1.2)
                    }
                    .ignoresSafeArea()
                }
            }
        }
    }

    private var buildList: some View {
        List {
            ForEach(buildsByPlatform, id: \.platform) { group in
                Section {
                    // Searching lists every match; otherwise the 5 latest and "See More".
                    ForEach(isSearching ? group.builds : Array(group.builds.prefix(5))) { build in
                        StackTrackedButton(.build, on: .buildPicker) {
                            onSelect(build)
                        } label: {
                            buildRow(build)
                        }
                        .stackDataRow(isSelected: assignedBuildIds.contains(build.id))
                    }

                    if !isSearching && group.builds.count > 5 {
                        StackTrackedButton(.seeMore, on: .buildPicker) {
                            path.append(BuildPickerPlatformRoute(platform: group.platform))
                        } label: {
                            HStack {
                                Text(String(localized: "See More"))
                                    .font(.body)
                                    .fontWeight(.medium)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .foregroundStyle(.tint)
                    }
                } header: {
                    Label(
                        BuildPlatform.label(for: group.platform),
                        systemImage: BuildPlatform.icon(for: group.platform)
                    )
                }
            }
        }
        .disabled(isBusy)
    }

    private func buildRow(_ build: BuildModel) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(build.displayVersion)
                    .font(.body)
                    .fontWeight(.medium)
                    .foregroundStyle(.primary)

                if let date = build.uploadedDate {
                    Text(formatDate(date))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            if assignedBuildIds.contains(build.id) {
                Image(systemName: "checkmark")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tint)
            }

            buildStateLabel(build.processingState)
        }
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = .app
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func buildStateLabel(_ state: String?) -> some View {
        let (text, color): (String, Color) = {
            switch state {
            case "VALID":      return (String(localized: "Ready"), .green)
            case "PROCESSING": return (String(localized: "Processing"), .orange)
            case "FAILED":     return (String(localized: "Failed"), .red)
            case "INVALID":    return (String(localized: "Invalid"), .red)
            default:           return ("–", .gray)
            }
        }()

        return Text(text)
            .font(.caption)
            .fontWeight(.medium)
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}

private struct BuildPickerPlatformRoute: Hashable {
    let platform: String
}
