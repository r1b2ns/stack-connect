import XCTest
import APIProviderFirebase
import StackProtocols
@testable import StackConnect

/// A Growth publish must never overwrite a colleague's change (no
/// `If-Match: *`, a specific conflict message) and must write the template
/// back as read: no `valueType` stays none, no default stays none.
@MainActor
final class GrowthPublishSafetyTests: XCTestCase {

    private typealias F = GrowthFixtures

    private var executor: ScriptedFirebaseExecutor!
    private var flags: (any GrowthFlagsAdapting)!

    override func setUp() async throws {
        try await super.setUp()
        executor = ScriptedFirebaseExecutor()
        let api = APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor)
        flags = FirebaseGrowthAdapter(api: api, accountId: "acc").flags
    }

    override func tearDown() async throws {
        flags = nil
        executor = nil
        try await super.tearDown()
    }

    /// A parameter with neither `valueType` nor default value.
    private let bareTemplate = #"""
    {"parameters": {"bare": {"conditionalValues": {"Beta": {"value": "x"}}}},
     "conditions": [{"name": "Beta", "expression": "percent <= 10"}],
     "version": {"versionNumber": "9"}}
    """#

    // MARK: - ETag

    func testMissingETagIsNeverPublishedAsAWildcard() async throws {
        let template = bareTemplate
        executor.handler = { _ in (200, template) }
        executor.responseHeaders = [:]
        let document = try await flags.fetchDocument(for: F.project("alpha"))

        do {
            _ = try await flags.publish(document)
            XCTFail("No ETag: refresh first")
        } catch {
            XCTAssertEqual(error as? GrowthAdapterError, .missingRevision)
        }
        XCTAssertEqual(executor.requests.filter { $0.httpMethod == "PUT" }.count, 0, "Never PUT with If-Match: *")
    }

    func testTheRemoteConfigScreenKeepsItsWildcardFallback() {
        XCTAssertEqual(RemoteConfigTemplateService.etag(from: [:]), "*", "Legacy screen unchanged")
        XCTAssertNil(RemoteConfigTemplateService.revisionETag(from: [:]))
        XCTAssertEqual(RemoteConfigTemplateService.revisionETag(from: ["etag": "e-1"]), "e-1")
    }

    func testAConflictingPublishIsReportedAsAConflict() async throws {
        executor.handler = { _ in (412, #"{"error": {"code": 412, "status": "FAILED_PRECONDITION"}}"#) }

        do {
            _ = try await flags.publish(F.document())
            XCTFail("Remote Config refuses a stale ETag")
        } catch {
            XCTAssertEqual(error as? GrowthAdapterError, .conflict)
        }
    }

    func testConflictAndMissingRevisionShowSpecificMessages() async throws {
        let storage = MockPersistentStorable()
        let adapter = MockGrowthAdapter()
        let project = F.project()
        adapter.documents = [project.id: .success(F.document(project: project))]
        let sut = GrowthFlagsViewModel(
            project: project,
            account: F.account(),
            screen: .growthFlags,
            storage: storage,
            keychain: MockKeyStorable(),
            analytics: MockAnalyticsTracker(),
            googleAuth: MockGoogleAuthService(),
            adapterFactory: MockGrowthAdapterFactory(adapter: adapter)
        )
        await sut.load()
        sut.deleteFlag(key: "banner")

        adapter.publishResult = .failure(GrowthAdapterError.conflict)
        await sut.publish()
        XCTAssertEqual(sut.uiState.toastMessage?.text, GrowthAdapterError.conflict.publishMessage)
        XCTAssertTrue(sut.uiState.hasUnpublishedChanges)

        adapter.publishResult = .failure(GrowthAdapterError.missingRevision)
        await sut.publish()
        XCTAssertEqual(sut.uiState.toastMessage?.text, GrowthAdapterError.missingRevision.publishMessage)
        XCTAssertNotEqual(GrowthAdapterError.conflict.publishMessage, String(localized: "Failed to publish"))
    }

    // MARK: - Round trip

    /// Read a parameter without `valueType` nor default, edit it in the form
    /// without touching those, publish: they are written back as they were.
    func testAParameterWithoutValueTypeOrDefaultPublishesUnchanged() async throws {
        let template = bareTemplate
        executor.handler = { _ in (200, template) }
        executor.responseHeaders = ["ETag": "etag-9"]
        var document = try await flags.fetchDocument(for: F.project("alpha"))
        let read = try XCTUnwrap(document.flag(key: "bare"))
        XCTAssertNil(read.defaultValue)

        // The edit form, opened and saved with a new description only.
        let editor = GrowthFlagEditViewModel(flag: read, isNew: false, traits: .firebase, audiences: document.audiences, takenKeys: [])
        editor.uiState.description = "Edited"
        let edited = try XCTUnwrap(editor.makeFlag())
        XCTAssertNil(edited.defaultValue, "An empty default field never adds an empty-string default")
        document.upsertFlag(edited, replacing: "bare")

        _ = try await flags.publish(document)

        let put = try XCTUnwrap(executor.requests.first { $0.httpMethod == "PUT" })
        let body = try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(put.httpBody))
        let parameter = try XCTUnwrap(body.parameters?["bare"])
        XCTAssertNil(parameter.valueType, "No valueType stays none (not STRING)")
        XCTAssertNil(parameter.defaultValue, "No default stays none")
        XCTAssertEqual(parameter.conditionalValues?["Beta"]?.value, "x")
        XCTAssertEqual(parameter.description, "Edited")
    }

    func testAChangedTypeIsWrittenAsPicked() throws {
        let entry = RemoteConfigTemplateService.Entry(name: "bare", parameter: RemoteConfigParameter(defaultValue: RemoteConfigParameterValue(value: "1")), group: nil)
        let skeleton = GrowthFlagsDocument(project: F.project(), flags: [], audiences: [], revision: nil)
        var flag = FirebaseGrowthMapper.flag(entry, conditionOrder: [:], version: nil, in: skeleton)
        XCTAssertNil(FirebaseGrowthMapper.parameter(from: flag).valueType)

        flag.valueType = .number

        XCTAssertEqual(FirebaseGrowthMapper.parameter(from: flag).valueType, .number)
    }
}
