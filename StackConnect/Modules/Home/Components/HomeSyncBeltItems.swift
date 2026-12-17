import SwiftUI
import UIKit

// The tiles of the Home sync card's conveyor belt (`StackSyncBeltAnimation`):
// the icons of the user's own apps that this device already downloaded, or,
// when none is cached yet, the project symbols on the project palette.
// Never touches the network.

// MARK: - Selection

/// Which tiles ride the belt. Pure, so the rules are unit tested.
enum HomeSyncBeltItemSelector {

    /// At most this many distinct tiles; the belt cycles through them.
    static let maxItems = 8

    /// The cached app icons when there is at least one, else the fallback
    /// symbols on the project colors (blue, green, orange, … cycling); at most
    /// `limit` tiles, in the given order.
    static func items(
        cachedIcons: [UIImage],
        fallbackSymbols: [String] = projectSymbols,
        limit: Int = maxItems
    ) -> [StackSyncBeltItem] {
        guard limit > 0 else { return [] }
        if !cachedIcons.isEmpty {
            return cachedIcons.prefix(limit).map(StackSyncBeltItem.image)
        }
        return fallbackSymbols.prefix(limit).enumerated().map { index, name in
            .symbol(name, color: StackProjectColor.cycling(index).color)
        }
    }

    /// The symbols of the project icon picker (`StackProjectIcon.symbols`),
    /// minus the default Projects glyph: the box already shows it.
    static var projectSymbols: [String] {
        StackProjectIcon.symbols.filter { $0 != StackProjectIcon.defaultSymbol }
    }

    /// The tiles shown before the cached icons are read (and in previews):
    /// the first project symbols.
    static var placeholderItems: [StackSyncBeltItem] {
        items(cachedIcons: [])
    }

    /// The store icon URLs of every app the user has (App Store Connect and
    /// Google Play, archived apps left out), each once, in inventory order.
    static func iconURLs(in inventory: StackProjectInventory) -> [URL] {
        var seen = Set<URL>()
        return inventory.candidateSections()
            .flatMap(\.candidates)
            .compactMap(\.iconURL)
            .filter { seen.insert($0).inserted }
    }
}

// MARK: - Cached icons

/// Reads an image this device already downloaded, never the network.
protocol CachedIconReading: Sendable {
    /// The image cached for `url`, decoded and downsized for a belt tile;
    /// `nil` when nothing is cached (or it isn't an image).
    func cachedImage(for url: URL) async -> UIImage?
}

/// The app icons `StackAppIcon` loaded: `AsyncImage` goes through
/// `URLSession.shared`, whose responses land in `URLCache.shared`. Looks the
/// URL up there only (no request is ever sent) and decodes off the main
/// thread into a small thumbnail, so the belt never decodes per frame.
struct URLCacheIconReader: CachedIconReading {

    /// Pixels per side of the decoded thumbnail (the 26 pt tile at 3x).
    private static let thumbnailSide: CGFloat = 78

    func cachedImage(for url: URL) async -> UIImage? {
        await Task.detached(priority: .utility) { () -> UIImage? in
            let request = URLRequest(url: url, cachePolicy: .returnCacheDataDontLoad)
            guard let data = URLCache.shared.cachedResponse(for: request)?.data,
                  let image = UIImage(data: data) else { return nil }
            let side = Self.thumbnailSide
            return image.preparingThumbnail(of: CGSize(width: side, height: side)) ?? image
        }.value
    }
}

// MARK: - Provider

/// The belt's tiles for the Home sync card.
@MainActor
protocol HomeSyncBeltItemsProviding {
    func beltItems() async -> [StackSyncBeltItem]
}

/// Reads the user's apps from storage (`StackProjectInventoryLoading`, never
/// the network), keeps the ones whose icon is already cached and picks the
/// tiles with `HomeSyncBeltItemSelector`. Apps and fallback symbols are
/// shuffled, so each sync shows a different mix.
@MainActor
struct HomeSyncBeltItemsProvider: HomeSyncBeltItemsProviding {

    private let inventoryLoader: StackProjectInventoryLoading
    private let iconReader: CachedIconReading
    private let limit: Int
    private let randomizes: Bool

    init(
        inventoryLoader: StackProjectInventoryLoading? = nil,
        iconReader: CachedIconReading = URLCacheIconReader(),
        limit: Int = HomeSyncBeltItemSelector.maxItems,
        randomizes: Bool = true
    ) {
        self.inventoryLoader = inventoryLoader ?? StackProjectInventoryLoader(storage: SwiftDataStorable.shared)
        self.iconReader = iconReader
        self.limit = limit
        self.randomizes = randomizes
    }

    func beltItems() async -> [StackSyncBeltItem] {
        let inventory = await inventoryLoader.load()
        var icons: [UIImage] = []
        for url in ordered(HomeSyncBeltItemSelector.iconURLs(in: inventory)) {
            guard icons.count < limit else { break }
            if let icon = await iconReader.cachedImage(for: url) {
                icons.append(icon)
            }
        }
        return HomeSyncBeltItemSelector.items(
            cachedIcons: icons,
            fallbackSymbols: ordered(HomeSyncBeltItemSelector.projectSymbols),
            limit: limit
        )
    }

    private func ordered<Element>(_ elements: [Element]) -> [Element] {
        randomizes ? elements.shuffled() : elements
    }
}
