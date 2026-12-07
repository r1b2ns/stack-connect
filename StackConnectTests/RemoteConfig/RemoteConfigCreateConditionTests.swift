import XCTest
import APIProviderFirebase
@testable import StackConnect

/// "Create condition" publishes right away: `GET` the latest template and
/// its ETag, append the condition, `PUT` with `If-Match` that ETag. Requests
/// go through the real `APIProviderFirebase` with a scripted executor.
@MainActor
final class RemoteConfigCreateConditionTests: XCTestCase {

    private var executor: ScriptedFirebaseExecutor!
    private var previousProviders: (any FirebaseProviderMaking)!
    private var keychain: MockKeyStorable!
    private var analytics: MockAnalyticsTracker!

    private let condition = RemoteConfigCondition(
        name: "Beta testers",
        expression: "app.userProperty['beta'].exactlyMatches(['true'])",
        tagColor: .purple
    )

    /// The latest published template: two conditions, a top-level and a grouped parameter.
    private static let remoteTemplate = #"""
    {"conditions": [{"name": "iOS users", "expression": "device.os == 'ios'", "tagColor": "BLUE"},
                    {"name": "Android", "expression": "device.os == 'android'", "tagColor": "GREEN"}],
     "parameters": {"welcome_flag": {"defaultValue": {"value": "on"}, "conditionalValues": {"iOS users": {"value": "off"}, "Android": {"value": "a"}}}},
     "parameterGroups": {"Onboarding": {"description": "First run", "parameters": {"tour": {"defaultValue": {"value": "true"}, "conditionalValues": {"iOS users": {"value": "false"}}}}}},
     "version": {"versionNumber": "7"}}
    """#

    override func setUp() async throws {
        try await super.setUp()
        executor = ScriptedFirebaseExecutor { request in
            Self.answer(request)
        }
        executor.responseHeaders = ["ETag": "etag-7"]
        previousProviders = BackendEnvironment.firebaseProviders
        BackendEnvironment.firebaseProviders = ScriptedFirebaseProviderFactory(executor: executor)
        keychain = MockKeyStorable()
        analytics = MockAnalyticsTracker()
    }

    override func tearDown() async throws {
        BackendEnvironment.firebaseProviders = previousProviders
        previousProviders = nil
        executor = nil
        keychain = nil
        analytics = nil
        try await super.tearDown()
    }

    /// `GET` answers the template, `PUT` echoes what was sent (as Remote
    /// Config stores it), with a new version.
    private nonisolated static func answer(_ request: URLRequest) -> (status: Int, json: String) {
        if request.httpMethod == "PUT", let body = request.httpBody, let json = String(data: body, encoding: .utf8) {
            return (200, json)
        }
        return (200, remoteTemplate)
    }

    private var provider: APIProviderFirebase {
        APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor)
    }

    // MARK: - Service

    func testAppendConditionPublishesOnTopOfTheFetchedETag() async throws {
        let (saved, etag) = try await RemoteConfigTemplateService.appendCondition(condition, provider: provider, projectId: "demo")

        XCTAssertEqual(executor.requests.map(\.httpMethod), ["GET", "PUT"])
        let put = try XCTUnwrap(executor.requests.last)
        XCTAssertEqual(put.url?.path, "/v1/projects/demo/remoteConfig")
        XCTAssertEqual(put.value(forHTTPHeaderField: "If-Match"), "etag-7", "Template ETag concurrency")

        let body = try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(put.httpBody))
        XCTAssertEqual(body.conditions?.map(\.name), ["iOS users", "Android", "Beta testers"], "Appended last, existing ones kept in order")
        XCTAssertEqual(body.conditions?.last, condition)
        XCTAssertEqual(body.conditions?.last?.tagColor, .purple)
        XCTAssertEqual(body.parameters?["welcome_flag"]?.conditionalValues?["iOS users"]?.value, "off", "The rest of the template is sent back as read")
        XCTAssertEqual(body.parameterGroups?["Onboarding"]?.parameters?["tour"]?.defaultValue?.value, "true")
        let rawBody = try XCTUnwrap(String(data: try XCTUnwrap(put.httpBody), encoding: .utf8))
        XCTAssertTrue(rawBody.contains("\"PURPLE\""))

        XCTAssertEqual(saved.conditions?.count, 3)
        XCTAssertEqual(etag, "etag-7")
    }

    func testAppendConditionRefusesADuplicateNameWithoutPublishing() async {
        let duplicate = RemoteConfigCondition(name: "iOS users", expression: "device.os == 'ios'", tagColor: .purple)

        do {
            _ = try await RemoteConfigTemplateService.appendCondition(duplicate, provider: provider, projectId: "demo")
            XCTFail("A name already in the template is refused")
        } catch {
            XCTAssertEqual(error as? RemoteConfigTemplateService.AppendConditionError, .duplicateName)
        }
        XCTAssertEqual(executor.requests.map(\.httpMethod), ["GET"], "Nothing is published")
    }

    func testAppendConditionPropagatesAConflict() async {
        executor.handler = { request in
            if request.httpMethod == "PUT" {
                return (412, #"{"error": {"code": 412, "status": "FAILED_PRECONDITION"}}"#)
            }
            return (200, Self.remoteTemplate)
        }

        do {
            _ = try await RemoteConfigTemplateService.appendCondition(condition, provider: provider, projectId: "demo")
            XCTFail("Remote Config refuses a stale ETag")
        } catch {
            XCTAssertTrue(RemoteConfigTemplateService.isConflict(error))
        }
    }

    func testAppendConditionWithoutETagPublishesNothing() async {
        executor.responseHeaders = [:]

        do {
            _ = try await RemoteConfigTemplateService.appendCondition(condition, provider: provider, projectId: "demo")
            XCTFail("No ETag: If-Match * could overwrite a concurrent change")
        } catch {
            XCTAssertEqual(error as? RemoteConfigTemplateService.AppendConditionError, .missingETag)
        }
        XCTAssertEqual(executor.requests.map(\.httpMethod), ["GET"])
    }

    // MARK: - ViewModel

    private func makeViewModel() -> RemoteConfigViewModel {
        let account = AccountModel(id: FakeDataSeeder.AccountID.northwindFirebase, name: "Northwind Labs", providerType: .firebase)
        FakeDataSeeder.writeCredentials(into: keychain)
        let project = FirebaseProjectModel(id: "p", displayName: "Demo", projectId: "demo")
        return RemoteConfigViewModel(project: project, account: account, keychain: keychain, analytics: analytics, googleAuth: MockGoogleAuthService())
    }

    func testCreateConditionKeepsUnpublishedParameterEdits() async {
        let sut = makeViewModel()
        await sut.load()
        sut.addParameter("new_flag", parameter: RemoteConfigParameter(defaultValue: .init(value: "1")))
        executor.responseHeaders = ["ETag": "etag-8"]

        let success = await sut.createCondition(condition)

        XCTAssertTrue(success)
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["iOS users", "Android", "Beta testers"])
        XCTAssertEqual(sut.uiState.etag, "etag-8")
        XCTAssertTrue(sut.uiState.parameters.contains { $0.name == "new_flag" }, "The local edit survives")
        XCTAssertFalse(sut.uiState.isSaving)
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Condition created"))
        XCTAssertEqual(analytics.actions(of: .createRemoteConfigCondition), [
            .action(.createRemoteConfigCondition, on: .remoteConfigAddCondition, result: .success, parameters: [
                AnalyticsParameterKey.conditionCount: .int(3)
            ])
        ], "Counts only, never the name or the expression")
    }

    func testCreateConditionRefusesALocalDuplicateWithoutRequests() async {
        let sut = makeViewModel()
        await sut.load()
        let requestsBefore = executor.requests.count

        let success = await sut.createCondition(RemoteConfigCondition(name: "iOS users", expression: "percent <= 5"))

        XCTAssertFalse(success)
        XCTAssertEqual(executor.requests.count, requestsBefore)
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "A condition with this name already exists"))
    }

    func testCreateConditionConflictKeepsTheSheetOpenWithAMessage() async {
        let sut = makeViewModel()
        await sut.load()
        executor.handler = { request in
            if request.httpMethod == "PUT" {
                return (412, #"{"error": {"code": 412, "status": "FAILED_PRECONDITION"}}"#)
            }
            return (200, Self.remoteTemplate)
        }

        let success = await sut.createCondition(condition)

        XCTAssertFalse(success)
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["iOS users", "Android"])
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Remote Config changed meanwhile. Try again."))
        XCTAssertEqual(analytics.actions(of: .createRemoteConfigCondition).first?.parameters["result"], .string("failure"))
    }

    func testCreateConditionWithoutCredentialsFails() async {
        let account = AccountModel(name: "Firebase", providerType: .firebase)
        let project = FirebaseProjectModel(id: "p", displayName: "Demo", projectId: "demo")
        let sut = RemoteConfigViewModel(project: project, account: account, keychain: MockKeyStorable(), analytics: analytics)

        let success = await sut.createCondition(condition)

        XCTAssertFalse(success)
        XCTAssertTrue(executor.requests.isEmpty)
    }

    // MARK: - Replace (edit)

    private let edited = RemoteConfigCondition(name: "Apple users", expression: "device.os == 'ios' && app.version.>=(['2.0'])", tagColor: .teal, description: "Renamed")

    func testReplaceConditionKeepsPositionAndRenamesConditionalValues() async throws {
        let (saved, etag) = try await RemoteConfigTemplateService.replaceCondition(named: "iOS users", with: edited, provider: provider, projectId: "demo")

        XCTAssertEqual(executor.requests.map(\.httpMethod), ["GET", "PUT"])
        let put = try XCTUnwrap(executor.requests.last)
        XCTAssertEqual(put.value(forHTTPHeaderField: "If-Match"), "etag-7")
        let body = try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(put.httpBody))
        XCTAssertEqual(body.conditions?.map(\.name), ["Apple users", "Android"], "Same position")
        XCTAssertEqual(body.conditions?.first, edited)
        let welcome = try XCTUnwrap(body.parameters?["welcome_flag"]?.conditionalValues)
        XCTAssertEqual(welcome["Apple users"]?.value, "off", "Top-level parameter follows the rename")
        XCTAssertNil(welcome["iOS users"])
        XCTAssertEqual(welcome["Android"]?.value, "a", "Other conditions untouched")
        let tour = try XCTUnwrap(body.parameterGroups?["Onboarding"]?.parameters?["tour"]?.conditionalValues)
        XCTAssertEqual(tour["Apple users"]?.value, "false", "Grouped parameter follows the rename")
        XCTAssertNil(tour["iOS users"])
        XCTAssertEqual(body.parameterGroups?["Onboarding"]?.description, "First run")
        XCTAssertEqual(saved.conditions?.count, 2)
        XCTAssertEqual(etag, "etag-7")
    }

    func testReplaceConditionWithoutRenameKeepsConditionalValues() async throws {
        let sameName = RemoteConfigCondition(name: "iOS users", expression: "device.os != 'android'", tagColor: .blue)

        _ = try await RemoteConfigTemplateService.replaceCondition(named: "iOS users", with: sameName, provider: provider, projectId: "demo")

        let body = try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(executor.requests.last?.httpBody))
        XCTAssertEqual(body.conditions?.first?.expression, "device.os != 'android'")
        XCTAssertEqual(body.parameters?["welcome_flag"]?.conditionalValues?["iOS users"]?.value, "off")
    }

    func testReplaceConditionRefusesAConditionDeletedMeanwhile() async {
        do {
            _ = try await RemoteConfigTemplateService.replaceCondition(named: "Gone", with: edited, provider: provider, projectId: "demo")
            XCTFail("The edited condition must still exist")
        } catch {
            XCTAssertEqual(error as? RemoteConfigTemplateService.AppendConditionError, .conditionNotFound)
        }
        XCTAssertEqual(executor.requests.map(\.httpMethod), ["GET"])
    }

    func testReplaceConditionRefusesARenameToAnotherConditionsName() async {
        let clash = RemoteConfigCondition(name: "Android", expression: "device.os == 'ios'")

        do {
            _ = try await RemoteConfigTemplateService.replaceCondition(named: "iOS users", with: clash, provider: provider, projectId: "demo")
            XCTFail("Two conditions can't share a name")
        } catch {
            XCTAssertEqual(error as? RemoteConfigTemplateService.AppendConditionError, .duplicateName)
        }
        XCTAssertEqual(executor.requests.map(\.httpMethod), ["GET"])
    }

    func testSaveConditionEditRenamesLocalParametersKeepingEdits() async throws {
        let sut = makeViewModel()
        await sut.load()
        sut.addParameter("new_flag", parameter: RemoteConfigParameter(defaultValue: .init(value: "1"), conditionalValues: ["iOS users": .init(value: "2")]))
        executor.responseHeaders = ["ETag": "etag-8"]

        let success = await sut.saveConditionEdit(originalName: "iOS users", condition: edited)

        XCTAssertTrue(success)
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["Apple users", "Android"])
        XCTAssertEqual(sut.uiState.etag, "etag-8")
        let newFlag = try XCTUnwrap(sut.uiState.parameters.first { $0.name == "new_flag" })
        XCTAssertEqual(newFlag.parameter.conditionalValues?["Apple users"]?.value, "2", "The unpublished edit survives, renamed")
        XCTAssertNil(newFlag.parameter.conditionalValues?["iOS users"])
        let welcome = try XCTUnwrap(sut.uiState.parameters.first { $0.name == "welcome_flag" })
        XCTAssertEqual(welcome.parameter.conditionalValues?["Apple users"]?.value, "off")
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Condition saved"))
        XCTAssertEqual(analytics.actions(of: .updateRemoteConfigCondition), [
            .action(.updateRemoteConfigCondition, on: .remoteConfigEditCondition, result: .success, parameters: [
                AnalyticsParameterKey.conditionCount: .int(2)
            ])
        ])
    }

    func testSaveConditionEditConflictKeepsEverything() async {
        let sut = makeViewModel()
        await sut.load()
        executor.handler = { request in
            if request.httpMethod == "PUT" {
                return (409, #"{"error": {"code": 409, "status": "ABORTED"}}"#)
            }
            return (200, Self.remoteTemplate)
        }

        let success = await sut.saveConditionEdit(originalName: "iOS users", condition: edited)

        XCTAssertFalse(success)
        XCTAssertEqual(sut.uiState.conditions.map(\.name), ["iOS users", "Android"])
        XCTAssertEqual(sut.uiState.toastMessage?.text, String(localized: "Remote Config changed meanwhile. Try again."))
        XCTAssertFalse(sut.uiState.isSaving)
    }

    func testSaveConditionEditAllowsKeepingItsOwnName() async {
        let sut = makeViewModel()
        await sut.load()

        let success = await sut.saveConditionEdit(originalName: "iOS users", condition: RemoteConfigCondition(name: "iOS users", expression: "percent <= 5"))

        XCTAssertTrue(success)
    }

    func testSaveConditionEditRefusesAnotherLocalName() async {
        let sut = makeViewModel()
        await sut.load()
        let before = executor.requests.count

        let success = await sut.saveConditionEdit(originalName: "iOS users", condition: RemoteConfigCondition(name: "Android", expression: "percent <= 5"))

        XCTAssertFalse(success)
        XCTAssertEqual(executor.requests.count, before)
    }

    // MARK: - Project apps

    func testLoadProjectAppsListsTheProjectApps() async throws {
        executor.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/iosApps") {
                return (200, #"{"apps": [{"appId": "1:1:ios:a", "displayName": "Stack Connect", "bundleId": "zeroSixteen.stackconnect"}]}"#)
            }
            if url.contains("Apps") { return (200, "{}") }
            return (200, Self.remoteTemplate)
        }
        let sut = makeViewModel()

        let apps = try await sut.loadProjectApps()

        XCTAssertEqual(apps.map(\.appId), ["1:1:ios:a"])
        XCTAssertEqual(apps.first?.bundleId, "zeroSixteen.stackconnect")
    }

    func testLoadProjectAppsFailsWhenEveryPlatformFails() async {
        executor.handler = { _ in (500, #"{"error": {"code": 500, "status": "INTERNAL"}}"#) }
        let sut = makeViewModel()

        do {
            _ = try await sut.loadProjectApps()
            XCTFail("Nothing could be read")
        } catch {}
    }
}
