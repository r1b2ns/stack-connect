import XCTest
import APIProviderFirebase
@testable import StackConnect

/// The Remote Config screen knows what is left to publish by comparing its
/// edits with the template last read or published, and asks before losing it.
@MainActor
final class RemoteConfigUnpublishedChangesTests: XCTestCase {

    private nonisolated static let templateJSON = #"""
    {"conditions": [{"name": "A", "expression": "percent <= 1"}, {"name": "B", "expression": "percent <= 2", "tagColor": "BLUE"}, {"name": "C", "expression": "percent <= 3"}],
     "parameters": {"alpha": {"defaultValue": {"value": "1"}, "conditionalValues": {"A": {"value": "x"}}},
                    "beta": {"defaultValue": {"value": "2"}, "valueType": "STRING", "description": "Second"}},
     "parameterGroups": {"Maps": {"description": "Map settings", "parameters": {"zoom": {"defaultValue": {"value": "5"}, "valueType": "NUMBER"}}}},
     "version": {"versionNumber": "7"}}
    """#

    private var executor: ScriptedFirebaseExecutor!
    private var previousProviders: (any FirebaseProviderMaking)!
    private var analytics: MockAnalyticsTracker!
    private var sut: RemoteConfigViewModel!

    override func setUp() async throws {
        try await super.setUp()
        executor = ScriptedFirebaseExecutor()
        answer(get: Self.templateJSON)
        executor.responseHeaders = ["ETag": "etag-7"]
        previousProviders = BackendEnvironment.firebaseProviders
        BackendEnvironment.firebaseProviders = ScriptedFirebaseProviderFactory(executor: executor)
        analytics = MockAnalyticsTracker()
        let keychain = MockKeyStorable()
        FakeDataSeeder.writeCredentials(into: keychain)
        let account = AccountModel(id: FakeDataSeeder.AccountID.northwindFirebase, name: "Northwind Labs", providerType: .firebase)
        sut = RemoteConfigViewModel(project: FirebaseProjectModel(id: "p", displayName: "Demo", projectId: "demo"), account: account,
                                    keychain: keychain, analytics: analytics, googleAuth: MockGoogleAuthService())
        await sut.load()
    }

    override func tearDown() async throws {
        BackendEnvironment.firebaseProviders = previousProviders
        previousProviders = nil
        executor = nil
        analytics = nil
        sut = nil
        try await super.tearDown()
    }

    /// `GET` answers `json`; `PUT` echoes what was sent, or fails with `putStatus`.
    private func answer(get json: String, putStatus: Int = 200) {
        executor.handler = { request in
            guard request.httpMethod == "PUT" else { return (200, json) }
            guard putStatus == 200 else { return (putStatus, #"{"error": {"code": \#(putStatus), "status": "FAILED"}}"#) }
            return (200, String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        }
    }

    private var count: Int { sut.uiState.pendingChanges.count }

    private func parameter(_ name: String) throws -> RemoteConfigParameter {
        try XCTUnwrap(sut.uiState.parameters.first { $0.name == name }).parameter
    }

    private func setValue(_ value: String, of name: String) throws {
        var parameter = try parameter(name)
        parameter.defaultValue = RemoteConfigParameterValue(value: value)
        sut.updateParameter(name, renamedTo: name, parameter: parameter)
    }

    private func published() throws -> RemoteConfigTemplate {
        try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(executor.requests.last { $0.httpMethod == "PUT" }?.httpBody))
    }

    private func assertClean(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(sut.uiState.pendingChanges, RemoteConfigPendingChanges(), file: file, line: line)
        XCTAssertFalse(sut.uiState.canPublish, file: file, line: line)
        XCTAssertTrue(sut.requestLeave(), "Leaves without a question", file: file, line: line)
    }

    // MARK: - What counts

    func testNothingToPublishAfterLoading() {
        assertClean()
    }

    func testNothingCanBePublishedOrEditedBeforeTheTemplateIsRead() async {
        let fresh = RemoteConfigViewModel(project: FirebaseProjectModel(id: "p", displayName: "Demo", projectId: "demo"),
                                          account: AccountModel(name: "Firebase", providerType: .firebase), keychain: MockKeyStorable(), analytics: analytics)
        XCTAssertFalse(fresh.uiState.canEdit)
        await fresh.load()
        XCTAssertNotNil(fresh.uiState.error)
        XCTAssertFalse(fresh.uiState.canEdit)
        fresh.addParameter("x", parameter: RemoteConfigParameter())
        XCTAssertFalse(fresh.uiState.canPublish)
    }

    /// A 403 for lack of a role names the role and who has to get it.
    func testAccessDeniedHasAWayOut() async {
        executor.handler = { _ in (403, #"{"error": {"code": 403, "status": "PERMISSION_DENIED", "message": "The caller does not have permission"}}"#) }
        await sut.load()
        guard case .accessDenied(let request)? = sut.uiState.failure?.reason else { return XCTFail("Access denied") }
        XCTAssertEqual(request.feature, .remoteConfig)
        XCTAssertEqual(request.member, FakeFirebaseCatalog.northwindClientEmail)
        XCTAssertEqual(sut.uiState.error, request.screenMessage)

        answer(get: Self.templateJSON)
        await sut.load()
        XCTAssertNil(sut.uiState.failure)
    }

    func testEditsCountAndUndoingThemByHandClearsThem() throws {
        try setValue("9", of: "alpha")
        XCTAssertEqual(count, 1)
        XCTAssertEqual(sut.uiState.pendingChanges.editedParameters, ["alpha"])
        XCTAssertTrue(sut.uiState.canPublish)
        try setValue("7", of: "zoom")
        XCTAssertEqual(count, 2)
        XCTAssertEqual(sut.uiState.pendingChanges.editedParameters, ["alpha", "zoom"])

        try setValue("1", of: "alpha")
        try setValue("5", of: "zoom")

        assertClean()
    }

    func testMissingTypeIsStringAndMissingDescriptionIsEmpty() throws {
        var alpha = try parameter("alpha")
        alpha.valueType = .string
        alpha.description = ""
        sut.updateParameter("alpha", renamedTo: "alpha", parameter: alpha)
        assertClean()

        alpha.valueType = .json
        sut.updateParameter("alpha", renamedTo: "alpha", parameter: alpha)
        XCTAssertEqual(count, 1)
    }

    func testInAppDefaultIsNotAnEmptyValue() throws {
        try setValue("", of: "alpha")
        var alpha = try parameter("alpha")
        let empty = RemoteConfigParameterItem(id: "alpha", name: "alpha", parameter: alpha)
        alpha.defaultValue = RemoteConfigParameterValue(useInAppDefault: true)
        XCTAssertFalse(RemoteConfigDraft.isSame(empty, RemoteConfigParameterItem(id: "alpha", name: "alpha", parameter: alpha)))
    }

    func testAddingAndDeletingCount() throws {
        sut.addParameter("new", parameter: RemoteConfigParameter(defaultValue: .init(value: "1")))
        XCTAssertEqual(count, 1)
        XCTAssertEqual(sut.uiState.pendingChanges.editedParameters, ["new"])
        sut.deleteParameter("new")
        assertClean()

        let beta = try parameter("beta")
        sut.deleteParameter("beta")
        sut.deleteParameter("zoom")
        XCTAssertEqual(count, 2)
        XCTAssertTrue(sut.uiState.pendingChanges.editedParameters.isEmpty, "No row left for a badge")
        sut.addParameter("beta", parameter: beta)
        XCTAssertEqual(count, 1, "Created again as it was")
    }

    func testARenameIsOneChangeAndRenamingBackClearsIt() throws {
        sut.updateParameter("zoom", renamedTo: "max_zoom", parameter: try parameter("zoom"))
        XCTAssertEqual(count, 1)
        XCTAssertEqual(sut.uiState.pendingChanges.editedParameters, ["max_zoom"])

        sut.updateParameter("max_zoom", renamedTo: "zoom", parameter: try parameter("max_zoom"))
        assertClean()
    }

    func testConditionsDeletedDuplicatedOrMovedCount() throws {
        sut.moveCondition(from: IndexSet(integer: 0), to: 3)
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["B", "C", "A"])
        XCTAssertEqual(count, 1, "One condition moved")
        sut.moveCondition(from: IndexSet(integer: 2), to: 0)
        assertClean()

        sut.duplicateCondition(sut.uiState.conditions[0])
        sut.duplicateCondition(sut.uiState.conditions[0])
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["A", "B", "C", "A_copy", "A_copy2"])
        XCTAssertEqual(count, 2)
        sut.deleteCondition(at: 4)
        sut.deleteCondition(at: 3)
        sut.deleteCondition(at: 1)
        XCTAssertEqual(count, 1)
        XCTAssertTrue(sut.uiState.canPublish)
    }

    // MARK: - Deleting a condition in use

    private func deleteCondition(_ name: String) throws {
        sut.deleteCondition(at: try XCTUnwrap(sut.uiState.conditions.firstIndex { $0.name == name }))
    }

    private nonisolated static let usedTwiceJSON = #"""
    {"conditions": [{"name": "A", "expression": "percent <= 1"}, {"name": "B", "expression": "percent <= 2"}],
     "parameters": {"alpha": {"defaultValue": {"value": "1"}, "conditionalValues": {"A": {"value": "x"}, "B": {"value": "y"}}},
                    "beta": {"defaultValue": {"value": "2"}}},
     "parameterGroups": {"Maps": {"parameters": {"zoom": {"defaultValue": {"value": "5"}, "conditionalValues": {"A": {"value": "6"}}}}}}}
    """#

    func testDeletingAConditionDropsItsValuesAsOneChange() async throws {
        answer(get: Self.usedTwiceJSON)
        await sut.load()

        try deleteCondition("A")

        XCTAssertEqual(try parameter("alpha").conditionalValues, ["B": RemoteConfigParameterValue(value: "y")])
        XCTAssertNil(try parameter("zoom").conditionalValues)
        XCTAssertEqual(count, 1)
        XCTAssertTrue(sut.uiState.pendingChanges.editedParameters.isEmpty)

        try setValue("9", of: "zoom")
        XCTAssertEqual(count, 2, "Another edit of the parameter counts")
        XCTAssertEqual(sut.uiState.pendingChanges.editedParameters, ["zoom"])

        await sut.saveTemplate()

        XCTAssertEqual(try published().conditions?.map(\.name), ["B"])
        XCTAssertEqual(try published().parameters?["alpha"]?.conditionalValues, ["B": RemoteConfigParameterValue(value: "y")])
        XCTAssertNil(try published().parameterGroups?["Maps"]?.parameters?["zoom"]?.conditionalValues)
        assertClean()
    }

    func testDiscardingADeletedConditionBringsItsValuesBack() async throws {
        try deleteCondition("A")
        XCTAssertFalse(sut.requestLeave())

        _ = await sut.confirmDiscard(try XCTUnwrap(sut.uiState.discardRequest))

        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["A", "B", "C"])
        XCTAssertEqual(try parameter("alpha").conditionalValues, ["A": RemoteConfigParameterValue(value: "x")])
        assertClean()
    }

    /// The template read back still has the condition, and someone else's edit
    /// of the parameter that uses it: only the deletion is the user's.
    func testADeletedConditionStaysDeletedWhenAnotherIsPublished() async throws {
        try deleteCondition("A")
        answer(get: Self.templateJSON.replacingOccurrences(of: #""alpha": {"defaultValue": {"value": "1"}"#, with: #""alpha": {"defaultValue": {"value": "theirs"}"#))

        let created = await sut.createCondition(RemoteConfigCondition(name: "D", expression: "percent <= 4"))

        XCTAssertTrue(created)
        XCTAssertEqual(try published().parameters?["alpha"]?.conditionalValues?["A"]?.value, "x", "The deletion isn't published along")
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["B", "C", "D"])
        XCTAssertEqual(try parameter("alpha").defaultValue?.value, "theirs")
        XCTAssertNil(try parameter("alpha").conditionalValues)
        XCTAssertEqual(count, 1)
        XCTAssertTrue(sut.uiState.pendingChanges.editedParameters.isEmpty)
    }

    func testAConditionDeletedDuringAPublishStaysPending() async throws {
        try setValue("9", of: "beta")
        let sut = try XCTUnwrap(sut)
        executor.handler = { request in
            let delete = { MainActor.assumeIsolated { sut.deleteCondition(at: 0) } }
            if Thread.isMainThread { delete() } else { DispatchQueue.main.sync(execute: delete) }
            return (200, String(decoding: request.httpBody ?? Data(), as: UTF8.self))
        }

        await sut.saveTemplate()

        XCTAssertEqual(try published().parameters?["alpha"]?.conditionalValues?["A"]?.value, "x")
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["B", "C"])
        XCTAssertNil(try parameter("alpha").conditionalValues)
        XCTAssertEqual(count, 1)
        XCTAssertTrue(sut.uiState.pendingChanges.editedParameters.isEmpty)
    }

    /// Someone else deleted the condition a parameter the user edited uses.
    func testAnEditNeverSendsAValueForAConditionDeletedElsewhere() async throws {
        try setValue("9", of: "alpha")
        answer(get: #"""
        {"conditions": [{"name": "B", "expression": "percent <= 2"}], "parameters": {"alpha": {"defaultValue": {"value": "1"}}}}
        """#)
        await sut.load()

        XCTAssertNil(try parameter("alpha").conditionalValues)
        XCTAssertEqual(sut.uiState.pendingChanges, RemoteConfigPendingChanges(editedParameters: ["alpha"], count: 1))

        // From a form opened before the condition was gone.
        var stale = try parameter("alpha")
        stale.conditionalValues = ["A": RemoteConfigParameterValue(value: "x")]
        sut.updateParameter("alpha", renamedTo: "alpha", parameter: stale)
        await sut.saveTemplate()

        XCTAssertEqual(try published().parameters?["alpha"], RemoteConfigParameter(defaultValue: .init(value: "9")))
        assertClean()
    }

    // MARK: - Conditions published at once

    func testAPublishedConditionNeitherCountsNorClearsPendingChanges() async throws {
        let created = await sut.createCondition(RemoteConfigCondition(name: "D", expression: "percent <= 4"))
        XCTAssertTrue(created)
        assertClean()

        answer(get: String(decoding: try XCTUnwrap(executor.requests.last?.httpBody), as: UTF8.self))
        try setValue("9", of: "alpha")
        sut.deleteParameter("zoom")
        sut.moveCondition(from: IndexSet(integer: 0), to: 2)
        sut.deleteCondition(at: 2)
        sut.duplicateCondition(sut.uiState.conditions[0])
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["B", "A", "D", "B_copy"])
        XCTAssertEqual(count, 5)

        let edited = await sut.saveConditionEdit(originalName: "A", condition: RemoteConfigCondition(name: "A1", expression: "percent <= 9"))

        XCTAssertTrue(edited)
        XCTAssertEqual(try published().conditions?.map(\.name), ["A1", "B", "C", "D"], "The pending ones aren't published along")
        XCTAssertEqual(try published().parameters?["alpha"]?.defaultValue?.value, "1")
        XCTAssertEqual(count, 5)
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["B", "A1", "D", "B_copy"])
        XCTAssertEqual(try parameter("alpha").conditionalValues?["A1"]?.value, "x")
        XCTAssertEqual(try parameter("alpha").defaultValue?.value, "9")
    }

    func testSomeoneElsesChangesBroughtByAConditionAreNotPending() async throws {
        try setValue("9", of: "alpha")
        // Meanwhile: beta changed, zoom deleted, gamma added.
        answer(get: #"""
        {"conditions": [{"name": "A", "expression": "percent <= 1"}, {"name": "B", "expression": "percent <= 2", "tagColor": "BLUE"}, {"name": "C", "expression": "percent <= 3"}],
         "parameters": {"alpha": {"defaultValue": {"value": "1"}, "conditionalValues": {"A": {"value": "x"}}}, "beta": {"defaultValue": {"value": "theirs"}}, "gamma": {"defaultValue": {"value": "3"}}}}
        """#)

        _ = await sut.createCondition(RemoteConfigCondition(name: "D", expression: "percent <= 4"))

        XCTAssertEqual(sut.uiState.pendingChanges.editedParameters, ["alpha"])
        XCTAssertEqual(count, 1)
        XCTAssertEqual(sut.uiState.parameters.map(\.name), ["alpha", "beta", "gamma"])
        XCTAssertEqual(try parameter("beta").defaultValue?.value, "theirs")
    }

    func testEditingAnUnpublishedCopyPublishesItAsNew() async throws {
        sut.duplicateCondition(sut.uiState.conditions[0])

        let saved = await sut.saveConditionEdit(originalName: "A_copy", condition: RemoteConfigCondition(name: "Testers", expression: "percent <= 9"))

        XCTAssertTrue(saved)
        XCTAssertEqual(try published().conditions?.map(\.name), ["A", "B", "C", "Testers"])
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["A", "B", "C", "Testers"])
        assertClean()
    }

    // MARK: - Publish

    func testPublishingClearsTheChanges() async throws {
        try setValue("9", of: "alpha")
        sut.deleteParameter("zoom")
        executor.responseHeaders = ["ETag": "etag-8"]

        await sut.saveTemplate()

        assertClean()
        XCTAssertEqual(sut.uiState.etag, "etag-8")
        XCTAssertEqual(try published().parameters?["alpha"]?.defaultValue?.value, "9")
        XCTAssertFalse(sut.uiState.isSaving)
    }

    func testAFailedPublishKeepsEverything() async throws {
        try setValue("9", of: "alpha")
        answer(get: Self.templateJSON, putStatus: 500)

        await sut.saveTemplate()

        XCTAssertEqual(count, 1)
        XCTAssertTrue(sut.uiState.canPublish)
        XCTAssertEqual(try parameter("alpha").defaultValue?.value, "9")
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Failed to publish"))
    }

    func testAConflictSaysSoAndKeepsTheEdits() async throws {
        for status in [409, 412] {
            try setValue("9", of: "alpha")
            answer(get: Self.templateJSON, putStatus: status)

            await sut.saveTemplate()

            XCTAssertEqual(sut.uiState.toastMessage?.text, RemoteConfigCopy.publishConflict)
            XCTAssertNotEqual(RemoteConfigCopy.publishConflict, String(localized: "Failed to publish"))
            XCTAssertEqual(count, 1)
            XCTAssertTrue(sut.uiState.canPublish)
            XCTAssertEqual(try parameter("alpha").defaultValue?.value, "9")
        }
    }

    func testPublishingWithoutChangesSendsNothing() async {
        let requests = executor.requests.count
        await sut.saveTemplate()
        XCTAssertEqual(executor.requests.count, requests)
    }

    // MARK: - Discard

    func testRefreshAsksOnlyWithPendingChanges() async throws {
        let requests = executor.requests.count
        await sut.refresh()
        XCTAssertEqual(executor.requests.count, requests + 1)
        XCTAssertNil(sut.uiState.discardRequest)

        try setValue("9", of: "alpha")
        sut.deleteParameter("beta")
        await sut.refresh()

        XCTAssertEqual(sut.uiState.discardRequest, RemoteConfigDiscardRequest(action: .refresh, changeCount: 2))
        sut.keepEditing()
        XCTAssertNil(sut.uiState.discardRequest)
        XCTAssertEqual(executor.requests.count, requests + 1, "Keep Editing makes no request")
        XCTAssertEqual(count, 2)
        XCTAssertEqual(analytics.taps(of: .keepEditing), [.buttonTap(.keepEditing, on: .remoteConfig)])
    }

    func testDiscardThenRefreshes() async throws {
        try setValue("9", of: "alpha")
        await sut.refresh()
        let request = try XCTUnwrap(sut.uiState.discardRequest)
        let requests = executor.requests.count

        let leaves = await sut.confirmDiscard(request)

        XCTAssertFalse(leaves)
        XCTAssertEqual(executor.requests.count, requests + 1)
        XCTAssertEqual(try parameter("alpha").defaultValue?.value, "1")
        assertClean()
        XCTAssertEqual(analytics.taps(of: .discard), [.buttonTap(.discard, on: .remoteConfig)])
    }

    func testLeavingAsksAndDiscardLeaves() async throws {
        try setValue("9", of: "alpha")
        let requests = executor.requests.count

        XCTAssertFalse(sut.requestLeave())
        let request = try XCTUnwrap(sut.uiState.discardRequest)
        XCTAssertEqual(request, RemoteConfigDiscardRequest(action: .leave, changeCount: 1))
        sut.keepEditing()
        XCTAssertEqual(count, 1)

        XCTAssertFalse(sut.requestLeave())
        let leaves = await sut.confirmDiscard(request)
        XCTAssertTrue(leaves)
        XCTAssertEqual(executor.requests.count, requests, "Leaving reads nothing")
        assertClean()
    }

    /// `.task` runs again when Conditions is popped: it must not reload.
    func testComingBackFromConditionsKeepsTheEdits() async throws {
        sut.deleteCondition(at: 0)
        let requests = executor.requests.count

        await sut.loadIfNeeded()

        XCTAssertEqual(executor.requests.count, requests)
        XCTAssertEqual(count, 1)
    }

    // MARK: - Privacy and speed

    func testAnalyticsCarryNoNamesValuesOrProject() async throws {
        try setValue("secret-value", of: "alpha")
        await sut.refresh()
        sut.keepEditing()
        await sut.saveTemplate()

        let events = String(describing: analytics.trackedEvents)
        for text in ["alpha", "secret-value", "demo", "percent"] {
            XCTAssertFalse(events.contains(text), text)
        }
    }

    func testThreeThousandParametersCompareQuickly() {
        let items = (0..<3_000).map { index in
            RemoteConfigParameterItem(id: "p\(index)", name: "p\(index)", parameter: RemoteConfigParameter(defaultValue: .init(value: "\(index)")), publishedName: "p\(index)")
        }
        let conditions = (0..<2_000).map { RemoteConfigCondition(name: "c\($0)", expression: "percent <= 1") }
        let base = RemoteConfigDraft(parameters: items, conditions: conditions)
        let draft = RemoteConfigDraft(parameters: Array(items.dropFirst()), conditions: conditions.reversed())
        let start = Date()

        let changes = draft.pendingChanges(since: base)

        XCTAssertEqual(changes.count, 1 + 1_999)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }
}
