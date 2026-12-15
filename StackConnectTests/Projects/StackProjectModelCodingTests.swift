import XCTest
@testable import StackConnect

/// `StackProject` / `StackProjectItem` coding: the stable `type`
/// discriminator, round trips and kinds written by a newer version.
final class StackProjectModelCodingTests: XCTestCase {

    private func json(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testEveryKnownKindEncodesAFlatObjectWithItsType() throws {
        XCTAssertEqual(try json(StackProjectFixtures.iosItem) as NSDictionary,
                       ["type": "appStoreApp", "accountId": "asc", "appId": "1001"])
        XCTAssertEqual(try json(StackProjectFixtures.androidItem) as NSDictionary,
                       ["type": "googlePlayApp", "accountId": "play", "packageName": "com.contoso.android"])
        XCTAssertEqual(try json(StackProjectFixtures.firebaseItem) as NSDictionary,
                       ["type": "firebaseProject", "accountId": "fb", "projectId": "contoso-prod"])
        XCTAssertEqual(try json(StackProjectFixtures.azureItem) as NSDictionary,
                       ["type": "repository", "accountId": "az", "host": "azureDevOps", "path": "contoso/Mobile/contoso-ios"])
    }

    func testProjectRoundTrips() throws {
        let project = StackProject(name: "Contoso",
                                   items: [StackProjectFixtures.iosItem, StackProjectFixtures.androidItem,
                                           StackProjectFixtures.firebaseItem, StackProjectFixtures.azureItem],
                                   createdAt: Date(timeIntervalSince1970: 1_000), sortIndex: 3)

        let decoded = try JSONDecoder().decode(StackProject.self, from: JSONEncoder().encode(project))

        XCTAssertEqual(decoded, project)
        XCTAssertEqual(project.storageId, "stackproject.\(project.id.uuidString)")
    }

    /// Projects saved before favorites existed have no `favoriteItems`.
    func testAProjectWithoutFavoritesDecodes() throws {
        let raw = #"{"id":"5C0FFEE0-0000-4000-8000-000000000002","name":"Old","createdAt":0,"sortIndex":2,"items":[{"type":"appStoreApp","accountId":"asc","appId":"1001"}]}"#

        let project = try JSONDecoder().decode(StackProject.self, from: Data(raw.utf8))

        XCTAssertEqual(project.name, "Old")
        XCTAssertEqual(project.sortIndex, 2)
        XCTAssertEqual(project.items, [StackProjectFixtures.iosItem])
        XCTAssertEqual(project.favoriteItems, [])
    }

    func testFavoritesRoundTrip() throws {
        let project = StackProject(name: "Contoso", items: [StackProjectFixtures.iosItem, StackProjectFixtures.azureItem],
                                   createdAt: Date(timeIntervalSince1970: 1_000), favoriteItems: [StackProjectFixtures.azureItem])

        let encoded = try json(project)
        let decoded = try JSONDecoder().decode(StackProject.self, from: JSONEncoder().encode(project))

        XCTAssertEqual((encoded["favoriteItems"] as? [[String: Any]])?.first?["type"] as? String, "repository")
        XCTAssertEqual(decoded, project)
        XCTAssertTrue(decoded.isFavorite(StackProjectFixtures.azureItem))
        XCTAssertFalse(decoded.isFavorite(StackProjectFixtures.iosItem))
    }

    func testAnUnknownKindIsKeptAndWrittenBackUnchanged() throws {
        let raw = #"{"id":"5C0FFEE0-0000-4000-8000-000000000001","name":"P","createdAt":0,"sortIndex":0,"items":[{"type":"appStoreApp","accountId":"asc","appId":"1"},{"type":"vercelDeployment","accountId":"vc","deploymentId":"d1","extra":[1,true,null]}]}"#

        let project = try JSONDecoder().decode(StackProject.self, from: Data(raw.utf8))

        XCTAssertEqual(project.items.count, 2, "an unknown kind must not fail the whole project")
        XCTAssertEqual(project.knownItems, [.appStoreApp(accountId: "asc", appId: "1")])
        let unknown = try XCTUnwrap(project.items.last)
        XCTAssertTrue(unknown.isUnknown)
        XCTAssertNil(unknown.provider)
        XCTAssertEqual(unknown.accountId, "vc", "the cascade can still find its account")

        let reencoded = try JSONDecoder().decode(StackProject.self, from: JSONEncoder().encode(project))
        let item = try json(StackProjectJSONValue.decoded(from: {
            if case .unknown(let data) = reencoded.items[1] { return data }
            return Data()
        }()))
        XCTAssertEqual(item["type"] as? String, "vercelDeployment")
        XCTAssertEqual(item["deploymentId"] as? String, "d1")
    }

    func testAKnownKindMissingAFieldIsKeptAsUnknown() throws {
        let item = try JSONDecoder().decode(StackProjectItem.self, from: Data(#"{"type":"repository","accountId":"az","path":"a/b"}"#.utf8))

        XCTAssertTrue(item.isUnknown)
    }

    func testProvidersOfEachKind() {
        XCTAssertEqual(StackProjectFixtures.iosItem.provider, .apple)
        XCTAssertEqual(StackProjectFixtures.androidItem.provider, .googlePlay)
        XCTAssertEqual(StackProjectFixtures.firebaseItem.provider, .firebase)
        XCTAssertEqual(StackProjectFixtures.azureItem.provider, .azureDevOps)
        XCTAssertEqual(StackProjectFixtures.githubItem.provider, .github)
    }

    /// `LegacyProjectsCleanup` deletes rows by type name: the new model must
    /// never be stored under the removed feature's names.
    func testTheStoredTypeNameIsNotALegacyOne() {
        let name = String(describing: StackProject.self)
        XCTAssertNotEqual(name, "ProjectModel")
        XCTAssertNotEqual(name, "ProjectWidgetCacheEntry")
    }

    // MARK: - Groups

    /// Projects saved before groups existed have no `groupId`: ungrouped.
    func testAProjectWithoutAGroupIdDecodesUngrouped() throws {
        let raw = #"{"id":"5C0FFEE0-0000-4000-8000-000000000003","name":"Old","createdAt":0,"sortIndex":1,"items":[]}"#

        let project = try JSONDecoder().decode(StackProject.self, from: Data(raw.utf8))

        XCTAssertEqual(project.name, "Old")
        XCTAssertNil(project.groupId)
    }

    func testGroupIdRoundTrips() throws {
        let groupId = UUID()
        let project = StackProject(name: "Contoso", createdAt: Date(timeIntervalSince1970: 1_000), groupId: groupId)

        let encoded = try json(project)
        let decoded = try JSONDecoder().decode(StackProject.self, from: JSONEncoder().encode(project))

        XCTAssertEqual(encoded["groupId"] as? String, groupId.uuidString)
        XCTAssertEqual(decoded, project)
        XCTAssertEqual(decoded.groupId, groupId)
        XCTAssertNil(try json(StackProject(name: "Loose"))["groupId"], "no key for an ungrouped project")
    }

    func testGroupRoundTripsUnderItsStorageId() throws {
        let group = StackProjectGroup(name: "Clients", createdAt: Date(timeIntervalSince1970: 1_000), sortIndex: 2)

        let decoded = try JSONDecoder().decode(StackProjectGroup.self, from: JSONEncoder().encode(group))

        XCTAssertEqual(decoded, group)
        XCTAssertEqual(group.storageId, "stackprojectgroup.\(group.id.uuidString)")
    }
}
