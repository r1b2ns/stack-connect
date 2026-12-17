import XCTest
@testable import StackConnect

/// The "Project Icon" sheet: picking each kind, its tabs, OK vs Cancel, the
/// staged photos it leaves behind, and its analytics.
@MainActor
final class StackProjectIconPickerViewModelTests: XCTestCase {

    private var files: MockStackProjectIconFileStore!
    private var analytics: MockAnalyticsTracker!
    private var confirmed: [StackProjectIconDraft] = []

    private let iosOption = StackProjectIconAppOption(item: StackProjectFixtures.iosItem, title: "Contoso", subtitle: "Contoso Apple",
                                                      iconURL: URL(string: "https://example.com/icon.png")!)

    override func setUp() async throws {
        try await super.setUp()
        files = MockStackProjectIconFileStore()
        analytics = MockAnalyticsTracker()
        confirmed = []
    }

    override func tearDown() async throws {
        files = nil
        analytics = nil
        try await super.tearDown()
    }

    private func makeSUT(draft: StackProjectIconDraft = StackProjectIconDraft(), apps: [StackProjectIconAppOption]? = nil,
                         processor: StubStackProjectPhotoProcessor = StubStackProjectPhotoProcessor()) -> StackProjectIconPickerViewModel {
        StackProjectIconPickerViewModel(
            name: "Contoso Mobile", items: [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem], draft: draft,
            apps: apps ?? [iosOption], isCameraAvailable: false, files: files, processor: processor, analytics: analytics
        ) { [weak self] draft in
            self?.confirmed.append(draft)
        }
    }

    // MARK: - Opening

    func testItOpensOnTheTabOfTheCurrentIcon() {
        XCTAssertEqual(makeSUT().uiState.tab, .symbol, "the default look")
        XCTAssertEqual(makeSUT(draft: StackProjectIconDraft(appearance: StackProjectAppearance(icon: .initials))).uiState.tab, .symbol)
        XCTAssertEqual(makeSUT(draft: StackProjectIconDraft(appearance: StackProjectAppearance(icon: .photo(fileName: "p.jpg")))).uiState.tab, .photo)
        XCTAssertEqual(makeSUT(draft: StackProjectIconDraft(appearance: StackProjectAppearance(icon: .app(StackProjectFixtures.iosItem)))).uiState.tab, .app)
        XCTAssertEqual(makeSUT(draft: StackProjectIconDraft(stagedPhoto: URL(fileURLWithPath: "/staging/x.jpg"))).uiState.tab, .photo)
    }

    func testTheDefaultLookSelectsTheDefaultSymbolAndTheOrangeSwatch() {
        let sut = makeSUT()

        XCTAssertTrue(sut.uiState.isSymbolSelected(StackProjectIcon.defaultSymbol))
        XCTAssertFalse(sut.uiState.isInitialsSelected)
        XCTAssertEqual(sut.uiState.draft.pickerColor, .orange)
        XCTAssertEqual(sut.uiState.initials, "CM")
    }

    // MARK: - Picking

    func testPickingAColorAndASymbol() {
        let sut = makeSUT()

        sut.selectColor(.green)
        sut.selectSymbol("leaf.fill")

        XCTAssertEqual(sut.uiState.draft.appearance, StackProjectAppearance(color: .green, icon: .symbol("leaf.fill")))
        XCTAssertEqual(sut.uiState.tile, StackProjectTile(content: .symbol("leaf.fill"), color: .green))
        XCTAssertTrue(sut.uiState.isSymbolSelected("leaf.fill"))
    }

    /// A symbol of a later section (added with the grouped catalog) is offered.
    func testPickingASymbolOfALaterSection() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.symbolSections, StackProjectIcon.SymbolSection.allCases)
        sut.selectSymbol("terminal.fill")

        XCTAssertEqual(sut.uiState.draft.appearance.icon, .symbol("terminal.fill"))
        XCTAssertTrue(sut.uiState.isSymbolSelected("terminal.fill"))
        XCTAssertFalse(sut.uiState.isSymbolSelected(StackProjectIcon.defaultSymbol))
    }

    func testPickingTheInitials() {
        let sut = makeSUT()

        sut.selectInitials()

        XCTAssertEqual(sut.uiState.draft.appearance.icon, .initials)
        XCTAssertEqual(sut.uiState.tile.content, .initials("CM"))
        XCTAssertTrue(sut.uiState.isInitialsSelected)
    }

    func testASymbolNotOfferedIsIgnored() {
        let sut = makeSUT()

        sut.selectSymbol("rocket.fill")

        XCTAssertNil(sut.uiState.draft.appearance.icon)
    }

    func testPickingAnAppIcon() {
        let sut = makeSUT()

        sut.selectApp(StackProjectFixtures.iosItem)

        XCTAssertEqual(sut.uiState.draft.appearance.icon, .app(StackProjectFixtures.iosItem))
        XCTAssertEqual(sut.uiState.tile.content, .app(iconURL: iosOption.iconURL, title: "Contoso"))
        XCTAssertTrue(sut.uiState.isAppSelected(StackProjectFixtures.iosItem))
    }

    /// Only the apps listed (with an icon) can be picked.
    func testAnAppNotListedIsIgnored() {
        let sut = makeSUT()

        sut.selectApp(StackProjectFixtures.androidItem)

        XCTAssertNil(sut.uiState.draft.appearance.icon)
    }

    func testPickingAPhotoStagesTheSquareJPEG() async {
        let sut = makeSUT()

        await sut.usePhoto(Data([1, 2, 3]))

        XCTAssertEqual(files.staged.count, 1)
        XCTAssertEqual(sut.uiState.draft.stagedPhoto, files.staged.first)
        XCTAssertEqual(sut.uiState.draft.kind, .photo)
        XCTAssertEqual(sut.uiState.tile.content, files.staged.first.map(StackProjectTile.Content.photo))
        XCTAssertFalse(sut.uiState.isProcessingPhoto)
        XCTAssertNil(sut.uiState.errorMessage)
    }

    func testAnUnreadablePhotoShowsAnError() async {
        let sut = makeSUT(processor: StubStackProjectPhotoProcessor(fails: true))

        await sut.usePhoto(Data([1]))

        XCTAssertTrue(files.staged.isEmpty)
        XCTAssertNil(sut.uiState.draft.stagedPhoto)
        XCTAssertEqual(sut.uiState.errorMessage, StackProjectIconCopy.photoError)
    }

    // MARK: - OK / Cancel

    func testOKHandsTheDraftToTheEditor() {
        let sut = makeSUT()
        sut.selectColor(.purple)
        sut.selectSymbol("bolt.fill")

        sut.confirm()

        XCTAssertEqual(confirmed, [StackProjectIconDraft(appearance: StackProjectAppearance(color: .purple, icon: .symbol("bolt.fill")))])
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.setProjectIcon, on: .projectIconPicker, parameters: ["kind": .string("symbol")]))
    }

    func testCancelChangesNothing() {
        let sut = makeSUT()
        sut.selectSymbol("bolt.fill")

        sut.cancel()
        sut.confirm()

        XCTAssertTrue(confirmed.isEmpty, "Cancel closes the sheet: a later OK (the swipe's onDisappear) does nothing")
    }

    func testOKKeepsThePickedPhotoAndDropsTheOthers() async {
        let sut = makeSUT()
        await sut.usePhoto(Data([1]))
        await sut.usePhoto(Data([2]))

        sut.confirm()

        XCTAssertEqual(files.staged.count, 2)
        XCTAssertEqual(confirmed.first?.stagedPhoto, files.staged.last)
        XCTAssertEqual(files.discarded, [files.staged[0]])
        XCTAssertEqual(analytics.trackedEvents.last,
                       .action(.setProjectIcon, on: .projectIconPicker, parameters: ["kind": .string("photo")]))
    }

    func testAPhotoReplacedByASymbolIsDropped() async {
        let sut = makeSUT()
        await sut.usePhoto(Data([1]))
        sut.selectSymbol("star.fill")

        sut.confirm()

        XCTAssertNil(confirmed.first?.stagedPhoto)
        XCTAssertEqual(confirmed.first?.appearance.icon, .symbol("star.fill"))
        XCTAssertEqual(files.discarded, files.staged)
    }

    /// Cancel drops the photos staged in the sheet, never the editor's own.
    func testCancelDropsOnlyThePhotosStagedInTheSheet() async {
        let editorPhoto = URL(fileURLWithPath: "/staging/editor.jpg")
        let sut = makeSUT(draft: StackProjectIconDraft(stagedPhoto: editorPhoto))
        await sut.usePhoto(Data([1]))

        sut.cancel()

        XCTAssertEqual(files.discarded, files.staged)
        XCTAssertFalse(files.discarded.contains(editorPhoto))
    }

    // MARK: - Analytics

    func testTabChangesAreTracked() {
        let sut = makeSUT()

        sut.selectTab(.symbol)
        sut.selectTab(.app)
        sut.selectTab(.photo)

        XCTAssertEqual(analytics.trackedEvents, [
            .buttonTap(.projectIconTab, on: .projectIconPicker, parameters: ["tab": .string("app")]),
            .buttonTap(.projectIconTab, on: .projectIconPicker, parameters: ["tab": .string("photo")])
        ], "the tab already shown sends nothing")
        XCTAssertEqual(sut.uiState.tab, .photo)
    }

    func testTheAppOptionsAreTheProjectAppsWithAnIcon() {
        let options = StackProjectIconAppOption.options(
            for: [StackProjectFixtures.azureItem, StackProjectFixtures.androidItem, StackProjectFixtures.iosItem, StackProjectFixtures.firebaseItem],
            inventory: StackProjectFixtures.inventory()
        )

        XCTAssertEqual(options.map(\.item), [StackProjectFixtures.iosItem], "no repository, no Firebase project, no app without an icon")
        XCTAssertEqual(options.first?.title, "Contoso")
        XCTAssertEqual(options.first?.subtitle, "Contoso Apple")
    }
}
