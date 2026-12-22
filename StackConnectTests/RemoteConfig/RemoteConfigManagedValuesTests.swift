import XCTest
import APIProviderFirebase
@testable import StackConnect

/// Values Firebase manages (rollout, personalization, experiment) and enum
/// values this version doesn't know survive every publish path, unchanged.
@MainActor
final class RemoteConfigManagedValuesTests: XCTestCase {

    /// Every managed kind, as a default and as a conditional value, top-level
    /// and grouped, next to a plain value the tests edit.
    private nonisolated static let templateJSON = #"""
    {"conditions": [{"name": "Beta", "expression": "percent <= 10", "tagColor": "MAGENTA"}, {"name": "Trail", "expression": "percent <= 20", "tagColor": "BLUE"}],
     "parameters": {
       "banner": {"defaultValue": {"value": "on"}, "valueType": "STRING", "description": "Banner",
                  "conditionalValues": {"Beta": {"rolloutValue": {"rolloutId": "rollout_1", "value": "new", "percent": 12.5}},
                                        "Trail": {"useInAppDefault": true}}},
       "layout": {"defaultValue": {"personalizationValue": {"personalizationId": "pers_1"}}, "valueType": "STRING"},
       "shape": {"defaultValue": {"value": "x"}, "valueType": "PROTO"}},
     "parameterGroups": {"Checkout": {"description": "Buying", "parameters": {
       "price": {"defaultValue": {"experimentValue": {"experimentId": "exp_1", "exposurePercent": 40, "variantValue": [
                    {"variantId": "0", "noChange": true}, {"variantId": "1", "value": "9"}, {"variantId": "2", "value": ""}]}},
                 "valueType": "NUMBER"}}}}}
    """#

    private var executor: ScriptedFirebaseExecutor!
    private var previousProviders: (any FirebaseProviderMaking)!
    private var keychain: MockKeyStorable!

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
        keychain = MockKeyStorable()
        FakeDataSeeder.writeCredentials(into: keychain)
    }

    override func tearDown() async throws {
        BackendEnvironment.firebaseProviders = previousProviders
        previousProviders = nil
        executor = nil
        keychain = nil
        try await super.tearDown()
    }

    private var provider: APIProviderFirebase {
        APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor)
    }

    /// Plain JSON, so nothing the models drop can go unnoticed.
    private func json(_ data: Data) throws -> NSMutableDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data, options: .mutableContainers) as? NSMutableDictionary)
    }

    private var expected: NSMutableDictionary {
        get throws { try json(Data(Self.templateJSON.utf8)) }
    }

    private var published: NSMutableDictionary {
        get throws { try json(try XCTUnwrap(executor.requests.last { $0.httpMethod == "PUT" }?.httpBody)) }
    }

    // MARK: - Models

    func testTemplateRoundTripKeepsManagedValuesAndUnknownEnums() throws {
        let template = try JSONDecoder().decode(RemoteConfigTemplate.self, from: Data(Self.templateJSON.utf8))

        XCTAssertEqual(template.parameters?["shape"]?.valueType, .unknown("PROTO"))
        XCTAssertEqual(template.conditions?.map(\.tagColor), [.unknown("MAGENTA"), .blue])
        XCTAssertEqual(try json(JSONEncoder().encode(template)), try expected)
    }

    func testVersionReadsRollbackSourceAndLegacy() throws {
        let version = try JSONDecoder().decode(RemoteConfigVersion.self, from: Data(#"""
        {"versionNumber": "48", "updateType": "ROLLBACK", "rollbackSource": "41", "isLegacy": true}
        """#.utf8))

        XCTAssertEqual(version.rollbackSource, "41")
        XCTAssertEqual(version.isLegacy, true)
        let plain = try JSONDecoder().decode(RemoteConfigVersion.self, from: Data(#"{"versionNumber": "47"}"#.utf8))
        XCTAssertNil(plain.rollbackSource)
        XCTAssertNil(plain.isLegacy)
    }

    // MARK: - Conditions

    func testPublishingAConditionKeepsManagedValues() async throws {
        _ = try await RemoteConfigTemplateService.appendCondition(RemoteConfigCondition(name: "New", expression: "percent <= 5"), provider: provider, projectId: "demo")

        let expected = try expected
        (expected["conditions"] as? NSMutableArray)?.add(["name": "New", "expression": "percent <= 5"])
        XCTAssertEqual(try published, expected)
    }

    func testRenamingAConditionMovesItsManagedValue() async throws {
        let renamed = RemoteConfigCondition(name: "Testers", expression: "percent <= 10", tagColor: .unknown("MAGENTA"))
        _ = try await RemoteConfigTemplateService.replaceCondition(named: "Beta", with: renamed, provider: provider, projectId: "demo")

        let body = try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(executor.requests.last?.httpBody))
        XCTAssertEqual(body.parameters?["banner"]?.conditionalValues?["Testers"],
                       RemoteConfigParameterValue(rolloutValue: .init(rolloutId: "rollout_1", value: "new", percent: 12.5)))
        XCTAssertEqual(body.conditions?.first?.tagColor?.rawValue, "MAGENTA")
    }

    // MARK: - Classic screen

    private func makeViewModel() -> RemoteConfigViewModel {
        let account = AccountModel(id: FakeDataSeeder.AccountID.northwindFirebase, name: "Northwind Labs", providerType: .firebase)
        return RemoteConfigViewModel(project: FirebaseProjectModel(id: "p", displayName: "Demo", projectId: "demo"), account: account,
                                     keychain: keychain, analytics: MockAnalyticsTracker(), googleAuth: MockGoogleAuthService())
    }

    /// Every parameter opened in the sheet, given a new description and saved.
    func testEditingAnotherFieldInTheSheetPublishesManagedValuesUnchanged() async throws {
        let sut = makeViewModel()
        await sut.load()
        let names = Set(sut.uiState.parameters.map(\.name))
        for item in sut.uiState.parameters {
            var form = RemoteConfigParameterForm(item: item, existingNames: names)
            form.description = "Edited"
            sut.updateParameter(item.name, renamedTo: form.trimmedName, parameter: form.parameter)
        }

        await sut.saveTemplate()

        let expected = try expected
        let parameters = try XCTUnwrap(expected["parameters"] as? NSMutableDictionary)
        for name in ["banner", "layout", "shape"] {
            (parameters[name] as? NSMutableDictionary)?["description"] = "Edited"
        }
        (expected.value(forKeyPath: "parameterGroups.Checkout.parameters.price") as? NSMutableDictionary)?["description"] = "Edited"
        XCTAssertEqual(try published, expected)
    }

    func testManagedValuesAreShownAsWhatTheyAre() async throws {
        let sut = makeViewModel()
        await sut.load()

        let layout = try XCTUnwrap(sut.uiState.parameters.first { $0.name == "layout" })
        XCTAssertEqual(layout.displayValue, FlagManagedValue.personalization(id: nil).title)
        let price = try XCTUnwrap(sut.uiState.parameters.first { $0.name == "price" })
        XCTAssertEqual(price.displayValue, FlagManagedValue.experiment(id: nil, variants: nil, exposurePercent: nil).title)
        let banner = try XCTUnwrap(sut.uiState.parameters.first { $0.name == "banner" })
        let form = RemoteConfigParameterForm(item: banner, existingNames: [])
        XCTAssertEqual(form.conditionalValues.map(\.field.managedValue), [.rollout(id: "rollout_1", value: "new", percent: 12.5), nil])
    }

    func testAManagedConditionalValueIsNotRemoved() async throws {
        let sut = makeViewModel()
        await sut.load()
        var form = RemoteConfigParameterForm(item: try XCTUnwrap(sut.uiState.parameters.first { $0.name == "banner" }), existingNames: [])

        form.removeConditionalValues(at: IndexSet(integersIn: 0..<2))

        XCTAssertEqual(form.conditionalValues.map(\.conditionName), ["Beta"], "The rollout stays, the in-app default goes")
    }

    // MARK: - Growth

    private let project = GrowthFixtures.project("demo")

    func testGrowthRoundTripKeepsManagedValues() throws {
        let template = try JSONDecoder().decode(RemoteConfigTemplate.self, from: Data(Self.templateJSON.utf8))
        let document = FirebaseGrowthMapper.document(template: template, etag: "e", project: project)

        XCTAssertEqual(try json(JSONEncoder().encode(FirebaseGrowthMapper.template(from: document))), try expected)
    }

    func testGrowthEditFormKeepsManagedValues() throws {
        let template = try JSONDecoder().decode(RemoteConfigTemplate.self, from: Data(Self.templateJSON.utf8))
        var document = FirebaseGrowthMapper.document(template: template, etag: "e", project: project)
        for key in ["banner", "layout", "price", "shape"] {
            let editor = GrowthFlagEditViewModel(flag: try XCTUnwrap(document.flag(key: key)), isNew: false, traits: .firebase,
                                                 audiences: document.audiences, takenKeys: [])
            editor.uiState.description = "Edited"
            document.upsertFlag(try XCTUnwrap(editor.makeFlag()), replacing: key)
        }
        // A condition rename rebuilds the variants too.
        var beta = document.audiences[0]
        beta.name = "Testers"
        document.updateAudience(id: document.audiences[0].id, with: beta)

        let rebuilt = FirebaseGrowthMapper.template(from: document)

        XCTAssertEqual(rebuilt.parameters?["banner"]?.conditionalValues?["Testers"], template.parameters?["banner"]?.conditionalValues?["Beta"])
        XCTAssertEqual(rebuilt.parameters?["banner"]?.conditionalValues?["Trail"], RemoteConfigParameterValue(useInAppDefault: true))
        XCTAssertEqual(rebuilt.parameters?["layout"]?.defaultValue, template.parameters?["layout"]?.defaultValue)
        XCTAssertEqual(rebuilt.parameters?["shape"]?.valueType, .unknown("PROTO"))
        let price = rebuilt.parameterGroups?["Checkout"]?.parameters?["price"]
        XCTAssertEqual(price?.defaultValue, template.parameterGroups?["Checkout"]?.parameters?["price"]?.defaultValue)
        XCTAssertEqual(price?.description, "Edited")
    }

    func testGrowthShowsManagedValuesAsWhatTheyAre() throws {
        let template = try JSONDecoder().decode(RemoteConfigTemplate.self, from: Data(Self.templateJSON.utf8))
        let document = FirebaseGrowthMapper.document(template: template, etag: "e", project: project)

        XCTAssertEqual(document.flag(key: "layout")?.displayValue, FlagManagedValue.personalization(id: nil).title)
        let banner = GrowthFlagDetailModel(flag: try XCTUnwrap(document.flag(key: "banner")), document: document)
        XCTAssertEqual(banner.rows.first?.value, FlagManagedValue.rollout(id: nil, value: nil, percent: nil).title)
        let editor = GrowthFlagEditViewModel(flag: banner.flag, isNew: false, traits: .firebase, audiences: document.audiences, takenKeys: [])
        editor.removeValues(at: IndexSet(integersIn: 0..<2))
        XCTAssertEqual(editor.uiState.values.map(\.audienceName), ["Beta"])
    }

    func testGrowthFlagCachedBeforeManagedValuesStillDecodes() throws {
        let cached = #"""
        {"origin": {"accountId": "acc", "provider": "firebase", "externalId": "demo.banner"}, "projectId": "acc.demo", "key": "banner",
         "valueType": "string", "defaultValue": {"string": {"_0": "on"}}, "variants": [{"key": "Beta", "value": {"string": {"_0": "off"}}}, {"key": "Trail"}],
         "rules": [{"audienceId": "acc.demo.Beta", "variantKey": "Beta"}], "isEnabled": true, "kind": "flag",
         "details": {"firebase": {"usesInAppDefault": false, "templateVersion": "7"}}}
        """#

        let flag = try JSONDecoder().decode(GrowthFlag.self, from: Data(cached.utf8))

        XCTAssertNil(flag.managedDefaultValue)
        XCTAssertEqual(flag.variants, [FlagVariant(key: "Beta", name: nil, value: .string("off")), FlagVariant(key: "Trail", name: nil, value: nil)])
    }

    func testGrowthFlagWithManagedValuesSurvivesTheCache() throws {
        let template = try JSONDecoder().decode(RemoteConfigTemplate.self, from: Data(Self.templateJSON.utf8))
        let flags = FirebaseGrowthMapper.document(template: template, etag: "e", project: project).flags

        XCTAssertEqual(try JSONDecoder().decode([GrowthFlag].self, from: JSONEncoder().encode(flags)), flags)
    }
}
