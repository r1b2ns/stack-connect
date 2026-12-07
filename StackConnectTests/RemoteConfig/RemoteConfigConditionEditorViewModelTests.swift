import XCTest
import APIProviderFirebase
@testable import StackConnect

/// The condition builder sheet (create and edit): validation, rules, the
/// project's apps and the save hand-off.
@MainActor
final class RemoteConfigConditionEditorViewModelTests: XCTestCase {

    private enum LoadError: Error { case offline }

    private var saved: [RemoteConfigCondition] = []
    private var saveResult = true
    private var apps: Result<[FirebaseAppModel], Error> = .success([])

    private let iosApp = FirebaseAppModel(id: "1:1:ios:a", displayName: "Stack Connect", appId: "1:1:ios:a", platform: .ios, bundleId: "zeroSixteen.stackconnect")
    private let androidApp = FirebaseAppModel(id: "1:1:android:b", displayName: "Stack Connect", appId: "1:1:android:b", platform: .android, packageName: "com.stack")

    override func setUp() async throws {
        try await super.setUp()
        saved = []
        saveResult = true
        apps = .success([iosApp, androidApp])
    }

    private func makeSUT(existingNames: Set<String> = ["iOS users"], editing: RemoteConfigCondition? = nil) -> RemoteConfigConditionEditorViewModel {
        RemoteConfigConditionEditorViewModel(
            existingNames: existingNames,
            editing: editing,
            fetchApps: { [unowned self] in try apps.get() },
            onSave: { [unowned self] condition in
                saved.append(condition)
                return saveResult
            }
        )
    }

    /// A name and one complete rule (`device.os == 'ios'`).
    private func makeValidSUT() -> RemoteConfigConditionEditorViewModel {
        let sut = makeSUT()
        sut.uiState.name = "Beta testers"
        sut.changeType(of: sut.uiState.rules[0].id, to: .platform)
        return sut
    }

    // MARK: - Defaults

    func testANewConditionIsPurpleWithOneEmptyRule() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.mode, .create)
        XCTAssertEqual(sut.uiState.tagColor, .purple)
        XCTAssertEqual(sut.uiState.rules.count, 1)
        XCTAssertFalse(sut.uiState.rules[0].isComplete)
        XCTAssertFalse(sut.uiState.canSave)
    }

    // MARK: - canSave

    func testCanSaveWithANameAndCompleteRules() {
        let sut = makeValidSUT()

        XCTAssertTrue(sut.uiState.canSave)
        XCTAssertEqual(sut.uiState.expression, "device.os == 'ios'")
    }

    func testCannotSaveWithAnEmptyName() {
        let sut = makeValidSUT()
        sut.uiState.name = "   "

        XCTAssertFalse(sut.uiState.canSave)
    }

    func testCannotSaveWithADuplicateName() {
        let sut = makeValidSUT()
        sut.uiState.name = " iOS users "

        XCTAssertTrue(sut.uiState.isDuplicateName)
        XCTAssertFalse(sut.uiState.canSave)
    }

    func testCannotSaveWithANameOverOneHundredCharacters() {
        let sut = makeValidSUT()
        sut.uiState.name = String(repeating: "a", count: 101)

        XCTAssertTrue(sut.uiState.isNameTooLong)
        XCTAssertFalse(sut.uiState.canSave)
    }

    func testCannotSaveWithoutRules() {
        let sut = makeValidSUT()
        sut.removeRule(id: sut.uiState.rules[0].id)

        XCTAssertTrue(sut.uiState.rules.isEmpty)
        XCTAssertNil(sut.uiState.expression)
        XCTAssertFalse(sut.uiState.canSave)
    }

    func testCannotSaveWithAnIncompleteRule() {
        let sut = makeValidSUT()
        sut.addRule()

        XCTAssertFalse(sut.uiState.canSave, "The added App rule has no app yet")

        sut.uiState.rules[1].value = "1:123:ios:abc"

        XCTAssertTrue(sut.uiState.canSave)
        XCTAssertEqual(sut.uiState.expression, "device.os == 'ios' && app.id == '1:123:ios:abc'")
    }

    func testChangingARuleTypeResetsIt() {
        let sut = makeValidSUT()
        let id = sut.uiState.rules[0].id

        sut.changeType(of: id, to: .country)

        XCTAssertEqual(sut.uiState.rules[0].id, id)
        XCTAssertEqual(sut.uiState.rules[0].type, .country)
        XCTAssertFalse(sut.uiState.canSave)
    }

    // MARK: - Description

    func testDescriptionIsOptionalAndBlankIsSentAsNil() async {
        let sut = makeValidSUT()
        sut.uiState.conditionDescription = " \n  "

        XCTAssertTrue(sut.uiState.canSave, "Description never blocks saving")
        _ = await sut.save()

        XCTAssertNil(saved.first?.description)
        XCTAssertEqual(saved.first?.tagColor, .purple)
    }

    func testDescriptionIsTrimmed() async {
        let sut = makeValidSUT()
        sut.uiState.conditionDescription = "  Testers  "

        _ = await sut.save()

        XCTAssertEqual(saved.first?.description, "Testers")
    }

    // MARK: - App picker

    func testLoadedAppsFeedTheAppPicker() async {
        let sut = makeSUT()
        sut.uiState.name = "Stack iOS"

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.apps, .loaded([iosApp, androidApp]))
        let rule = sut.uiState.rules[0]
        XCTAssertTrue(sut.uiState.usesAppPicker(rule))
        XCTAssertNil(sut.uiState.selectedApp(of: rule))
        XCTAssertFalse(sut.uiState.canSave)

        sut.selectApp(iosApp, for: rule.id)

        XCTAssertEqual(sut.uiState.selectedApp(of: sut.uiState.rules[0]), iosApp)
        XCTAssertTrue(sut.uiState.rules[0].isComplete)
        XCTAssertEqual(sut.uiState.expression, "app.id == '1:1:ios:a'")
        XCTAssertTrue(sut.uiState.canSave)
    }

    func testAFailedAppsLoadFallsBackToTypingTheAppId() async {
        apps = .failure(LoadError.offline)
        let sut = makeSUT()
        sut.uiState.name = "Stack iOS"

        await sut.loadApps()

        XCTAssertEqual(sut.uiState.apps, .failed)
        XCTAssertFalse(sut.uiState.usesAppPicker(sut.uiState.rules[0]), "The App rule shows a text field")
        sut.uiState.rules[0].value = "1:9:ios:z"
        XCTAssertEqual(sut.uiState.expression, "app.id == '1:9:ios:z'")
        XCTAssertTrue(sut.uiState.canSave)
    }

    func testAProjectWithoutAppsFallsBackToTypingTheAppId() async {
        apps = .success([])
        let sut = makeSUT()

        await sut.loadApps()

        XCTAssertFalse(sut.uiState.usesAppPicker(sut.uiState.rules[0]))
    }

    func testTheAppIdCanBeTypedEvenWithAppsLoaded() async {
        let sut = makeSUT()
        await sut.loadApps()
        let id = sut.uiState.rules[0].id

        sut.setManualAppId(true, for: id)

        XCTAssertFalse(sut.uiState.usesAppPicker(sut.uiState.rules[0]))
        sut.selectApp(androidApp, for: id)
        XCTAssertTrue(sut.uiState.usesAppPicker(sut.uiState.rules[0]), "Picking goes back to the picker")
        XCTAssertEqual(sut.uiState.expression, "app.id == '1:1:android:b'")
    }

    // MARK: - Manual expression

    func testManualModeStartsFromTheCompiledRules() {
        let sut = makeValidSUT()

        sut.setManualExpression(true)

        XCTAssertEqual(sut.uiState.manualExpression, "device.os == 'ios'")
        XCTAssertTrue(sut.uiState.canSave)

        sut.uiState.manualExpression = "  "
        XCTAssertFalse(sut.uiState.canSave)
    }

    // MARK: - Edit

    func testEditingPrefillsTheBuilderFromTheExpression() async {
        let condition = RemoteConfigCondition(name: "Stack iOS", expression: "app.id == '1:1:ios:a' && app.version.>=(['2.6.0'])",
                                              tagColor: .teal, description: "iOS 2.6+")
        let sut = makeSUT(existingNames: ["iOS users", "Stack iOS"], editing: condition)
        await sut.loadApps()

        XCTAssertEqual(sut.uiState.mode, .edit(originalName: "Stack iOS"))
        XCTAssertEqual(sut.uiState.name, "Stack iOS")
        XCTAssertEqual(sut.uiState.conditionDescription, "iOS 2.6+")
        XCTAssertEqual(sut.uiState.tagColor, .teal)
        XCTAssertFalse(sut.uiState.isManualExpression)
        XCTAssertEqual(sut.uiState.rules.map(\.type), [.app, .appVersion])
        XCTAssertEqual(sut.uiState.selectedApp(of: sut.uiState.rules[0]), iosApp, "The app is preselected")
        XCTAssertEqual(sut.uiState.expression, condition.expression)
    }

    func testEditingKeepsItsOwnNameValid() {
        let condition = RemoteConfigCondition(name: "Stack iOS", expression: "device.os == 'ios'")
        let sut = makeSUT(existingNames: ["iOS users", "Stack iOS"], editing: condition)

        XCTAssertFalse(sut.uiState.isDuplicateName)
        XCTAssertTrue(sut.uiState.canSave)

        sut.uiState.name = "iOS users"
        XCTAssertTrue(sut.uiState.isDuplicateName, "Another condition's name is still refused")
    }

    func testAnUnknownAppIdStaysAsIs() async {
        let condition = RemoteConfigCondition(name: "Other", expression: "app.id == '1:9:ios:zz'")
        let sut = makeSUT(editing: condition)
        await sut.loadApps()

        XCTAssertNil(sut.uiState.selectedApp(of: sut.uiState.rules[0]))
        XCTAssertEqual(sut.uiState.rules[0].value, "1:9:ios:zz")
        XCTAssertEqual(sut.uiState.expression, "app.id == '1:9:ios:zz'")
    }

    func testAnUnparseableExpressionOpensInManualMode() {
        let condition = RemoteConfigCondition(name: "Either", expression: "device.os == 'ios' || device.os == 'android'")
        let sut = makeSUT(editing: condition)

        XCTAssertTrue(sut.uiState.isManualExpression)
        XCTAssertTrue(sut.uiState.isUnparsedExpression)
        XCTAssertEqual(sut.uiState.manualExpression, condition.expression)
        XCTAssertTrue(sut.uiState.canSave)
    }

    func testAConditionWithoutColorStaysPurple() {
        let sut = makeSUT(editing: RemoteConfigCondition(name: "X", expression: "percent <= 5"))

        XCTAssertEqual(sut.uiState.tagColor, .purple)
    }

    // MARK: - Save

    func testSaveHandsTheConditionOver() async {
        let sut = makeValidSUT()
        sut.uiState.tagColor = .teal

        let success = await sut.save()

        XCTAssertTrue(success)
        XCTAssertEqual(saved, [RemoteConfigCondition(name: "Beta testers", expression: "device.os == 'ios'", tagColor: .teal)])
        XCTAssertFalse(sut.uiState.isSaving)
    }

    func testAFailedSaveReportsFailure() async {
        saveResult = false
        let sut = makeValidSUT()

        let success = await sut.save()

        XCTAssertFalse(success)
        XCTAssertEqual(saved.count, 1)
        XCTAssertFalse(sut.uiState.isSaving)
    }

    func testAnInvalidConditionIsNotHandedOver() async {
        let sut = makeSUT()

        let success = await sut.save()

        XCTAssertFalse(success)
        XCTAssertTrue(saved.isEmpty)
    }
}
