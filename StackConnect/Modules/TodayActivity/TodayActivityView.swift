import SwiftUI

// MARK: - Factory

@MainActor
struct TodayActivityViewFactory {
    static func build(newSince: Date?) -> some View {
        TodayActivityEntry(newSince: newSince)
    }
}

// MARK: - Entry

private struct TodayActivityEntry: View {
    @StateObject private var viewModel: TodayActivityViewModel

    init(newSince: Date?) {
        _viewModel = StateObject(wrappedValue: TodayActivityViewModel(newSince: newSince))
    }

    var body: some View {
        TodayActivityView(viewModel: viewModel)
    }
}

// MARK: - View

/// All activity (plan `today.md` §8, prototype board 5): every Activity card
/// of Today grouped by day (Today, Yesterday, then the date), a host filter
/// when the user has code host accounts, a dot on the new ones. A row opens
/// what its card opens.
struct TodayActivityView<ViewModel: TodayActivityViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator

    private var state: TodayActivityUiState { viewModel.uiState }

    var body: some View {
        List {
            if !state.filters.isEmpty {
                buildFilter()
            }
            buildContent()
        }
        .listStyle(.insetGrouped)
        .navigationTitle(TodayActivityCopy.title)
        .navigationBarTitleDisplayMode(.inline)
        .trackScreen(.todayActivity)
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
    }

    // MARK: - Filter

    private func buildFilter() -> some View {
        Section {
            Picker(TodayActivityCopy.filterLabel, selection: Binding(
                get: { state.filter },
                set: { viewModel.select($0) }
            )) {
                ForEach(state.filters) { filter in
                    Text(TodayActivityCopy.title(of: filter)).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("todayActivity.filter")
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if !state.hasLoaded {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        } else if state.isEmpty {
            Section {
                Text(TodayActivityCopy.empty)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("todayActivity.empty")
            }
        } else {
            ForEach(state.days) { day in
                Section {
                    ForEach(day.items) { item in
                        Button {
                            homeCoordinator.open(viewModel.open(item))
                        } label: {
                            TodayActivityRow(item: item)
                        }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("todayActivity.row.\(item.card.content.analyticsKind)")
                    }
                } header: {
                    Text(TodayActivityCopy.dayTitle(day.day))
                }
            }
        }
    }
}

// MARK: - Row

/// One Activity card as a row: glyph, title, what happened, its detail, the
/// footer (provider or repository, time) and the unread dot.
struct TodayActivityRow: View {

    let item: TodayActivityItem
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Accessibility text sizes wrap what is cut to one line otherwise.
    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        let presentation = TodayCardPresentation(card: item.card)
        HStack(alignment: .top, spacing: 12) {
            TodayCardLeadingView(leading: presentation.leading, size: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(presentation.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(isLarge ? 3 : 1)
                Text(presentation.subtitle)
                    .font(.footnote)
                    .lineLimit(isLarge ? 5 : 2)
                if let detail = presentation.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(isLarge ? 3 : 1)
                }
                buildFooter(presentation)
            }
            Spacer(minLength: 4)
            if item.isNew {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 9, height: 9)
                    .padding(.top, 5)
                    .accessibilityLabel(Text("New"))
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func buildFooter(_ presentation: TodayCardPresentation) -> some View {
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(presentation.footerLabel)
                .lineLimit(isLarge ? 2 : 1)
            if let date = presentation.date {
                if !isLarge { Text(verbatim: "·").accessibilityHidden(true) }
                Text(date, format: .dateTime.hour().minute())
            }
            if let note = presentation.footerNote {
                if !isLarge { Text(verbatim: "·").accessibilityHidden(true) }
                Text(note)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Copy

enum TodayActivityCopy {

    static var title: String {
        String(localized: "today.allActivity.title", defaultValue: "All Activity",
               comment: "Today: title of the screen listing every recent event (opened with See All in the Activity section).")
    }

    static var filterLabel: String {
        String(localized: "today.allActivity.filter", defaultValue: "Source",
               comment: "All activity: accessibility label of the filter that shows one code host's events (All, GitHub, GitLab, Azure DevOps).")
    }

    static var empty: String {
        String(localized: "today.allActivity.empty", defaultValue: "Nothing happened in the last few days.",
               comment: "All activity: no recent event (with the current filter).")
    }

    static func title(of filter: TodayActivityFilter) -> String {
        switch filter {
        case .all:
            return String(localized: "today.allActivity.filter.all", defaultValue: "All",
                          comment: "All activity filter: every source's events.")
        case .host(let host):
            return host.displayName
        }
    }

    /// "Today", "Yesterday", else the date ("Monday, December 7").
    static func dayTitle(_ day: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(day) {
            return String(localized: "today.allActivity.day.today", defaultValue: "Today",
                          comment: "All activity: header of today's events.")
        }
        if calendar.isDateInYesterday(day) {
            return String(localized: "today.allActivity.day.yesterday", defaultValue: "Yesterday",
                          comment: "All activity: header of yesterday's events.")
        }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}
