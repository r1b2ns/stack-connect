import SwiftUI
import UIKit
import XCTest
@testable import StackConnect

/// The Home sync card's belt tiles: the user's cached app icons first, the
/// project symbols when none is cached, never more than the cap.
@MainActor
final class HomeSyncBeltItemsTests: XCTestCase {

    // MARK: - Selector

    func test_items_withCachedIcons_usesTheIconsInOrder() {
        let icons = [makeImage(), makeImage(), makeImage()]

        let items = HomeSyncBeltItemSelector.items(cachedIcons: icons, fallbackSymbols: ["bolt.fill"])

        XCTAssertEqual(items, icons.map(StackSyncBeltItem.image))
    }

    func test_items_withoutCachedIcons_fallsBackToSymbolsOnTheProjectColors() {
        let items = HomeSyncBeltItemSelector.items(cachedIcons: [], fallbackSymbols: ["bolt.fill", "star.fill", "heart.fill"])

        XCTAssertEqual(items, [
            .symbol("bolt.fill", color: StackProjectColor.cycling(0).color),
            .symbol("star.fill", color: StackProjectColor.cycling(1).color),
            .symbol("heart.fill", color: StackProjectColor.cycling(2).color)
        ])
    }

    func test_items_capsCachedIconsAtTheLimit() {
        let icons = (0..<12).map { _ in makeImage() }

        let items = HomeSyncBeltItemSelector.items(cachedIcons: icons)

        XCTAssertEqual(items.count, HomeSyncBeltItemSelector.maxItems)
        XCTAssertEqual(items, icons.prefix(HomeSyncBeltItemSelector.maxItems).map(StackSyncBeltItem.image))
    }

    func test_items_capsFallbackSymbolsAtTheLimit() {
        let items = HomeSyncBeltItemSelector.items(cachedIcons: [], limit: 3)

        XCTAssertEqual(items.count, 3)
    }

    func test_items_withZeroLimit_isEmpty() {
        XCTAssertTrue(HomeSyncBeltItemSelector.items(cachedIcons: [makeImage()], limit: 0).isEmpty)
    }

    func test_projectSymbols_areThePickerSymbolsWithoutTheDefaultGlyph() {
        let symbols = HomeSyncBeltItemSelector.projectSymbols

        XCTAssertFalse(symbols.contains(StackProjectIcon.defaultSymbol))
        XCTAssertEqual(symbols, StackProjectIcon.symbols.filter { $0 != StackProjectIcon.defaultSymbol })
    }

    func test_iconURLs_listsEveryStoreAppIconOnce_skippingArchivedApps() throws {
        var inventory = StackProjectFixtures.inventory()
        var android = StackProjectFixtures.androidApp
        android.iconUrl = "https://example.com/android.png"
        // The same icon twice is looked up once.
        let duplicate = AppModel(id: "1003", name: "Contoso Copy", bundleId: "com.contoso.copy", accountId: "asc",
                                 iconUrl: "https://example.com/icon.png")
        inventory.appStoreApps["asc"]?.append(duplicate)
        inventory.googlePlayApps["play"] = [android]

        let urls = HomeSyncBeltItemSelector.iconURLs(in: inventory)

        XCTAssertEqual(urls, [
            try XCTUnwrap(URL(string: "https://example.com/icon.png")),
            try XCTUnwrap(URL(string: "https://example.com/android.png"))
        ])
    }

    // MARK: - Provider

    func test_beltItems_prefersCachedIcons() async throws {
        let icon = makeImage()
        let reader = StubCachedIconReader(images: [try XCTUnwrap(URL(string: "https://example.com/icon.png")): icon])
        let sut = makeSUT(reader: reader)

        let items = await sut.beltItems()

        XCTAssertEqual(items, [.image(icon)])
    }

    func test_beltItems_withNothingCached_fallsBackToProjectSymbols() async {
        let reader = StubCachedIconReader(images: [:])
        let sut = makeSUT(reader: reader)

        let items = await sut.beltItems()

        XCTAssertEqual(items, HomeSyncBeltItemSelector.items(cachedIcons: []))
        XCTAssertEqual(items.count, HomeSyncBeltItemSelector.maxItems)
        XCTAssertEqual(reader.requestedURLs.count, 1, "Looks up the one store app's icon in the cache")
    }

    func test_beltItems_stopsLookingUpOnceTheCapIsReached() async {
        var inventory = StackProjectFixtures.inventory()
        let apps = (0..<5).map { index in
            AppModel(id: "app\(index)", name: "App \(index)", bundleId: "com.app.\(index)", accountId: "asc",
                     iconUrl: "https://example.com/\(index).png")
        }
        inventory.appStoreApps["asc"] = apps
        let images = Dictionary(uniqueKeysWithValues: apps.compactMap { app in
            app.iconUrl.flatMap(URL.init(string:)).map { ($0, makeImage()) }
        })
        let reader = StubCachedIconReader(images: images)
        let sut = makeSUT(inventory: inventory, reader: reader, limit: 2)

        let items = await sut.beltItems()

        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(reader.requestedURLs.count, 2)
    }

    // MARK: - Helpers

    private func makeSUT(
        inventory: StackProjectInventory = StackProjectFixtures.inventory(),
        reader: StubCachedIconReader,
        limit: Int = HomeSyncBeltItemSelector.maxItems
    ) -> HomeSyncBeltItemsProvider {
        HomeSyncBeltItemsProvider(
            inventoryLoader: StubStackProjectInventoryLoader(inventory),
            iconReader: reader,
            limit: limit,
            randomizes: false
        )
    }

    private func makeImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
    }
}

/// Cached images by URL; records every lookup.
private final class StubCachedIconReader: CachedIconReading, @unchecked Sendable {

    private let images: [URL: UIImage]
    private let lock = NSLock()
    private var _requestedURLs: [URL] = []

    var requestedURLs: [URL] {
        lock.withLock { _requestedURLs }
    }

    init(images: [URL: UIImage]) {
        self.images = images
    }

    func cachedImage(for url: URL) async -> UIImage? {
        lock.withLock { _requestedURLs.append(url) }
        return images[url]
    }
}
