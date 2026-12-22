import XCTest
import APIProviderFirebase
@testable import StackConnect

/// Editing a project's flags and audiences keeps the document consistent.
final class GrowthFlagsDocumentTests: XCTestCase {

    private var document: GrowthFlagsDocument!

    override func setUp() {
        super.setUp()
        document = GrowthFixtures.document()
    }

    override func tearDown() {
        document = nil
        super.tearDown()
    }

    func testInitSortsAudiencesByOrderAndFlagsByKey() {
        XCTAssertEqual(document.audiences.map(\.name), ["ios", "beta"])
        XCTAssertEqual(document.flags.map(\.key), ["banner", "limit"])
    }

    func testRenamingAnAudienceFollowsIntoTheFlags() throws {
        var beta = try XCTUnwrap(document.audiences.last)
        let oldId = beta.id
        beta.name = "testers"

        document.updateAudience(id: oldId, with: beta)

        XCTAssertEqual(document.audiences.map(\.name), ["ios", "testers"])
        XCTAssertEqual(document.audiences[1].id, "acc.demo.testers")
        let banner = try XCTUnwrap(document.flag(key: "banner"))
        XCTAssertEqual(banner.variants.map(\.key), ["testers"])
        XCTAssertEqual(banner.rules, [FlagRule(audienceId: "acc.demo.testers", variantKey: "testers", rolloutFraction: nil)])
    }

    func testRenamingToATakenNameIsIgnored() throws {
        var beta = try XCTUnwrap(document.audiences.last)
        let id = beta.id
        beta.name = "ios"

        document.updateAudience(id: id, with: beta)

        XCTAssertEqual(document.audiences.map(\.name), ["ios", "beta"])
    }

    func testDeletingAnAudienceDropsItsValues() throws {
        let beta = try XCTUnwrap(document.audiences.last)

        document.deleteAudience(id: beta.id)

        XCTAssertEqual(document.audiences.map(\.name), ["ios"])
        XCTAssertEqual(document.audiences.map(\.evaluationOrder), [0])
        let banner = try XCTUnwrap(document.flag(key: "banner"))
        XCTAssertTrue(banner.variants.isEmpty)
        XCTAssertTrue(banner.rules.isEmpty)
    }

    func testMovingAudiencesReordersTheRules() throws {
        var banner = try XCTUnwrap(document.flag(key: "banner"))
        let ios = document.audiences[0]
        banner.variants.append(FlagVariant(key: "ios", name: nil, value: .bool(false)))
        banner.rules.append(FlagRule(audienceId: ios.id, variantKey: "ios", rolloutFraction: nil))
        document.upsertFlag(banner)
        XCTAssertEqual(document.flag(key: "banner")?.rules.map(\.variantKey), ["ios", "beta"], "Rules follow the evaluation order")

        document.moveAudiences(from: IndexSet(integer: 0), to: 2)

        XCTAssertEqual(document.audiences.map(\.name), ["beta", "ios"])
        XCTAssertEqual(document.audiences.map(\.evaluationOrder), [0, 1])
        XCTAssertEqual(document.flag(key: "banner")?.rules.map(\.variantKey), ["beta", "ios"])
    }

    func testDuplicateFindsAFreeName() throws {
        let ios = document.audiences[0]

        document.duplicateAudience(id: ios.id)
        document.duplicateAudience(id: ios.id)

        XCTAssertEqual(document.audiences.map(\.name), ["ios", "beta", "ios_copy", "ios_copy2"])
        XCTAssertEqual(document.audiences[2].summary, ios.summary)
    }

    func testAddingAnAudienceWithATakenNameIsIgnored() {
        var copy = document.audiences[0]
        copy.summary = "other"

        document.addAudience(copy)

        XCTAssertEqual(document.audiences.count, 2)
        XCTAssertEqual(document.audiences[0].summary, "device.os == 'ios'")
    }

    func testUpsertRenamesAFlag() throws {
        var limit = try XCTUnwrap(document.flag(key: "limit"))
        limit.key = "max_items"

        document.upsertFlag(limit, replacing: "limit")

        XCTAssertEqual(document.flags.map(\.key), ["banner", "max_items"])
        XCTAssertEqual(document.flag(key: "max_items")?.id, "acc.demo.max_items")
        XCTAssertEqual(document.flag(key: "max_items")?.parameterGroup, "Limits", "Group kept on rename")
    }

    func testDeleteFlag() {
        document.deleteFlag(key: "banner")

        XCTAssertEqual(document.flags.map(\.key), ["limit"])
    }

    func testFlagsTargetingAnAudience() {
        XCTAssertEqual(document.flags(targeting: document.audiences[1]).map(\.key), ["banner"])
        XCTAssertTrue(document.flags(targeting: document.audiences[0]).isEmpty)
    }
}

/// The template logic shared by the Remote Config screen and the adapter.
final class RemoteConfigTemplateServiceTests: XCTestCase {

    private let grouped = RemoteConfigParameter(defaultValue: RemoteConfigParameterValue(value: "1"), valueType: .number)
    private let topLevel = RemoteConfigParameter(defaultValue: RemoteConfigParameterValue(value: "a"), valueType: .string)

    private var template: RemoteConfigTemplate {
        RemoteConfigTemplate(
            conditions: [RemoteConfigCondition(name: "c")],
            parameters: ["top": topLevel],
            parameterGroups: ["G": RemoteConfigParameterGroup(description: "Group", parameters: ["inner": grouped])]
        )
    }

    func testEntriesFlattenTopLevelAndGroupedParameters() {
        let entries = RemoteConfigTemplateService.entries(of: template)

        XCTAssertEqual(entries.map(\.name), ["inner", "top"])
        XCTAssertEqual(entries.map(\.group), ["G", nil])
    }

    func testTemplateKeepsGroupMembersInTheirGroup() {
        var edited = grouped
        edited.description = "edited"

        let built = RemoteConfigTemplateService.template(
            entries: [.init(name: "inner", parameter: edited, group: "G"), .init(name: "top", parameter: topLevel, group: nil),
                      .init(name: "new", parameter: topLevel, group: nil)],
            conditions: [],
            groups: RemoteConfigTemplateService.groups(of: template)
        )

        XCTAssertEqual(Set(built.parameters?.keys ?? [:].keys), ["top", "new"])
        XCTAssertEqual(built.parameterGroups?["G"]?.parameters?["inner"]?.description, "edited")
        XCTAssertEqual(built.parameterGroups?["G"]?.description, "Group")
    }

    func testTemplateDropsADeletedGroupMemberAndKeepsTheGroup() {
        let built = RemoteConfigTemplateService.template(entries: [], conditions: [], groups: RemoteConfigTemplateService.groups(of: template))

        XCTAssertEqual(built.parameterGroups, ["G": RemoteConfigParameterGroup(description: "Group", parameters: [:])])
    }

    func testEntryTemplatePlacesEachEntryByItsGroup() {
        let built = RemoteConfigTemplateService.template(
            entries: [.init(name: "top", parameter: topLevel, group: nil)],
            conditions: [],
            groups: [GrowthParameterGroup(name: "G", description: "Group")]
        )

        XCTAssertEqual(built.parameters, ["top": topLevel])
        XCTAssertEqual(built.parameterGroups?["G"], RemoteConfigParameterGroup(description: "Group", parameters: [:]),
                       "A deleted member is gone; the group stays")
    }

    func testEtagFallsBackToWildcard() {
        XCTAssertEqual(RemoteConfigTemplateService.etag(from: ["ETag": "abc"]), "abc")
        XCTAssertEqual(RemoteConfigTemplateService.etag(from: ["etag": "def"]), "def")
        XCTAssertEqual(RemoteConfigTemplateService.etag(from: [:]), "*")
    }
}
