import XCTest
import APIProviderFirebase
@testable import StackConnect

/// The parameter sheet's edits reach the published template: in-app defaults,
/// renames and deletions, also inside a group.
@MainActor
final class RemoteConfigParameterEditingTests: XCTestCase {

    private nonisolated static let templateJSON = #"""
    {"conditions": [{"name": "Beta", "expression": "percent <= 10"}],
     "parameters": {"welcome": {"defaultValue": {"value": "Hello"}, "conditionalValues": {"Beta": {"useInAppDefault": true}}},
                    "bare": {"conditionalValues": {"Beta": {"value": "x"}}}},
     "parameterGroups": {"Maps": {"description": "Map settings", "parameters": {
        "zoom": {"defaultValue": {"value": "5"}, "valueType": "NUMBER"}, "tilt": {"defaultValue": {"value": "1"}, "valueType": "NUMBER"}}}}}
    """#

    private var executor: ScriptedFirebaseExecutor!
    private var previousProviders: (any FirebaseProviderMaking)!
    private var sut: RemoteConfigViewModel!

    override func setUp() async throws {
        try await super.setUp()
        executor = ScriptedFirebaseExecutor { request in
            if request.httpMethod == "PUT", let body = request.httpBody {
                return (200, String(decoding: body, as: UTF8.self))
            }
            return (200, Self.templateJSON)
        }
        executor.responseHeaders = ["ETag": "etag-1"]
        previousProviders = BackendEnvironment.firebaseProviders
        BackendEnvironment.firebaseProviders = ScriptedFirebaseProviderFactory(executor: executor)
        let keychain = MockKeyStorable()
        FakeDataSeeder.writeCredentials(into: keychain)
        let account = AccountModel(id: FakeDataSeeder.AccountID.northwindFirebase, name: "Northwind Labs", providerType: .firebase)
        sut = RemoteConfigViewModel(project: FirebaseProjectModel(id: "p", displayName: "Demo", projectId: "demo"), account: account,
                                    keychain: keychain, analytics: MockAnalyticsTracker(), googleAuth: MockGoogleAuthService())
        await sut.load()
    }

    override func tearDown() async throws {
        BackendEnvironment.firebaseProviders = previousProviders
        previousProviders = nil
        executor = nil
        sut = nil
        try await super.tearDown()
    }

    private func form(_ name: String) throws -> RemoteConfigParameterForm {
        let item = try XCTUnwrap(sut.uiState.parameters.first { $0.name == name })
        return RemoteConfigParameterForm(item: item, existingNames: Set(sut.uiState.parameters.map(\.name)))
    }

    @discardableResult
    private func save(_ form: RemoteConfigParameterForm, over name: String) -> Bool {
        sut.updateParameter(name, renamedTo: form.trimmedName, parameter: form.parameter)
    }

    private func publish() async throws -> RemoteConfigTemplate {
        await sut.saveTemplate()
        return try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(executor.requests.last { $0.httpMethod == "PUT" }?.httpBody))
    }

    // MARK: - Conditional in-app default

    func testAConditionalInAppDefaultStaysOne() async throws {
        var form = try form("welcome")
        XCTAssertEqual(form.conditionalValues.map(\.field.usesInAppDefault), [true], "Visible in the row")
        form.description = "Headline"
        save(form, over: "welcome")

        let welcome = try await publish().parameters?["welcome"]

        XCTAssertEqual(welcome?.conditionalValues?["Beta"], RemoteConfigParameterValue(useInAppDefault: true))
        XCTAssertEqual(welcome?.description, "Headline")
        XCTAssertNil(welcome?.valueType, "A missing type stays missing")
    }

    func testAConditionalInAppDefaultCanBecomeAValue() throws {
        var form = try form("welcome")
        form.conditionalValues[0].field.usesInAppDefault = false
        form.conditionalValues[0].field.text = "Hi"

        XCTAssertEqual(form.parameter.conditionalValues?["Beta"], RemoteConfigParameterValue(value: "Hi"))
    }

    func testSavingWithoutEditsKeepsTheParameterAsRead() throws {
        for item in sut.uiState.parameters {
            XCTAssertEqual(try form(item.name).parameter, item.parameter, "\(item.name): no default stays none, no type stays none")
        }
    }

    // MARK: - Rename

    func testRenamingAParameterPublishesTheNewName() async throws {
        var form = try form("welcome")
        form.name = " greeting "
        XCTAssertTrue(save(form, over: "welcome"))

        let template = try await publish()

        XCTAssertEqual(Set(template.parameters?.keys ?? [:].keys), ["bare", "greeting"])
        XCTAssertEqual(template.parameters?["greeting"]?.defaultValue?.value, "Hello")
    }

    func testRenamingAGroupedParameterKeepsItInItsGroup() async throws {
        var form = try form("zoom")
        form.name = "max_zoom"
        save(form, over: "zoom")

        let template = try await publish()

        XCTAssertEqual(Set(template.parameterGroups?["Maps"]?.parameters?.keys ?? [:].keys), ["max_zoom", "tilt"])
        XCTAssertEqual(template.parameterGroups?["Maps"]?.description, "Map settings")
        XCTAssertNil(template.parameters?["max_zoom"])
    }

    func testRenamingToATakenNameIsRefused() throws {
        var form = try form("zoom")
        form.name = "welcome"

        XCTAssertTrue(form.isNameTaken)
        XCTAssertFalse(form.isValid)
        XCTAssertFalse(save(form, over: "zoom"))
        XCTAssertEqual(sut.uiState.parameters.map(\.name), ["bare", "tilt", "welcome", "zoom"])
        XCTAssertEqual(sut.uiState.toastMessage?.text, RemoteConfigCopy.parameterNameTaken)
        form.name = "zoom"
        XCTAssertTrue(form.isValid, "Its own name is not taken")
    }

    // MARK: - Delete

    func testDeletingAGroupedParameterRemovesItFromTheTemplate() async throws {
        sut.deleteParameter("zoom")

        let template = try await publish()

        XCTAssertEqual(template.parameterGroups?["Maps"]?.parameters?.keys.sorted(), ["tilt"])
        XCTAssertEqual(sut.uiState.parameters.map(\.name), ["bare", "tilt", "welcome"])
    }
}
