import Foundation

// MARK: - Row

/// One row of a Phase D list widget (Release radar, Beta feedback…): built
/// from stored data by the kind's reader, never stored itself. Semantic
/// data only: the Today module turns it into text, icons and colours.
struct NowWidgetRow: Identifiable, Hashable {
    /// Stable across loads.
    let id: String
    /// When the thing happened (sorting); `nil` when the source has no date.
    let date: Date?
    let content: NowWidgetRowContent
    /// Every row opens a screen (plan `now-tab.md` §4.2).
    var destination: TodayDestination
}

/// What a row says.
enum NowWidgetRowContent: Hashable {
    /// A store version and where it stands (Release radar).
    case release(NowReleaseRadarItem)
    /// A TestFlight tester's feedback (Beta feedback).
    case betaFeedback(NowBetaFeedbackItem)
}

// MARK: - Beta feedback

/// One TestFlight feedback (a crash or a screenshot) of one app.
struct NowBetaFeedbackItem: Hashable {
    let feedback: BetaFeedbackModel
    let appName: String
    let iconUrl: String?
    let platform: DashboardPlatform?
}

// MARK: - Release radar

/// One version of one app in one store, and the stage it is at.
struct NowReleaseRadarItem: Hashable {

    enum Stage: Hashable {
        /// Submitted, not yet picked up by the store's review.
        case waitingForReview
        /// Under the store's review.
        case inReview
        /// Refused by the store's review.
        case rejected
        /// Approved, waiting for the developer (or a phased release).
        case awaitingRelease
        /// A Google Play staged rollout in progress or halted.
        case rollout
        /// Live on a Google Play track.
        case published
    }

    /// The same row the Home's In Review / Awaiting Release widgets draw
    /// (name, icon, platform, status text and progress), or one built the
    /// same way for a published Google Play release.
    let entry: DashboardEntry
    let stage: Stage
}

// MARK: - Body

/// What a widget on Now shows.
enum NowWidgetBody: Hashable {
    /// One of the five Today sections (Live, Needs attention, Numbers,
    /// Activity, New reviews).
    case section(TodayFeedSection)
    /// A list widget of Phase D: every row, in order. The widget shows the
    /// first `NowWidgetLayout.listItemLimit`, then "See all · N".
    case rows([NowWidgetRow])

    /// Nothing to show: the widget's empty text.
    var isEmpty: Bool {
        switch self {
        case .section(let section): return section.cards.isEmpty
        case .rows(let rows):       return rows.isEmpty
        }
    }

    /// The "See all · N" count.
    var total: Int {
        switch self {
        case .section(let section): return section.total
        case .rows(let rows):       return rows.count
        }
    }

    /// The Today section, for the five current kinds.
    var section: TodayFeedSection? {
        if case .section(let section) = self { return section }
        return nil
    }

    /// The rows, for the Phase D list kinds.
    var rows: [NowWidgetRow] {
        if case .rows(let rows) = self { return rows }
        return []
    }
}

// MARK: - Data

/// What the Phase D widgets read, for every kind at once (Now shows some,
/// the Widgets gallery previews them all). Built from stored data only.
struct NowWidgetData: Hashable {
    /// Release radar's rows, in order.
    var releaseRadar: [NowWidgetRow] = []
    /// Beta feedback's rows, newest first.
    var betaFeedback: [NowWidgetRow] = []
    /// The account types the user has connected (the gallery's "Connect …"
    /// entries, Q5).
    var connectedProviders: Set<ProviderType> = []

    static let empty = NowWidgetData()

    /// The body of a Phase D kind's widget; `nil` for the Today sections.
    func body(for configuration: NowWidgetConfiguration) -> NowWidgetBody? {
        switch configuration.kind {
        case .releaseRadar: return .rows(releaseRadar)
        case .betaFeedback: return .rows(betaFeedback)
        default:            return nil
        }
    }

    /// The rows of a Phase D list kind (the full list).
    func rows(of kind: NowWidgetKind) -> [NowWidgetRow] {
        switch kind {
        case .releaseRadar: return releaseRadar
        case .betaFeedback: return betaFeedback
        default:            return []
        }
    }
}

/// Reads `NowWidgetData` from storage (no network).
protocol NowWidgetDataReading: Sendable {
    func read(context: TodayContext) async -> NowWidgetData
}

/// The live reader: every Phase D kind's reader, from `storage`.
struct NowWidgetDataReader: NowWidgetDataReading {

    let storage: PersistentStorable

    func read(context: TodayContext) async -> NowWidgetData {
        var data = NowWidgetData()
        data.connectedProviders = Set(context.accounts.values.map(\.providerType))
        data.releaseRadar = await NowReleaseRadarReader(storage: storage).rows(context: context)
        data.betaFeedback = await NowBetaFeedbackReader(storage: storage).rows(context: context)
        return data
    }
}
