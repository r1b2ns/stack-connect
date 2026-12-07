import XCTest
import APIProviderFirebase
@testable import StackConnect

/// Firebase API types ⇄ shared Growth models, both directions.
final class FirebaseGrowthMapperTests: XCTestCase {

    private typealias Mapper = FirebaseGrowthMapper

    private let project = GrowthFixtures.project("trailhead")

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try APIProviderFirebase.jsonDecoder.decode(T.self, from: Data(json.utf8))
    }

    /// Conditions in a non-alphabetical order, a grouped parameter, an in-app
    /// default, a value for a condition the template doesn't define.
    private let templateJSON = #"""
    {
      "conditions": [
        {"name": "Brazil", "expression": "device.country in ['BR']", "tagColor": "GREEN", "description": "BR users"},
        {"name": "Beta", "expression": "percent <= 10", "tagColor": "PURPLE"}
      ],
      "parameters": {
        "welcome": {
          "defaultValue": {"value": "Hello"},
          "conditionalValues": {"Beta": {"value": "Hi beta"}, "Brazil": {"value": "Olá"}, "Ghost": {"value": "boo"}},
          "description": "Headline",
          "valueType": "STRING"
        },
        "enabled": {"defaultValue": {"value": "true"}, "valueType": "BOOLEAN"},
        "ratio": {"defaultValue": {"value": "0.10"}, "valueType": "NUMBER"}
      },
      "parameterGroups": {
        "Tracking": {
          "description": "GPS",
          "parameters": {
            "low_power": {"defaultValue": {"useInAppDefault": true}, "conditionalValues": {"Beta": {"useInAppDefault": true}}, "valueType": "BOOLEAN"}
          }
        }
      },
      "version": {"versionNumber": "47", "updateTime": "2026-11-30T10:15:00.123456Z",
                  "updateUser": {"email": "dev@example.com", "name": "Dev"}}
    }
    """#

    // MARK: - Projects

    func testProjectAndAppsMapToGrowthProject() throws {
        let raw = try decode(FirebaseProject.self, #"""
        {"projectId": "trailhead", "displayName": "Trailhead", "projectNumber": "42", "state": "ACTIVE",
         "resources": {"storageBucket": "trailhead.appspot.com", "locationId": "us-central"}}
        """#)
        let ios = try decode(IosApp.self, #"{"appId": "1:42:ios:a", "displayName": "Trailhead iOS", "bundleId": "com.trail"}"#)
        let android = try decode(AndroidApp.self, #"{"appId": "1:42:android:b", "packageName": "com.trail.android"}"#)
        let web = try decode(WebApp.self, #"{"appId": "1:42:web:c", "displayName": "Site", "appUrls": ["https://trail.example"]}"#)

        let mapped = Mapper.project(raw, apps: [Mapper.app(web), Mapper.app(android), Mapper.app(ios)], accountId: "acc")

        XCTAssertEqual(mapped.id, "acc.trailhead")
        XCTAssertEqual(mapped.origin, RecordOrigin(accountId: "acc", provider: .firebase, externalId: "trailhead"))
        XCTAssertEqual(mapped.name, "Trailhead")
        XCTAssertEqual(mapped.apps.map(\.platform), [.ios, .android, .web], "Sorted by platform like the app list")
        XCTAssertEqual(mapped.apps.map(\.identifier), ["com.trail", "com.trail.android", "https://trail.example"])
        XCTAssertEqual(mapped.apps[1].name, "com.trail.android", "No display name: the package name")
        XCTAssertEqual(mapped.details, .firebase(projectNumber: "42", state: "ACTIVE", hostingSite: nil,
                                                 storageBucket: "trailhead.appspot.com", realtimeDatabaseInstance: nil, locationId: "us-central"))
    }

    // MARK: - Remote Config → Growth

    func testTemplateMapsToFlagsAudiencesAndRevision() throws {
        let template = try decode(RemoteConfigTemplate.self, templateJSON)

        let document = Mapper.document(template: template, etag: "etag-47", project: project)

        XCTAssertEqual(document.audiences.map(\.name), ["Brazil", "Beta"], "Condition order is kept")
        XCTAssertEqual(document.audiences.map(\.evaluationOrder), [0, 1])
        let brazil = document.audiences[0]
        XCTAssertEqual(brazil.id, "acc.trailhead.Brazil")
        XCTAssertEqual(brazil.projectId, project.id)
        XCTAssertEqual(brazil.summary, "device.country in ['BR']")
        XCTAssertEqual(brazil.description, "BR users")
        XCTAssertEqual(brazil.details, .firebase(expression: "device.country in ['BR']", tagColor: "GREEN"))

        XCTAssertEqual(document.flags.map(\.key), ["enabled", "low_power", "ratio", "welcome"])
        let welcome = try XCTUnwrap(document.flag(key: "welcome"))
        XCTAssertEqual(welcome.id, "acc.trailhead.welcome")
        XCTAssertEqual(welcome.valueType, .string)
        XCTAssertEqual(welcome.defaultValue, .string("Hello"))
        XCTAssertEqual(welcome.description, "Headline")
        XCTAssertEqual(welcome.variants.map(\.key), ["Brazil", "Beta", "Ghost"], "Condition order, unknown last")
        XCTAssertEqual(welcome.rules.map(\.audienceId), ["acc.trailhead.Brazil", "acc.trailhead.Beta", "acc.trailhead.Ghost"])
        XCTAssertEqual(welcome.rules.map(\.variantKey), ["Brazil", "Beta", "Ghost"])
        XCTAssertTrue(welcome.isEnabled)
        XCTAssertEqual(welcome.kind, .flag)
        XCTAssertEqual(welcome.details, .firebase(parameterGroup: nil, usesInAppDefault: false, templateVersion: "47", rawValueType: "STRING", hasDefaultValue: true))

        XCTAssertEqual(document.flag(key: "enabled")?.defaultValue, .bool(true))
        XCTAssertEqual(document.flag(key: "ratio")?.defaultValue, .string("0.10"), "Kept as text: it wouldn't print back the same")

        let lowPower = try XCTUnwrap(document.flag(key: "low_power"))
        XCTAssertNil(lowPower.defaultValue)
        XCTAssertTrue(lowPower.usesInAppDefault)
        XCTAssertEqual(lowPower.parameterGroup, "Tracking")
        XCTAssertEqual(lowPower.variants, [FlagVariant(key: "Beta", name: nil, value: nil)], "In-app default variant: no value")

        let revision = try XCTUnwrap(document.revision)
        XCTAssertEqual(revision.token, "etag-47")
        XCTAssertEqual(revision.version, "47")
        XCTAssertEqual(revision.updatedBy, "dev@example.com")
        XCTAssertNotNil(revision.updatedAt)
        XCTAssertEqual(revision.details, .firebase(parameterGroups: [GrowthParameterGroup(name: "Tracking", description: "GPS")]))
    }

    // MARK: - Growth → Remote Config

    func testRoundTripRebuildsTheSameTemplate() throws {
        let template = try decode(RemoteConfigTemplate.self, templateJSON)

        let rebuilt = Mapper.template(from: Mapper.document(template: template, etag: "e", project: project))

        XCTAssertEqual(rebuilt.conditions, template.conditions)
        XCTAssertEqual(rebuilt.parameters, template.parameters)
        XCTAssertEqual(rebuilt.parameterGroups, template.parameterGroups)
        XCTAssertNil(rebuilt.version, "The version is read-only")
    }

    func testEditedDocumentMapsToTemplate() throws {
        var document = GrowthFixtures.document(project: project)
        var banner = try XCTUnwrap(document.flag(key: "banner"))
        banner.defaultValue = .bool(true)
        banner.usesInAppDefault = false
        document.upsertFlag(banner)
        var newFlag = banner
        newFlag.key = "new_flag"
        newFlag.variants = []
        newFlag.rules = []
        newFlag.valueType = .json
        newFlag.defaultValue = .json("{\"a\":1}")
        newFlag.description = ""
        document.upsertFlag(newFlag)

        let template = Mapper.template(from: document)

        XCTAssertEqual(template.conditions?.map(\.name), ["ios", "beta"])
        XCTAssertEqual(template.conditions?[1], RemoteConfigCondition(name: "beta", expression: "percent <= 10", tagColor: .green, description: "Beta users"))
        XCTAssertEqual(template.parameters?["banner"], RemoteConfigParameter(
            defaultValue: RemoteConfigParameterValue(value: "true"),
            conditionalValues: ["beta": RemoteConfigParameterValue(value: "true")],
            description: "Shows the banner",
            valueType: .boolean
        ))
        XCTAssertEqual(template.parameters?["new_flag"], RemoteConfigParameter(
            defaultValue: RemoteConfigParameterValue(value: "{\"a\":1}"),
            conditionalValues: nil,
            description: nil,
            valueType: .json
        ), "Empty description is dropped")
        XCTAssertNil(template.parameters?["limit"], "Grouped flags live in their group")
        XCTAssertEqual(template.parameterGroups?["Limits"]?.parameters?["limit"]?.defaultValue, RemoteConfigParameterValue(value: "5"))
    }

    // MARK: - Values

    func testValuesBecomeTypedOnlyWhenTheyPrintBackTheSame() {
        XCTAssertEqual(FlagValue(text: "true", as: .bool), .bool(true))
        XCTAssertEqual(FlagValue(text: "yes", as: .bool), .string("yes"))
        XCTAssertEqual(FlagValue(text: "5", as: .number), .number(5))
        XCTAssertEqual(FlagValue(text: "2.5", as: .number), .number(2.5))
        XCTAssertEqual(FlagValue(text: "0.10", as: .number), .string("0.10"))
        XCTAssertEqual(FlagValue(text: "abc", as: .number), .string("abc"))
        XCTAssertEqual(FlagValue(text: "{}", as: .json), .json("{}"))
        for text in ["true", "5", "2.5", "0.10", "-3", "{}", "hello"] {
            for type in FlagValueType.editable {
                XCTAssertEqual(FlagValue(text: text, as: type).text, text, "\(text) as \(type)")
            }
        }
    }

    // MARK: - Metrics

    func testReportMapsToThreeActiveUsersSeries() throws {
        let report = try decode(RunReportResponse.self, #"""
        {"rows": [
          {"dimensionValues": [{"value": "20261202"}], "metricValues": [{"value": "12"}, {"value": "40"}, {"value": "90"}]},
          {"dimensionValues": [{"value": "20261201"}], "metricValues": [{"value": "10"}, {"value": "35"}, {"value": "80"}]},
          {"dimensionValues": [{"value": "bad"}], "metricValues": [{"value": "1"}]}
        ]}
        """#)

        let series = Mapper.activeUsersSeries(report, project: project, propertyId: "123")

        XCTAssertEqual(series.map(\.interval), [.day, .week, .month])
        XCTAssertEqual(series.map(\.id), ["acc.trailhead.activeUsers.day", "acc.trailhead.activeUsers.week", "acc.trailhead.activeUsers.month"])
        XCTAssertEqual(series[0].points.map(\.value), [10, 12], "Sorted by date")
        XCTAssertEqual(series[2].points.map(\.value), [80, 90])
        XCTAssertEqual(series[0].metric, .activeUsers)
        XCTAssertEqual(series[0].details, .firebase(propertyId: "123"))
        XCTAssertEqual(series[0].range.duration, 2 * 86_400)
    }

    func testEmptyReportHasNoSeries() throws {
        let report = try decode(RunReportResponse.self, "{}")

        XCTAssertTrue(Mapper.activeUsersSeries(report, project: project, propertyId: "1").isEmpty)
    }
}
