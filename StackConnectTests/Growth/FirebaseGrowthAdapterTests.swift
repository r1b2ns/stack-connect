import XCTest
import APIProviderFirebase
@testable import StackConnect

/// The Firebase adapter against a scripted Firebase API: the requests it
/// sends and what it normalizes.
final class FirebaseGrowthAdapterTests: XCTestCase {

    private var executor: ScriptedFirebaseExecutor!
    private var sut: FirebaseGrowthAdapter!

    override func setUp() {
        super.setUp()
        executor = ScriptedFirebaseExecutor()
        let api = APIProviderFirebase(authenticator: FakeFirebaseAuthenticator(), requestExecutor: executor)
        sut = FirebaseGrowthAdapter(api: api, accountId: "acc")
    }

    override func tearDown() {
        sut = nil
        executor = nil
        super.tearDown()
    }

    // MARK: - Projects

    func testProjectsFollowPagesAndCarryTheirApps() async throws {
        executor.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("/v1beta1/projects?") || url.hasSuffix("/v1beta1/projects") {
                if url.contains("pageToken=next") {
                    return (200, #"{"results": [{"projectId": "beta", "displayName": "Beta"}]}"#)
                }
                return (200, #"{"results": [{"projectId": "alpha", "displayName": "Alpha"}], "nextPageToken": "next"}"#)
            }
            if url.contains("/alpha/iosApps") {
                return (200, #"{"apps": [{"appId": "1:1:ios:a", "displayName": "Alpha iOS", "bundleId": "com.alpha"}]}"#)
            }
            if url.contains("/alpha/androidApps") {
                return (500, #"{"error": {"code": 500, "status": "INTERNAL"}}"#)
            }
            return (200, "{}")
        }

        let projects = try await sut.projects.fetchProjects()

        XCTAssertEqual(projects.map(\.id), ["acc.alpha", "acc.beta"])
        XCTAssertEqual(projects[0].apps.map(\.externalId), ["1:1:ios:a"], "One platform failing keeps the others")
        XCTAssertTrue(projects[1].apps.isEmpty)
    }

    func testAppsFailWhenTheApiIsDisabled() async {
        executor.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("Apps") {
                return (403, ScriptedFirebaseExecutor.serviceDisabledJSON)
            }
            return (200, #"{"results": [{"projectId": "alpha"}]}"#)
        }

        do {
            _ = try await sut.projects.fetchProjects()
            XCTFail("A disabled API fails every call: the error is raised")
        } catch {
            XCTAssertTrue(FirebaseGrowthErrors.failsEveryCall(error))
        }
    }

    // MARK: - Flags

    private let template = #"""
    {"conditions": [{"name": "Beta", "expression": "percent <= 10"}],
     "parameters": {"banner": {"defaultValue": {"value": "false"}, "conditionalValues": {"Beta": {"value": "true"}}, "valueType": "BOOLEAN"}},
     "version": {"versionNumber": "3"}}
    """#

    func testDocumentReadsTheTemplateAndItsEtag() async throws {
        let template = self.template
        executor.handler = { _ in (200, template) }
        executor.responseHeaders = ["ETag": "etag-3"]
        let flags = try XCTUnwrap(sut.flags)

        let document = try await flags.fetchDocument(for: GrowthFixtures.project("alpha"))

        XCTAssertEqual(executor.requests.first?.httpMethod, "GET")
        XCTAssertEqual(executor.requests.first?.url?.path, "/v1/projects/alpha/remoteConfig")
        XCTAssertEqual(document.revision?.token, "etag-3")
        XCTAssertEqual(document.flags.map(\.key), ["banner"])
        XCTAssertEqual(document.audiences.map(\.name), ["Beta"])
        XCTAssertEqual(flags.traits, .firebase)
    }

    func testPublishSendsTheTemplateOnTopOfTheRevisionToken() async throws {
        let template = self.template
        executor.handler = { _ in (200, template) }
        executor.responseHeaders = ["ETag": "etag-4"]
        let flags = try XCTUnwrap(sut.flags)
        var document = GrowthFixtures.document(project: GrowthFixtures.project("alpha"), revision: GrowthFixtures.revision("etag-3"))
        document.deleteFlag(key: "limit")

        let saved = try await flags.publish(document)

        let request = try XCTUnwrap(executor.requests.first)
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.value(forHTTPHeaderField: "If-Match"), "etag-3", "Template ETag concurrency")
        let body = try JSONDecoder().decode(RemoteConfigTemplate.self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(Set(body.parameters?.keys ?? [:].keys), ["banner"])
        XCTAssertEqual(body.conditions?.map(\.name), ["ios", "beta"])
        XCTAssertEqual(saved.revision?.token, "etag-4")
        XCTAssertEqual(saved.projectId, "acc.alpha")
    }

    func testPublishWithoutRevisionSendsNothing() async throws {
        let flags = try XCTUnwrap(sut.flags)

        do {
            _ = try await flags.publish(GrowthFixtures.document(revision: nil))
            XCTFail("A cached document can't be published")
        } catch {
            XCTAssertEqual(error as? GrowthAdapterError, .missingRevision)
        }
        XCTAssertTrue(executor.requests.isEmpty)
    }

    func testAConflictingPublishFails() async throws {
        executor.handler = { _ in (412, #"{"error": {"code": 412, "status": "FAILED_PRECONDITION"}}"#) }
        let flags = try XCTUnwrap(sut.flags)

        do {
            _ = try await flags.publish(GrowthFixtures.document())
            XCTFail("Remote Config refuses a stale ETag")
        } catch {
            XCTAssertEqual(error as? GrowthAdapterError, .conflict, "A 412 is a conflict, with its own message")
        }
    }

    // MARK: - Metrics

    func testMetricsWithoutAnalyticsPropertyFail() async throws {
        executor.handler = { _ in (200, "{}") }
        let metrics = try XCTUnwrap(sut.metrics)

        do {
            _ = try await metrics.fetchMetrics(for: GrowthFixtures.project("alpha"), days: 30)
            XCTFail("No property, no metrics")
        } catch {
            XCTAssertEqual(error as? GrowthAdapterError, .noMetricsSource)
        }
    }

    func testMetricsReadTheLinkedProperty() async throws {
        executor.handler = { request in
            if request.url?.path.hasSuffix("analyticsDetails") == true {
                return (200, #"{"analyticsProperty": {"id": "987", "displayName": "Alpha"}}"#)
            }
            return (200, #"{"rows": [{"dimensionValues": [{"value": "20261201"}], "metricValues": [{"value": "3"}, {"value": "4"}, {"value": "5"}]}]}"#)
        }
        let metrics = try XCTUnwrap(sut.metrics)

        let series = try await metrics.fetchMetrics(for: GrowthFixtures.project("alpha"), days: 30)

        XCTAssertEqual(executor.requests.last?.url?.path, "/v1beta/properties/987:runReport")
        XCTAssertEqual(series.map { $0.points.first?.value }, [3, 4, 5])
    }
}
