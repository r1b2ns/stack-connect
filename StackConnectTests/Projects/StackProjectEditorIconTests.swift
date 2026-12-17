import XCTest
@testable import StackConnect

/// The project editor's icon: the sheet's OK vs Cancel, Save, the app icon
/// fallback, and the photo files (committed on Save, deleted when replaced,
/// with the project, or when a save fails).
@MainActor
final class StackProjectEditorIconTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var files: MockStackProjectIconFileStore!
    private var store: StackProjectStore!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        files = MockStackProjectIconFileStore()
        store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter(), iconFiles: files)
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        storage = nil
        files = nil
        store = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(_ mode: StackProjectEditorMode) -> StackProjectEditorViewModel {
        StackProjectEditorViewModel(mode: mode, store: store, storage: storage,
                                    inventory: StubStackProjectInventoryLoader(),
                                    firebaseLoader: StubStackProjectFirebaseLoader(), analytics: analytics,
                                    iconFiles: files, photoProcessor: StubStackProjectPhotoProcessor())
    }

    // MARK: - Draft

    func testANewProjectStartsWithTheDefaultLook() {
        let sut = makeSUT(.create)

        XCTAssertEqual(sut.uiState.iconDraft, StackProjectIconDraft())
        XCTAssertEqual(sut.uiState.tile, .default)
    }

    func testOpeningTheSheetIsTracked() {
        let sut = makeSUT(.create)

        _ = sut.makeIconPickerViewModel(isCameraAvailable: false)

        XCTAssertEqual(analytics.trackedEvents.last, .buttonTap(.changeProjectIcon, on: .projectEditor))
    }

    func testOKAppliesTheIconAndSaveStoresIt() async throws {
        let sut = makeSUT(.create)
        sut.setName("Contoso Mobile")
        let picker = sut.makeIconPickerViewModel(isCameraAvailable: false)
        picker.selectColor(.purple)
        picker.selectSymbol("bolt.fill")
        XCTAssertNil(sut.uiState.iconDraft.appearance.icon, "nothing reaches the draft before OK")

        picker.confirm()
        XCTAssertEqual(sut.uiState.iconDraft.appearance, StackProjectAppearance(color: .purple, icon: .symbol("bolt.fill")))
        XCTAssertEqual(sut.uiState.tile, StackProjectTile(content: .symbol("bolt.fill"), color: .purple))

        let result = await sut.save()
        let saved = try XCTUnwrap(result)

        XCTAssertEqual(saved.color, .purple)
        XCTAssertEqual(saved.icon, .symbol("bolt.fill"))
        let stored = try await store.project(id: saved.id)
        XCTAssertEqual(stored?.icon, .symbol("bolt.fill"))
    }

    func testCancelKeepsTheDraft() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(color: .green, icon: .initials), items: [])
        let sut = makeSUT(.edit(project))
        let picker = sut.makeIconPickerViewModel(isCameraAvailable: false)
        XCTAssertEqual(picker.uiState.tab, .symbol)
        picker.selectSymbol("star.fill")

        picker.cancel()

        XCTAssertEqual(sut.uiState.iconDraft.appearance, StackProjectAppearance(color: .green, icon: .initials))
        let result = await sut.save()
        let saved = try XCTUnwrap(result)
        XCTAssertEqual(saved.icon, .initials)
    }

    /// Editing keeps the color and icon unless the sheet changed them.
    func testEditingTheNameKeepsTheIcon() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(color: .pink, icon: .symbol("heart.fill")), items: [])
        let sut = makeSUT(.edit(project))
        sut.setName("Contoso 2")

        let result = await sut.save()
        let saved = try XCTUnwrap(result)

        XCTAssertEqual(saved.appearance, StackProjectAppearance(color: .pink, icon: .symbol("heart.fill")))
    }

    // MARK: - App icon

    func testAnAppIconFollowsTheSelection() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(color: .blue, icon: .app(StackProjectFixtures.iosItem)),
                                             items: [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem])
        let sut = makeSUT(.edit(project))
        await sut.load()
        XCTAssertEqual(sut.uiState.tile.content, .app(iconURL: URL(string: "https://example.com/icon.png")!, title: "Contoso"))
        XCTAssertEqual(sut.makeIconPickerViewModel(isCameraAvailable: false).uiState.apps.map(\.item), [StackProjectFixtures.iosItem])

        sut.remove(StackProjectFixtures.iosItem)

        XCTAssertEqual(sut.uiState.tile, StackProjectTile(content: .symbol(StackProjectIcon.defaultSymbol), color: .blue),
                       "the app is unlinked: the default look on the project's color")
        XCTAssertTrue(sut.makeIconPickerViewModel(isCameraAvailable: false).uiState.apps.isEmpty)
    }

    /// The account deletion cascade unlinks the app: the stored project
    /// draws the default look.
    func testAnAppUnlinkedOutsideTheEditorFallsBack() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(icon: .app(StackProjectFixtures.iosItem)),
                                             items: [StackProjectFixtures.iosItem])
        try await store.removeItems(ofAccount: "asc")

        let fetched = try await store.project(id: project.id)
        let stored = try XCTUnwrap(fetched)
        let tile = StackProjectTile(project: stored, inventory: StackProjectFixtures.inventory(), files: files)

        XCTAssertEqual(tile, .default)
        XCTAssertNil(stored.effectiveIcon)
    }

    // MARK: - Photos

    func testAPhotoIsSavedAndTheReplacedOneDeleted() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(icon: .photo(fileName: "old.jpg")), items: [])
        let sut = makeSUT(.edit(project))
        let picker = sut.makeIconPickerViewModel(isCameraAvailable: false)
        XCTAssertEqual(picker.uiState.tab, .photo)
        await picker.usePhoto(Data([1, 2]))
        picker.confirm()
        let staged = try XCTUnwrap(sut.uiState.iconDraft.stagedPhoto)
        XCTAssertTrue(files.committed.isEmpty, "nothing is written to the store before Save")

        let result = await sut.save()
        let saved = try XCTUnwrap(result)

        let committed = try XCTUnwrap(files.committed.first)
        XCTAssertEqual(saved.icon, .photo(fileName: committed))
        XCTAssertEqual(files.deleted, ["old.jpg"], "the replaced photo is deleted")
        XCTAssertEqual(files.discarded, [staged], "the staged copy is dropped")
        XCTAssertNil(sut.uiState.iconDraft.stagedPhoto)
    }

    func testReplacingAPhotoWithASymbolDeletesIt() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(icon: .photo(fileName: "old.jpg")), items: [])
        let sut = makeSUT(.edit(project))
        let picker = sut.makeIconPickerViewModel(isCameraAvailable: false)
        picker.selectSymbol("globe")
        picker.confirm()

        let result = await sut.save()
        XCTAssertNotNil(result)

        XCTAssertEqual(files.deleted, ["old.jpg"])
    }

    func testKeepingThePhotoDeletesNothing() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(icon: .photo(fileName: "old.jpg")), items: [])
        let sut = makeSUT(.edit(project))
        sut.setName("Renamed")

        let result = await sut.save()
        XCTAssertNotNil(result)

        XCTAssertTrue(files.deleted.isEmpty)
    }

    func testDeletingAProjectDeletesItsPhoto() async throws {
        let project = try await store.create(name: "Contoso", description: nil,
                                             appearance: StackProjectAppearance(icon: .photo(fileName: "p.jpg")), items: [])

        try await store.delete(id: project.id)

        XCTAssertEqual(files.deleted, ["p.jpg"])
    }

    func testCancellingTheEditorDropsAStagedPhoto() async throws {
        let sut = makeSUT(.create)
        let picker = sut.makeIconPickerViewModel(isCameraAvailable: false)
        await picker.usePhoto(Data([1]))
        picker.confirm()
        let staged = try XCTUnwrap(sut.uiState.iconDraft.stagedPhoto)

        sut.discardDraft()

        XCTAssertEqual(files.discarded, [staged])
        XCTAssertTrue(files.committed.isEmpty)
    }

    func testAPhotoReplacedBeforeSaveIsDropped() async throws {
        let sut = makeSUT(.create)
        let first = sut.makeIconPickerViewModel(isCameraAvailable: false)
        await first.usePhoto(Data([1]))
        first.confirm()
        let firstPhoto = try XCTUnwrap(sut.uiState.iconDraft.stagedPhoto)

        let second = sut.makeIconPickerViewModel(isCameraAvailable: false)
        second.selectInitials()
        second.confirm()

        XCTAssertEqual(files.discarded, [firstPhoto])
        XCTAssertEqual(sut.uiState.iconDraft.appearance.icon, .initials)
    }

    /// The project is gone when saving: the copy written for it is deleted,
    /// the draft keeps its photo.
    func testAFailedSaveDeletesTheCommittedCopy() async throws {
        let project = try await store.create(name: "Contoso", items: [])
        let sut = makeSUT(.edit(project))
        let picker = sut.makeIconPickerViewModel(isCameraAvailable: false)
        await picker.usePhoto(Data([1]))
        picker.confirm()
        try await store.delete(id: project.id)

        let saved = await sut.save()

        XCTAssertNil(saved)
        let committed = try XCTUnwrap(files.committed.first)
        XCTAssertEqual(files.deleted, [committed])
        XCTAssertNotNil(sut.uiState.iconDraft.stagedPhoto)
    }

    func testAFailedCommitSavesNothing() async throws {
        files.failsCommit = true
        let sut = makeSUT(.create)
        sut.setName("Contoso")
        let picker = sut.makeIconPickerViewModel(isCameraAvailable: false)
        await picker.usePhoto(Data([1]))
        picker.confirm()

        let saved = await sut.save()

        XCTAssertNil(saved)
        XCTAssertNotNil(sut.uiState.errorMessage)
        let stored = try await store.projects()
        XCTAssertTrue(stored.isEmpty)
    }
}
