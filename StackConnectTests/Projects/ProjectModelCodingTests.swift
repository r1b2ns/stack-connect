import XCTest
@testable import StackConnect

final class ProjectModelCodingTests: XCTestCase {

    private func roundTrip<T: Codable>(_ value: T) throws -> T {
        try JSONDecoder().decode(T.self, from: try JSONEncoder().encode(value))
    }

    private func json(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    // MARK: - LinkedItemRef

    func testEveryKnownCaseRoundTrips() throws {
        let refs: [LinkedItemRef] = [
            .appStoreApp(accountId: "a", appId: "123"),
            .googlePlayApp(accountId: "p", packageName: "com.acme.app"),
            .firebaseProject(accountId: "f", projectId: "acme-prod"),
            .firebaseApp(accountId: "f", projectId: "acme-prod", appId: "1:2:ios:3"),
            .repository(accountId: "g", host: .github, path: "acme/app"),
            .repository(accountId: "l", host: .gitlab, path: "group/subgroup/app"),
            .repository(accountId: "z", host: .azureDevOps, path: "org/project/repo")
        ]
        for ref in refs {
            XCTAssertEqual(try roundTrip(ref), ref)
        }
    }

    func testStoredShapeIsAFlatObjectWithAType() throws {
        let data = try JSONEncoder().encode(LinkedItemRef.googlePlayApp(accountId: "p", packageName: "com.acme"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: String])

        XCTAssertEqual(object, ["type": "googlePlayApp", "accountId": "p", "packageName": "com.acme"])
    }

    func testUnknownTypeDecodesAndReencodesUnchanged() throws {
        let original: [String: Any] = ["type": "bitbucketRepository", "accountId": "x", "slug": "acme/app", "extra": ["n": 1, "flag": true]]
        let data = try json(original)

        let ref = try JSONDecoder().decode(LinkedItemRef.self, from: data)
        guard case .unknown = ref else { return XCTFail("Expected .unknown, got \(ref)") }

        let reencoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ref)) as? NSDictionary
        XCTAssertEqual(reencoded, original as NSDictionary)
        XCTAssertNil(ref.accountId)
        XCTAssertNil(ref.service)
    }

    func testKnownTypeWithAnUnreadableFieldIsKeptAsUnknown() throws {
        // A newer code host this version doesn't know.
        let data = try json(["type": "repository", "accountId": "g", "host": "bitbucket", "path": "acme/app"])

        let ref = try JSONDecoder().decode(LinkedItemRef.self, from: data)

        guard case .unknown(let raw) = ref else { return XCTFail("Expected .unknown") }
        let object = try JSONSerialization.jsonObject(with: raw) as? [String: String]
        XCTAssertEqual(object?["host"], "bitbucket")
    }

    func testAccountAndServiceOfEachCase() {
        XCTAssertEqual(LinkedItemRef.appStoreApp(accountId: "a", appId: "1").service, .appStore)
        XCTAssertEqual(LinkedItemRef.googlePlayApp(accountId: "a", packageName: "p").service, .googlePlay)
        XCTAssertEqual(LinkedItemRef.firebaseApp(accountId: "a", projectId: "p", appId: "x").service, .firebase)
        XCTAssertEqual(LinkedItemRef.repository(accountId: "a", host: .gitlab, path: "g/n").service, .repository(.gitlab))
        XCTAssertEqual(LinkedItemRef.firebaseProject(accountId: "acc", projectId: "p").accountId, "acc")
    }

    // MARK: - ProjectModel

    func testProjectRoundTripsWithEveryField() throws {
        let link = ProjectLink(item: .appStoreApp(accountId: "a", appId: "1"), nickname: "Clínica Vida")
        let project = ProjectModel(
            name: "Stack",
            colorKey: .teal,
            icon: .linkedApp(linkId: link.id),
            links: [link],
            dashboard: [HomeWidgetConfiguration(kind: HomeWidgetKind.allCases[0], size: .compact)],
            sortIndex: 3,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        XCTAssertEqual(try roundTrip(project), project)
    }

    func testProjectFromANewerVersionStillDecodes() throws {
        let id = UUID()
        let data = try json([
            "id": id.uuidString,
            "name": "Future",
            "colorKey": "neonMagenta",
            "icon": ["emoji": ["value": "🚀"]],
            "links": [
                ["id": UUID().uuidString, "item": ["type": "appStoreApp", "accountId": "a", "appId": "1"]],
                ["id": UUID().uuidString, "item": ["type": "slackChannel", "accountId": "s", "channel": "C1"]]
            ],
            "sortIndex": 1,
            "createdAt": 0,
            "newField": true
        ])

        let project = try JSONDecoder().decode(ProjectModel.self, from: data)

        XCTAssertEqual(project.id, id)
        XCTAssertEqual(project.colorKey, .blue)
        XCTAssertEqual(project.icon, .initials)
        XCTAssertEqual(project.links.count, 2)
        XCTAssertEqual(project.visibleLinks.map(\.item), [.appStoreApp(accountId: "a", appId: "1")])
        XCTAssertEqual(project.linkedServices, [.appStore])
        XCTAssertTrue(project.dashboard.isEmpty)
    }

    func testInitials() {
        XCTAssertEqual(ProjectModel.initials(of: "Clínica Vida"), "CV")
        XCTAssertEqual(ProjectModel.initials(of: "stack"), "ST")
        XCTAssertEqual(ProjectModel.initials(of: "white-label app suite"), "WL")
        XCTAssertEqual(ProjectModel.initials(of: "   "), "")
    }

    func testLinkedServicesAreUniqueAndOrdered() {
        let project = ProjectModel(name: "P", links: [
            ProjectLink(item: .firebaseProject(accountId: "f", projectId: "x")),
            ProjectLink(item: .appStoreApp(accountId: "a", appId: "1")),
            ProjectLink(item: .appStoreApp(accountId: "a", appId: "2")),
            ProjectLink(item: .googlePlayApp(accountId: "p", packageName: "x"))
        ])

        XCTAssertEqual(project.linkedServices, [.appStore, .googlePlay, .firebase])
    }
}
