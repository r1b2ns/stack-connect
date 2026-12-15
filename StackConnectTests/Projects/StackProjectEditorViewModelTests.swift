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
        XCTAssertTrue(sut.uiState.groups.isEmpty, "nothing reaches the draft before Done")
        picker.done()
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

    func testTheNameStopsAtTheLimitAndAnOldLongNameShowsWhole() async throws {
        let sut = makeSUT(.create)
        sut.setName(String(repeating: "a", count: 40))
        sut.setName(String(repeating: "a", count: 41))
        XCTAssertEqual(sut.uiState.name.count, 40, "Typing stops at 40")
        sut.setName(String(repeating: "p", count: 70))
        XCTAssertEqual(sut.uiState.name, String(repeating: "p", count: 40), "A paste is cut")

        let long = String(repeating: "L", count: 50)
        let old = StackProject(name: long)
        let storage = MockPersistentStorable()
        try await storage.save(old, id: old.storageId)
        let oldStore = StackProjectStore(storage: storage, notificationCenter: NotificationCenter())
        let editor = StackProjectEditorViewModel(mode: .edit(old), store: oldStore, storage: storage,
                                                 inventory: StubStackProjectInventoryLoader(),
                                                 firebaseLoader: StubStackProjectFirebaseLoader(), analytics: analytics)
        XCTAssertEqual(editor.uiState.name, long, "Shown whole until edited")
        let result = await editor.save()
        XCTAssertEqual(try XCTUnwrap(result).name, long, "Saving without editing the name keeps it")
    }

    func testCreateSavesATrimmedDescription() async throws {
        let sut = makeSUT(.create)
        await sut.load()
        sut.uiState.name = "Contoso"
        sut.uiState.description = "  Charging apps \n"

        let result = await sut.save()
        let saved = try XCTUnwrap(result)

        XCTAssertEqual(saved.description, "Charging apps")
        let stored = try await store.projects()
        XCTAssertEqual(stored.first?.description, "Charging apps")
    }

    func testEditShowsAndChangesTheDescription() async throws {
        let project = try await store.create(name: "Contoso", description: "Charging apps", color: .green,
                                             items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(.edit(project))
        XCTAssertEqual(sut.uiState.description, "Charging apps")

        sut.uiState.description = "Charging and payments"
        let result = await sut.save()
        let saved = try XCTUnwrap(result)
        XCTAssertEqual(saved.description, "Charging and payments")
        XCTAssertEqual(saved.color, .green, "Editing keeps the color")

        let clearing = makeSUT(.edit(saved))
        clearing.uiState.description = "  "
        let clearedResult = await clearing.save()
        let cleared = try XCTUnwrap(clearedResult)
        XCTAssertNil(cleared.description, "A blank description is removed")
    }

    /// Back from the picker with changes, then Discard: the draft keeps
    /// what it had; nothing is saved either.
    func testDiscardingThePickerLeavesTheDraftUnchanged() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(.edit(project))
        await sut.load()
        let picker = sut.makePickerViewModel()
        picker.toggle(StackProjectFixtures.iosItem)
        picker.toggle(StackProjectFixtures.azureItem)

        XCTAssertFalse(picker.requestLeave())
        picker.discardChanges()

        XCTAssertEqual(sut.uiState.selection, [StackProjectFixtures.iosItem])
        XCTAssertEqual(sut.uiState.groups.map(\.id), ["apple"])
        let stored = try await store.project(id: project.id)
        XCTAssertEqual(stored?.items, [StackProjectFixtures.iosItem])
    }

    /// Done in the picker changes the draft only: the project is saved with
    /// the editor's Save, as before.
    func testPickerDoneIsSavedWithTheEditorsSave() async throws {
        let project = try await store.create(name: "Contoso", items: [StackProjectFixtures.iosItem])
        let sut = makeSUT(.edit(project))
        await sut.load()
        let picker = sut.makePickerViewModel()
        picker.toggle(StackProjectFixtures.androidItem)
        picker.done()

        let beforeSave = try await store.project(id: project.id)
        XCTAssertEqual(beforeSave?.items, [StackProjectFixtures.iosItem], "Done doesn't write the project")

        _ = await sut.save()
        let afterSave = try await store.project(id: project.id)
        XCTAssertEqual(afterSave?.items, [StackProjectFixtures.iosItem, StackProjectFixtures.androidItem])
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
