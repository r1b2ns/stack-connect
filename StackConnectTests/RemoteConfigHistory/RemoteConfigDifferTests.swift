import APIProviderFirebase
import XCTest
@testable import StackConnect

/// Section 5 of `remote-config-history.md`, rule by rule.
final class RemoteConfigDifferTests: XCTestCase {

    private func snapshot(_ json: String, version: String = "1") throws -> RemoteConfigSnapshot {
        try RemoteConfigSnapshot(info: RemoteConfigVersionInfo(number: version), data: Data(json.utf8))
    }

    private func diff(_ old: String, _ new: String) throws -> RemoteConfigDiff {
        RemoteConfigDiffer.diff(from: try snapshot(old), to: try snapshot(new, version: "2"))
    }

    /// The diff of one parameter "p", given each side's JSON.
    private func parameterDiff(_ old: String, _ new: String) throws -> RemoteConfigDiff {
        try diff(#"{"parameters": {"p": \#(old)}}"#, #"{"parameters": {"p": \#(new)}}"#)
    }

    // MARK: - Nothing changed

    func testIdenticalAndEmptyTemplates() throws {
        let json = #"{"conditions": [{"name": "A", "expression": "true"}], "parameters": {"p": {"defaultValue": {"value": "1"}}}}"#
        for (old, new) in [(json, json), ("{}", "{}"), ("{}", #"{"conditions": [], "parameters": {}, "parameterGroups": {}}"#)] {
            let diff = try diff(old, new)
            XCTAssertTrue(diff.isEmpty)
            XCTAssertFalse(diff.hasUnrecognizedChanges)
        }
    }

    func testTheVersionItselfAndRepeatedDefaultsAreNotChanges() throws {
        let diff = try diff(
            #"{"version": {"versionNumber": "1"}, "conditions": [{"name": "A", "expression": "true"}], "parameterGroups": {"G": {"parameters": {"q": {"defaultValue": {"value": "1"}}}}}, "parameters": {"version": {"defaultValue": {"value": "1"}}}}"#,
            #"{"version": {"versionNumber": "2"}, "parameters": {"version": {"valueType": "STRING", "description": "", "conditionalValues": {}, "defaultValue": {"value": "1"}}}, "parameterGroups": {"G": {"description": "", "parameters": {"q": {"valueType": "PARAMETER_VALUE_TYPE_UNSPECIFIED", "defaultValue": {"value": "1"}}}}}, "conditions": [{"expression": "true", "name": "A", "tagColor": "CONDITION_DISPLAY_COLOR_UNSPECIFIED"}]}"#
        )
        XCTAssertTrue(diff.isEmpty)
        XCTAssertFalse(diff.hasUnrecognizedChanges)
    }

    // MARK: - Unrecognized

    func testAFieldTheAppDoesNotKnowIsNeverNoChanges() throws {
        let known = #"{"defaultValue": {"value": "1"}}"#
        for other in [#"{"defaultValue": {"value": "1"}, "audienceLock": true}"#, #"{"defaultValue": {"value": "1", "futureValue": {"id": "x"}}}"#] {
            let diff = try parameterDiff(known, other)
            XCTAssertTrue(diff.isEmpty)
            XCTAssertTrue(diff.hasUnrecognizedChanges)
        }
        XCTAssertTrue(try diff(#"{"futureSection": [1]}"#, #"{"futureSection": [2]}"#).hasUnrecognizedChanges)
        let version = try diff(#"{"parameters": {"version": {"x": 1}}}"#, #"{"parameters": {"version": {"x": 2}}}"#)
        XCTAssertTrue(version.hasUnrecognizedChanges, "A parameter named like the version is content")
    }

    func testAChangeTheAppDescribesIsEnough() throws {
        let diff = try parameterDiff(#"{"defaultValue": {"value": "1"}, "future": 1}"#, #"{"defaultValue": {"value": "2"}, "future": 2}"#)
        XCTAssertEqual(diff.parameters.count, 1)
        XCTAssertFalse(diff.hasUnrecognizedChanges)
    }

    // MARK: - Parameters

    func testAddedAndRemovedCarryTheWholeContentAndARenameIsBoth() throws {
        let diff = try diff(#"{"parameters": {"old_name": {"defaultValue": {"value": "false"}}}}"#,
                            #"{"parameterGroups": {"Maps": {"parameters": {"new_name": {"defaultValue": {"value": "false"}, "valueType": "BOOLEAN"}}}}}"#)

        XCTAssertEqual(diff.parameters.map(\.name), ["new_name", "old_name"])
        XCTAssertEqual(diff.parameters.map(\.kind), [.added, .removed])
        XCTAssertNil(diff.parameters[0].old)
        XCTAssertEqual(diff.parameters[0].new?.group, "Maps")
        XCTAssertEqual(diff.parameters[0].new?.type, .boolean)
        XCTAssertEqual(diff.parameters[1].old?.parameter.defaultValue?.value, "false")
        XCTAssertTrue(diff.parameters.allSatisfy(\.fields.isEmpty))
    }

    func testDefaultValueByKindAndContent() throws {
        typealias Content = RemoteConfigValueContent
        let rollout = #"{"rolloutValue": {"rolloutId": "r", "value": "1", "percent": 10}}"#
        let cases: [(old: String, new: String, expected: (Content, Content)?)] = [
            (#"{"value": "1"}"#, #"{"value": "2"}"#, (.text("1"), .text("2"))),
            (#"{"value": ""}"#, #"{"useInAppDefault": true}"#, (.text(""), .inAppDefault)),
            (#"{"useInAppDefault": true}"#, #"{"value": "1"}"#, (.inAppDefault, .text("1"))),
            (#"{"value": "1"}"#, rollout, (.text("1"), .managed(.rollout(id: "r", value: "1", percent: 10)))),
            (rollout, rollout.replacingOccurrences(of: "10", with: "50"),
             (.managed(.rollout(id: "r", value: "1", percent: 10)), .managed(.rollout(id: "r", value: "1", percent: 50)))),
            (#"{"personalizationValue": {"personalizationId": "p"}}"#, #"{"experimentValue": {"experimentId": "e"}}"#,
             (.managed(.personalization(id: "p")), .managed(.experiment(id: "e", variants: nil, exposurePercent: nil)))),
            (rollout, rollout, nil),
            (#"{"value": "1"}"#, #"{"value": "1", "useInAppDefault": false}"#, nil)
        ]
        for (old, new, expected) in cases {
            let diff = try parameterDiff(#"{"defaultValue": \#(old)}"#, #"{"defaultValue": \#(new)}"#)
            guard let expected else {
                XCTAssertTrue(diff.isEmpty, "\(old) → \(new)")
                continue
            }
            guard case .value(let change)? = diff.parameters.first?.fields.first else { return XCTFail("\(old) → \(new)") }
            XCTAssertNil(change.condition)
            XCTAssertEqual(change.old, expected.0)
            XCTAssertEqual(change.new, expected.1)
        }
        guard case .value(let none)? = try parameterDiff(#"{"defaultValue": {"value": ""}}"#, "{}").parameters.first?.fields.first else {
            return XCTFail("No default value is not an empty one")
        }
        XCTAssertEqual(none.new, .none)
    }

    func testConditionalValuesByConditionInTheirNewOrder() throws {
        let conditions = #""conditions": [{"name": "Z", "expression": "1"}, {"name": "A", "expression": "2"}]"#
        let diff = try diff(
            #"{\#(conditions), "parameters": {"p": {"conditionalValues": {"A": {"value": "1"}, "Gone": {"value": "x"}}}}}"#,
            #"{\#(conditions), "parameters": {"p": {"conditionalValues": {"A": {"value": "2"}, "Z": {"useInAppDefault": true}}}}}"#
        )
        XCTAssertEqual(diff.parameters.first?.fields, [
            .value(.init(condition: "Z", old: .none, new: .inAppDefault, text: nil)),
            .value(.init(condition: "A", old: .text("1"), new: .text("2"), text: .short)),
            .value(.init(condition: "Gone", old: .text("x"), new: .none, text: nil))
        ])
    }

    func testTypeAndDescriptionAreNormalized() throws {
        XCTAssertTrue(try parameterDiff("{}", #"{"valueType": "STRING", "description": ""}"#).isEmpty)
        let diff = try parameterDiff(#"{"description": "Old"}"#, #"{"valueType": "JSON", "description": "New"}"#)
        XCTAssertEqual(diff.parameters.first?.fields, [.description(from: "Old", to: "New"), .type(from: .string, to: .json)])
        XCTAssertEqual(diff.parameters.first?.kind, .changed)
    }

    func testGroupMoves() throws {
        func template(group: String?, value: String = "1") -> String {
            let parameter = #"{"p": {"defaultValue": {"value": "\#(value)"}}}"#
            let groups = ["Maps", "Tracking"].map { #""\#($0)": {"parameters": \#($0 == group ? parameter : "{}")}"# }.joined(separator: ",")
            return #"{"parameters": \#(group == nil ? parameter : "{}"), "parameterGroups": {\#(groups)}}"#
        }
        for (from, to) in [("Maps", "Tracking"), (nil, "Maps"), ("Maps", nil)] as [(String?, String?)] {
            let diff = try diff(template(group: from), template(group: to))
            XCTAssertEqual(diff.parameters.map(\.kind), [.moved])
            XCTAssertEqual(diff.parameters.first?.fields, [.group(from: from, to: to)])
            XCTAssertTrue(diff.groups.isEmpty)
        }
        let withValue = try diff(template(group: "Maps"), template(group: nil, value: "2"))
        XCTAssertEqual(withValue.parameters.map(\.kind), [.changed], "A move with another change is a change")
        XCTAssertEqual(withValue.parameters.first?.fields.count, 2)
    }

    func testGroups() throws {
        let diff = try diff(#"{"parameterGroups": {"A": {"description": "x"}, "B": {"description": "one"}, "Same": {}}}"#,
                            #"{"parameterGroups": {"B": {"description": "two"}, "C": {}, "Same": {"description": ""}}}"#)
        XCTAssertEqual(diff.groups, [
            .init(name: "A", kind: .removed, oldDescription: "x", newDescription: ""),
            .init(name: "B", kind: .changed, oldDescription: "one", newDescription: "two"),
            .init(name: "C", kind: .added, oldDescription: "", newDescription: "")
        ])
        XCTAssertFalse(diff.hasUnrecognizedChanges)
    }

    // MARK: - Conditions

    private func conditions(_ names: String, values: [String] = []) -> String {
        let list = names.map { #"{"name": "\#($0)", "expression": "is \#($0.lowercased())"}"# }.joined(separator: ",")
        let parameter = values.map { #""\#($0)": {"value": "\#($0)"}"# }.joined(separator: ",")
        return #"{"conditions": [\#(list)], "parameters": {"p": {"conditionalValues": {\#(parameter)}}}}"#
    }

    func testAddedRemovedAndEditedConditions() throws {
        let diff = try diff(
            #"{"conditions": [{"name": "A", "expression": "1"}, {"name": "B", "expression": "2"}, {"name": "C", "expression": "3", "tagColor": "BLUE"}]}"#,
            #"{"conditions": [{"name": "B", "expression": "2 changed"}, {"name": "C", "expression": "3", "description": "d"}, {"name": "D", "expression": "4"}]}"#
        )
        XCTAssertEqual(diff.conditions.map(\.name), ["B", "C", "D", "A"])
        XCTAssertEqual(diff.conditions.map(\.kind), [.changed, .changed, .added, .removed])
        XCTAssertEqual(diff.conditions[0].fields, [.expression(from: "2", to: "2 changed")])
        XCTAssertEqual(diff.conditions[1].fields, [.color(from: .blue, to: .unspecified), .description(from: "", to: "d")])
        XCTAssertNil(diff.conditionOrder, "Adding and removing moves nothing")
        XCTAssertEqual(diff.changedConditionCount, 4)
    }

    func testARenameKeepsItsConditionalValues() throws {
        let old = #"{"conditions": [{"name": "Beta", "expression": "x"}], "parameters": {"p": {"conditionalValues": {"Beta": {"value": "1"}}}, "q": {"conditionalValues": {"Beta": {"value": "1"}}}}}"#
        let new = #"{"conditions": [{"name": "Testers", "expression": "x"}], "parameters": {"p": {"conditionalValues": {"Testers": {"value": "1"}}}, "q": {"conditionalValues": {"Testers": {"value": "2"}}}}}"#

        let diff = try diff(old, new)

        XCTAssertEqual(diff.conditions.map(\.kind), [.renamed])
        XCTAssertEqual(diff.conditions.first?.fields, [.name(from: "Beta", to: "Testers")])
        XCTAssertEqual(diff.parameters.map(\.name), ["q"], "The rename alone doesn't change p")
        XCTAssertEqual(diff.parameters.first?.fields, [.value(.init(condition: "Testers", old: .text("1"), new: .text("2"), text: .short))])
    }

    func testAnAmbiguousRenameIsNotGuessed() throws {
        let twins = #"{"conditions": [{"name": "A", "expression": "x"}, {"name": "B", "expression": "x"}]}"#
        let one = #"{"conditions": [{"name": "C", "expression": "x"}]}"#
        XCTAssertEqual(try diff(twins, one).conditions.map(\.kind), [.added, .removed, .removed])
        XCTAssertEqual(try diff(one, twins).conditions.map(\.kind), [.added, .added, .removed])
        XCTAssertEqual(try diff(#"{"conditions": [{"name": "A", "expression": "x"}]}"#, #"{"conditions": [{"name": "B", "expression": "y"}]}"#)
            .conditions.map(\.kind), [.added, .removed], "Another expression is another condition")
    }

    func testReorderReportsTheFewestMoves() throws {
        let cases: [(old: String, new: String, moved: [String])] = [
            ("ABCD", "ACBD", ["C 3→2"]),
            ("ABCD", "BCDA", ["A 1→4"]),
            ("ABCD", "DABC", ["D 4→1"]),
            ("ABC", "CBA", ["C 3→1", "B 2→2"]),
            ("ABCD", "ABCD", []),
            ("ABC", "AXBC", []),
            ("ABC", "AC", []),
            ("ABC", "XCAB", ["C 3→2"])
        ]
        for (old, new, moved) in cases {
            let order = try diff(conditions(old), conditions(new)).conditionOrder
            XCTAssertEqual((order?.moved ?? []).map { "\($0.name) \($0.from)→\($0.to)" }, moved, "\(old) → \(new)")
            guard let order else { continue }
            XCTAssertEqual(order.before, old.map(String.init))
            XCTAssertEqual(order.after, new.map(String.init))
        }
    }

    func testReorderNamesTheParametersItCanAffect() throws {
        func affected(_ values: [String]) throws -> [String]? {
            try diff(conditions("ABCD", values: values), conditions("ACBD", values: values)).conditionOrder?.affectedParameters
        }
        XCTAssertEqual(try affected(["B", "C"]), ["p"])
        XCTAssertEqual(try affected(["A", "B", "C", "D"]), ["p"])
        XCTAssertEqual(try affected(["A", "B"]), [], "Same relative order")
        XCTAssertEqual(try affected(["C"]), [], "One value can't lose to another")
        XCTAssertTrue(try diff(conditions("ABCD", values: ["B", "C"]), conditions("ACBD", values: ["B", "C"])).parameters.isEmpty,
                      "It may change which value wins, it never changed the value")
    }

    func testAReorderedAndEditedConditionCountsOnce() throws {
        let diff = try diff(#"{"conditions": [{"name": "A", "expression": "1"}, {"name": "B", "expression": "2"}]}"#,
                            #"{"conditions": [{"name": "B", "expression": "2b"}, {"name": "A", "expression": "1"}]}"#)
        XCTAssertEqual(diff.conditionOrder?.moved.map(\.name), ["B"])
        XCTAssertEqual(diff.changedConditionCount, 1)
    }

    // MARK: - Text values

    func testHowATextChangeIsShown() {
        let long = String(repeating: "x", count: 81)
        func change(_ old: String, _ new: String, isJSON: Bool = false) -> RemoteConfigTextChange { .make(from: old, to: new, isJSON: isJSON) }

        XCTAssertEqual(change("a", "b"), .short)
        XCTAssertEqual(change(String(repeating: "x", count: 80), ""), .short)
        XCTAssertEqual(change(#"{"a":1}"#, #"{"a":2}"#, isJSON: true), .short)
        XCTAssertEqual(change(#"{"a":1,"b":2}"#, "{\"b\": 2,\n\"a\": 1}", isJSON: true), .formattingOnly)
        XCTAssertNotEqual(change(#"{"a":1,"b":2}"#, "{\"b\": 2,\n\"a\": 1}"), .formattingOnly, "Only for JSON parameters")

        guard case .lines(let plain, isJSON: false) = change("a", long) else { return XCTFail("Long text is a line diff") }
        XCTAssertEqual([plain.additions, plain.deletions], [1, 1])
        guard case .lines(_, isJSON: false) = change("a", "b\nc") else { return XCTFail("Multi-line text is a line diff") }
        guard case .lines(_, isJSON: false) = change("{\"a\":", "{\"a\":1,\n\"b\":2}", isJSON: true) else {
            return XCTFail("Invalid JSON is compared as text")
        }
        guard case .lines(let json, isJSON: true) = change(#"{"a":1,"b":[1,2]}"#, "{\"b\":[1,2,3],\n\"a\":1}", isJSON: true) else {
            return XCTFail("JSON is a line diff of the formatted texts")
        }
        XCTAssertEqual([json.additions, json.deletions], [2, 1])
        XCTAssertEqual(change("a\nb", "a\r\nb\n"), .formattingOnly, "Only the line endings")
    }

    func testTextsTooLongToCompareLineByLineAreShownWhole() {
        func change(_ old: String, _ new: String, isJSON: Bool = false) -> RemoteConfigTextChange { .make(from: old, to: new, isJSON: isJSON) }
        XCTAssertEqual(change("a", String(repeating: "x\n", count: 5_001)), .tooLarge)
        XCTAssertNotEqual(change("a", String(repeating: "x\n", count: 5_000)), .tooLarge)
        let line = String(repeating: "x", count: 1_001)
        XCTAssertEqual(change(line, line + "y"), .tooLarge, "The viewer would cut the change")
        let unrelated = change((0..<4_000).map { "a\($0)" }.joined(separator: "\n"), (0..<4_000).map { "b\($0)" }.joined(separator: "\n"))
        guard case .lines(let diff, _) = unrelated else { return XCTFail("Every line changed") }
        XCTAssertEqual([diff.additions, diff.deletions], [4_000, 4_000])
    }

    // MARK: - Size

    /// The documented limits: 3,000 parameters and 1,000,000 characters.
    func testTheLargestTemplateIsComparedQuickly() throws {
        func template(suffix: String) -> RemoteConfigTemplate {
            let value = "{" + (0..<20).map { "\"key_\($0)\": \"\(suffix)\($0)\"" }.joined(separator: ",") + "}"
            return RemoteConfigTemplate(parameters: Dictionary(uniqueKeysWithValues: (0..<3_000).map {
                ("parameter_\($0)", RemoteConfigParameter(defaultValue: .init(value: value), valueType: .json))
            }))
        }
        let old = template(suffix: "a"), new = template(suffix: "b")
        let start = ContinuousClock.now

        let diff = RemoteConfigDiffer.diff(from: old, to: new)

        XCTAssertEqual(diff.parameters.count, 3_000)
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(20), "Debug build on a simulator")
    }
}
