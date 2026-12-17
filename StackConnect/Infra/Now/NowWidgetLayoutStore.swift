import Foundation

/// Loads and saves `NowWidgetLayout`.
protocol NowWidgetLayoutStoring: Sendable {
    /// The stored layout; `nil` when nothing is stored yet (the default
    /// layout applies). Throws when the read failed: the stored layout may
    /// exist, so nothing may be saved over it.
    func load() async throws -> NowWidgetLayout?
    func save(_ layout: NowWidgetLayout) async
}

/// `NowWidgetLayout` in `PersistentStorable` (`now.widgetLayout`, apart from
/// the Home widgets' `home.widget.configurations`). A failed write is
/// logged.
struct NowWidgetLayoutStore: NowWidgetLayoutStoring {

    static let storageId = "now.widgetLayout"

    let storage: PersistentStorable

    func load() async throws -> NowWidgetLayout? {
        do {
            return try await storage.fetch(NowWidgetLayout.self, id: Self.storageId)
        } catch {
            Log.print.error("[Now] Widget layout load failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    func save(_ layout: NowWidgetLayout) async {
        do {
            try await storage.save(layout, id: Self.storageId)
        } catch {
            Log.print.error("[Now] Widget layout save failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
