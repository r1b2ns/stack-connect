import Foundation

// MARK: - Protocol

@MainActor
protocol RevenueViewModelProtocol: ObservableObject {
    var uiState: RevenueUiState { get }
    /// Reads the gate and the events again (on appear, back to the
    /// foreground, pull to refresh: the extension may have recorded new
    /// alerts meanwhile).
    func load() async
    /// Today / 7 Days; clears the selected kind (as the prototype).
    func select(_ range: RevenueRange)
    /// Filters the list by `kind`; the selected tile again clears it.
    func toggle(_ kind: RevenueEventKind)
    /// "Show All".
    func clearKind()
    /// Opens the detail sheet of a row.
    func openEvent(id: String)
    func closeDetail()
}

// MARK: - UiState

struct RevenueUiState {
    let target: RevenueTarget
    var hasLoaded = false
    /// A card instead of the numbers, or `nil`.
    var gate: RevenueGate?
    var range: RevenueRange = .today
    var selectedKind: RevenueEventKind?
    /// Every stored event of the app, newest first.
    var events: [RevenueEvent] = []
    /// What the screen shows for `events`, `range` and `selectedKind`.
    var summary: RevenueSummary
    /// The open detail sheet, or `nil`.
    var detail: RevenueDetailSummary?
}

// MARK: - Implementation

/// One app's revenue (plan: per-app Revenue screen v1): the revenue alerts
/// this device received (recorded by the Notification Service Extension),
/// summed for Today or the last 7 days, by kind, newest first. App Store
/// alerts carry the price, the currency and the storefront: an estimated
/// total, amounts and countries. Google Play's carry neither: counts only.
@MainActor
final class RevenueViewModel: RevenueViewModelProtocol {

    @Published private(set) var uiState: RevenueUiState

    private let events: RevenueEventReading
    private let alerts: RevenueAlertStatusReading
    private let featureFlags: FeatureFlags
    private let now: () -> Date
    private let calendar: Calendar
    private let locale: Locale

    init(target: RevenueTarget,
         events: RevenueEventReading = RevenueService(),
         alerts: RevenueAlertStatusReading = RevenueService(),
         featureFlags: FeatureFlags = .shared,
         now: @escaping () -> Date = Date.init,
         calendar: Calendar = .current,
         locale: Locale = .current) {
        self.events = events
        self.alerts = alerts
        self.featureFlags = featureFlags
        self.now = now
        self.calendar = calendar
        self.locale = locale
        uiState = RevenueUiState(target: target,
                                 summary: RevenueSummary(provider: target.provider, appName: target.appName, events: [],
                                                         range: .today, selectedKind: nil, now: now(), calendar: calendar,
                                                         locale: locale))
    }

    func load() async {
        let target = uiState.target
        uiState.gate = await gate(for: target)
        uiState.events = uiState.gate == nil ? await events.events(for: target) : []
        uiState.hasLoaded = true
        rebuild()
    }

    func select(_ range: RevenueRange) {
        guard range != uiState.range else { return }
        uiState.range = range
        uiState.selectedKind = nil
        rebuild()
    }

    func toggle(_ kind: RevenueEventKind) {
        uiState.selectedKind = uiState.selectedKind == kind ? nil : kind
        rebuild()
    }

    func clearKind() {
        uiState.selectedKind = nil
        rebuild()
    }

    func openEvent(id: String) {
        guard let event = uiState.events.first(where: { $0.id == id }) else { return }
        uiState.detail = RevenueSummary.detail(of: event, calendar: calendar, locale: locale)
    }

    func closeDetail() {
        uiState.detail = nil
    }

    // MARK: Private

    /// An Apple ID account (only while `appleIdSignIn` is ON: every Apple
    /// ID entry point follows the flag) needs an API key first; else the
    /// alerts must be on.
    private func gate(for target: RevenueTarget) async -> RevenueGate? {
        if Self.needsApiKey(target, featureFlags: featureFlags) { return .apiKeyRequired }
        return await alerts.alertsAreOn(for: target) ? nil : .alertsOff
    }

    /// An App Store Connect account added with an Apple ID, flag
    /// `appleIdSignIn` ON.
    static func needsApiKey(_ target: RevenueTarget, featureFlags: FeatureFlags) -> Bool {
        target.provider == .appStore && target.account.isAppleIdSession && featureFlags.isEnabled(.appleIdSignIn)
    }

    private func rebuild() {
        let target = uiState.target
        uiState.summary = RevenueSummary(provider: target.provider, appName: target.appName, events: uiState.events,
                                         range: uiState.range, selectedKind: uiState.selectedKind, now: now(),
                                         calendar: calendar, locale: locale)
    }
}
