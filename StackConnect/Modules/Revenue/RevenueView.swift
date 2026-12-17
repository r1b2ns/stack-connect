import SwiftUI
import UIKit

// MARK: - Factory

@MainActor
struct RevenueViewFactory {
    static func build(target: RevenueTarget) -> some View {
        RevenueEntry(target: target)
    }
}

// MARK: - Entry

private struct RevenueEntry: View {
    @StateObject private var coordinator = RevenueCoordinator()
    @StateObject private var viewModel: RevenueViewModel

    init(target: RevenueTarget) {
        _viewModel = StateObject(wrappedValue: RevenueViewModel(target: target))
    }

    var body: some View {
        RevenueView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// One app's revenue (prototype `Revenue.dc.html`): the store badge and the
/// app, Today / 7 Days, the headline (App Store: estimated total; Google
/// Play: number of sales), six tiles by kind (tap to filter), the activity
/// list and its detail sheet. A gate card instead while revenue alerts are
/// off, or while an Apple ID account needs an API key.
///
/// Accessibility identifiers (UI tests): `revenue.screen`, `revenue.badge`,
/// `revenue.appText`, `revenue.range`, `revenue.headline`, `revenue.tile.<kind>`,
/// `revenue.activityTitle`, `revenue.showAll`, `revenue.row.<index>`,
/// `revenue.empty`, `revenue.footer`, `revenue.detail.<row key>`,
/// `revenue.detail.done`, `revenue.gate.title`, `revenue.gate.button`.
struct RevenueView<ViewModel: RevenueViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var homeCoordinator: HomeCoordinator
    @EnvironmentObject private var coordinator: RevenueCoordinator

    private var state: RevenueUiState { viewModel.uiState }
    private var summary: RevenueSummary { state.summary }

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                buildBadgeLine()
                    .padding(.bottom, 14)
                if let gate = state.gate {
                    buildGate(gate)
                } else if state.hasLoaded {
                    buildContent()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
        }
        .background(Color(.systemGroupedBackground))
        .accessibilityIdentifier("revenue.screen")
        .navigationTitle(String(localized: "Revenue"))
        .navigationBarTitleDisplayMode(.large)
        .trackScreen(.revenue)
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        // The extension records alerts while the app is in the background.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await viewModel.load() }
        }
        .sheet(item: Binding(get: { state.detail }, set: { if $0 == nil { viewModel.closeDetail() } })) { detail in
            RevenueDetailSheet(detail: detail) { viewModel.closeDetail() }
                .presentationDetents([.medium])
                // Opaque like the prototype (iOS 26 sheets are glass by
                // default): grouped background, the rows on their card.
                .presentationBackground(Color(.systemGroupedBackground))
        }
        .fullScreenCover(item: $coordinator.wizardEntry) { entry in
            AccountWizardViewFactory.build(entry: entry, source: .revenue) {
                coordinator.dismissWizard()
            }
        }
    }

    // MARK: - Header

    private func buildBadgeLine() -> some View {
        HStack(spacing: 8) {
            StackTagBadge(title: state.target.provider.storeName, color: state.target.provider.badgeColor)
                .accessibilityIdentifier("revenue.badge")
            Text(state.target.subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("revenue.appText")
        }
    }

    // MARK: - Gate

    @ViewBuilder
    private func buildGate(_ gate: RevenueGate) -> some View {
        switch gate {
        case .apiKeyRequired:
            StackGateCard(
                systemImage: "key.fill",
                color: Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255),
                title: String(localized: "Needs an API key", comment: "Revenue screen gate (Apple ID account): title."),
                message: String(localized: "This account signs in with an Apple ID. Revenue alerts need an App Store Connect API key to tell Apple where to send sales.",
                                comment: "Revenue screen gate (Apple ID account): why revenue alerts can't be turned on."),
                foot: String(localized: "Your Apple ID keeps working for everything else.",
                             comment: "Revenue screen gate (Apple ID account): note under the Add API Key button.")
            ) {
                StackTrackedButton(.addApiKey, on: .revenue) {
                    coordinator.presentAddApiKey()
                } label: {
                    Text(String(localized: "Add API Key", comment: "Revenue screen gate (Apple ID account): opens Add Account on the App Store Connect API key form."))
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("revenue.gate.button")
            }
            .padding(.top, 12)
            .overlay(alignment: .top) { gateTitleIdentifier }
        case .alertsOff:
            StackGateCard(
                systemImage: "dollarsign",
                color: RevenueEventKind.newSubscription.color,
                title: String(localized: "See sales as they happen", comment: "Revenue screen gate (revenue alerts off): title."),
                message: String(localized: "Turn on revenue alerts to list new subscriptions, purchases, refunds and cancellations here.",
                                comment: "Revenue screen gate (revenue alerts off): body."),
                foot: String(localized: "Part of StackConnect Push. Lists sales from the moment alerts are on.",
                             comment: "Revenue screen gate (revenue alerts off): note under the button. StackConnect Push is the app's push notifications feature.")
            ) {
                StackTrackedButton(.turnOnRevenueAlerts, on: .revenue) {
                    homeCoordinator.navigateToPushSettings(for: state.target.account)
                } label: {
                    Text(String(localized: "Turn On Revenue Alerts", comment: "Revenue screen gate (revenue alerts off): opens the account's push settings."))
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .accessibilityIdentifier("revenue.gate.button")
            }
            .padding(.top, 12)
            .overlay(alignment: .top) { gateTitleIdentifier }
        }
    }

    /// Which gate is on screen, for UI tests (`revenue.gate.apiKeyRequired`
    /// / `revenue.gate.alertsOff`), without changing what VoiceOver reads.
    private var gateTitleIdentifier: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: ""))
            .accessibilityIdentifier(state.gate == .apiKeyRequired ? "revenue.gate.apiKeyRequired" : "revenue.gate.alertsOff")
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        Picker(String(localized: "Period", comment: "Revenue screen: accessibility label of the Today / 7 Days control."),
               selection: Binding(get: { state.range }, set: { viewModel.select($0) })) {
            ForEach(RevenueRange.allCases) { range in
                Text(range.title).tag(range)
            }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("revenue.range")
        .padding(.bottom, 12)

        buildHeadline()

        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(summary.tiles) { tile in
                StackSelectableCountTile(label: tile.kind.pluralTitle, count: tile.count, caption: tile.caption,
                                         color: tile.kind.color, isSelected: tile.isSelected) {
                    viewModel.toggle(tile.kind)
                }
                .accessibilityIdentifier("revenue.tile.\(tile.kind.rawValue)")
            }
        }
        .padding(.top, 10)

        buildActivity()
    }

    private func buildHeadline() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(summary.range.headlineCaption)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(summary.headline)
                .font(.system(size: 34, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityIdentifier("revenue.headline")
            Text(summary.headlineNote)
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func buildActivity() -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(summary.activityTitle.uppercased(with: .current))
                .font(.footnote)
                .foregroundStyle(.secondary)
                // Read as written ("Refunds"), shown in capitals.
                .accessibilityLabel(Text(summary.activityTitle))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("revenue.activityTitle")
            Spacer()
            if summary.isFiltered {
                StackTrackedButton(.revenueShowAll, on: .revenue) {
                    viewModel.clearKind()
                } label: {
                    Text(String(localized: "Show All", comment: "Revenue screen: clears the tile filter of the activity list."))
                        .font(.subheadline)
                }
                .accessibilityIdentifier("revenue.showAll")
            }
        }
        .padding(.top, 22)
        .padding(.bottom, 6)
        .padding(.horizontal, 16)

        VStack(spacing: 0) {
            if summary.rows.isEmpty {
                Text(String(localized: "Nothing in this period.", comment: "Revenue screen: the activity list is empty for Today / 7 Days (or the selected kind)."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .padding(.horizontal, 16)
                    .accessibilityIdentifier("revenue.empty")
            }
            ForEach(Array(summary.rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    Divider().padding(.leading, 60)
                }
                StackTrackedButton(.revenueEvent, on: .revenue) {
                    viewModel.openEvent(id: row.id)
                } label: {
                    RevenueRowView(row: row)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("revenue.row.\(index)")
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

        Text(summary.footer)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
            .padding(.horizontal, 16)
            .accessibilityIdentifier("revenue.footer")
    }
}

// MARK: - Row

private struct RevenueRowView: View {
    let row: RevenueRowSummary

    var body: some View {
        HStack(spacing: 12) {
            StackIconTile(systemName: row.kind.systemImage, color: row.kind.color, size: 32, font: .subheadline.weight(.bold))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text(row.subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if let amount = row.amount {
                    Text(amount)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(row.isNegative ? RevenueEventKind.refund.color : Color.primary)
                }
                Text(row.when)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

private struct RevenueDetailSheet: View {
    let detail: RevenueDetailSummary
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(detail.rows) { row in
                        LabeledContent(row.title) {
                            Text(row.value)
                                .fontWeight(.medium)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.trailing)
                                .textSelection(.enabled)
                        }
                        .accessibilityIdentifier("revenue.detail.\(row.key)")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(.systemGroupedBackground))
            .navigationTitle(detail.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    StackTrackedButton(.done, on: .revenue) {
                        onDone()
                    } label: {
                        Text(String(localized: "Done"))
                    }
                    .accessibilityIdentifier("revenue.detail.done")
                }
            }
        }
    }
}

// MARK: - Presentation

extension RevenueEventKind {

    /// The tile's dot, the row's icon tile (prototype colors).
    var color: Color {
        switch self {
        case .newSubscription: return Color(revenueHex: 0x1F7A3D)
        case .renewal:         return Color(revenueHex: 0x0A84FF)
        case .purchase:        return Color(revenueHex: 0x5E5CE6)
        case .refund:          return Color(revenueHex: 0xD70015)
        case .cancellation:    return Color(revenueHex: 0xC25E00)
        case .billingProblem:  return Color(revenueHex: 0xA1780A)
        }
    }

    var systemImage: String {
        switch self {
        case .newSubscription: return "plus"
        case .renewal:         return "arrow.clockwise"
        case .purchase:        return "dollarsign"
        case .refund:          return "arrow.uturn.backward"
        case .cancellation:    return "xmark"
        case .billingProblem:  return "exclamationmark"
        }
    }
}

extension RevenueEventProvider {

    /// The badge's text: store names, never translated.
    var storeName: String {
        switch self {
        case .appStore:   return "App Store"
        case .googlePlay: return "Google Play"
        }
    }

    var badgeColor: Color {
        switch self {
        case .appStore:   return Color(revenueHex: 0x0A84FF)
        case .googlePlay: return Color(revenueHex: 0x01875F)
        }
    }
}

private extension Color {
    /// `0xRRGGBB`.
    init(revenueHex hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
