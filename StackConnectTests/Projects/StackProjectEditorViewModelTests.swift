import XCTest
@testable import StackConnect

@MainActor
final class StackProjectEditorViewModelTests: XCTestCase {

    private var storage: MockPersistentStorable!
    private var store: StackProjectStore!
    private var analytics: MockAnalyticsTracker!

    override func setUp() async throws {
        try await super.setUp()
        storage = MockPersistentStorable()
        store = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        storage = nil
        store = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(_ mode: StackProjectEditorMode) -> StackProjectEditorViewModel {
        StackProjectEditorViewModel(mode: mode, store: store, storage: storage,
                                    inventory: StubStackProjectInventoryLoader(),
                                    firebaseLoader: StubStackProjectFirebaseLoader(), analytics: analytics)
    }

    func testANameIsRequired() {
        let sut = makeSUT(.create)
        XCTAssertFalse(sut.uiState.canSave)

        sut.uiState.name = "   "
        XCTAssertFalse(sut.uiState.canSave)

        sut.uiState.name = "Contoso"
        XCTAssertTrue(sut.uiState.canSave)
    }

    func testCreateSavesTheNameAndThePickedItems() async throws {
        let sut = makeSUT(.create)
        await sut.load()
        sut.uiState.name = "Contoso"
        let picker = sut.makePickerViewModel()
        picker.toggle(StackProjectFixtures.iosItem)
        picker.toggle(StackProjectFixtures.azureItem)
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple", "code"], "the editor groups what the picker selected")

        let result = await sut.save()
        let saved = try XCTUnwrap(result)

        XCTAssertEqual(saved.name, "Contoso")
        XCTAssertEqual(saved.items, [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem])
        let stored = try await store.projects()
        XCTAssertEqual(stored, [saved])
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.createProject, on: .projectEditor, result: .success, parameters: ["count": .string("2_5")]))
    }

    func testEditRenamesAndUnlinks() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.androidItem])
        let sut = makeSUT(.edit(project))
        await sut.load()
        XCTAssertEqual(sut.uiState.name, "Contoso")
        XCTAssertEqual(sut.uiState.selectedCount, 2)

        sut.uiState.name = "Contoso Mobile"
        sut.remove(StackProjectFixtures.iosItem)
        let result = await sut.save()
        let saved = try XCTUnwrap(result)

        XCTAssertEqual(saved.id, project.id)
        XCTAssertEqual(saved.name, "Contoso Mobile")
        XCTAssertEqual(saved.items, [StackProjectFixtures.androidItem])
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.updateProject, on: .projectEditor, result: .success, parameters: ["count": .string("1")]))
    }

    func testEditingAProjectDeletedMeanwhileShowsAnError() async throws {
        let project = try await store.create(name: "Contoso", items: [])
        try await store.delete(id: project.id)
        let sut = makeSUT(.edit(project))

        let saved = await sut.save()

        XCTAssertNil(saved)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertFalse(sut.uiState.isSaving)
    }
}
