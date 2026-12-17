import Foundation

/// Loads and saves `NowWidgetLayout`.
protocol NowWidgetLayoutStoring: Sendable {
    func load() async -> NowWidgetLayout
    func save(_ layout: NowWidgetLayout) async
}

/// `NowWidgetLayout` in `PersistentStorable` (`now.widgetLayout`, apart from
/// the Home widgets' `home.widget.configurations`). Nothing stored or a
/// failed read is the default layout; a failed write is logged.
struct NowWidgetLayoutStore: NowWidgetLayoutStoring {

    static let storageId = "now.widgetLayout"

    let storage: PersistentStorable

    func load() async -> NowWidgetLayout {
        do {
            return try await storage.fetch(NowWidgetLayout.self, id: Self.storageId) ?? .makeDefault()
        } catch {
            Log.print.error("[Now] Widget layout load failed: \(error.localizedDescription, privacy: .public)")
            return .makeDefault()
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
