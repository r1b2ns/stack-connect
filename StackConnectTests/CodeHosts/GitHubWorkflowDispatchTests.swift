import XCTest
@testable import StackConnect

/// `GitHubWorkflowDispatchParser`: whether a workflow file can be run by hand
/// (`on:` as a string, a list or a map) and its `workflow_dispatch.inputs`.
final class GitHubWorkflowDispatchTests: XCTestCase {

    func testOnAsAStringOrAList() {
        XCTAssertEqual(GitHubWorkflowDispatchParser.inputs(in: "on: workflow_dispatch\njobs:\n  a:\n    runs-on: x\n"), [])
        XCTAssertEqual(GitHubWorkflowDispatchParser.inputs(in: "on: [push, workflow_dispatch]\n"), [])
        XCTAssertEqual(GitHubWorkflowDispatchParser.inputs(in: "'on': 'workflow_dispatch'\n"), [])
        XCTAssertEqual(GitHubWorkflowDispatchParser.inputs(in: "on:\n  - push\n  - workflow_dispatch\n"), [])
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "on: push\n"))
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "on: [push, pull_request]\n"))
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "on:\n  - push\n"))
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "name: no trigger\njobs:\n  a:\n    runs-on: x\n"))
    }

    func testOnAsAMapWithoutInputs() {
        let yaml = """
        on:
          push:
            branches: [main]
          workflow_dispatch:
        jobs:
          build:
            runs-on: macos-15
        """
        XCTAssertEqual(GitHubWorkflowDispatchParser.inputs(in: yaml), [])
        XCTAssertEqual(GitHubWorkflowDispatchParser.inputs(in: "on:\n  workflow_dispatch: {}\n"), [])
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "on:\n  push:\n    branches:\n      - workflow_dispatch\n"),
                     "A branch named like the event isn't the event")
    }

    func testEveryInputType() throws {
        let yaml = """
        name: Release TestFlight
        on:
          push:
            tags: ['v*']
          workflow_dispatch:
            inputs:
              white_label:
                description: "White label to build"
                required: true
                type: choice
                options:
                  - amperia
                  - 'amperia-qa'
              skip_tests:
                description: Skip the test step # a comment
                type: boolean
                default: True
              build_count:
                type: number
                default: 3
              environment:
                type: environment
                required: false
              notes:
                description: |
                  What to test
                  in this build
        jobs:
          build:
            runs-on: macos-15
        """
        let inputs = try XCTUnwrap(GitHubWorkflowDispatchParser.inputs(in: yaml))

        XCTAssertEqual(inputs.map(\.name), ["white_label", "skip_tests", "build_count", "environment", "notes"])
        XCTAssertEqual(inputs[0], CodeWorkflowInput(name: "white_label", summary: "White label to build", kind: .choice, defaultValue: nil,
                                                    options: ["amperia", "amperia-qa"], isRequired: true))
        XCTAssertEqual(inputs[1].kind, .boolean)
        XCTAssertEqual(inputs[1].defaultValue, "true")
        XCTAssertEqual(inputs[1].summary, "Skip the test step")
        XCTAssertFalse(inputs[1].isRequired)
        XCTAssertEqual(inputs[2].kind, .number)
        XCTAssertEqual(inputs[2].defaultValue, "3")
        XCTAssertEqual(inputs[3].kind, .string, "An environment is typed as text")
        XCTAssertEqual(inputs[4].summary, "What to test in this build")
        XCTAssertEqual(inputs[4].kind, .string)
    }

    func testInlineOptionsAndAChoiceWithoutOptions() throws {
        let yaml = """
        on:
          workflow_dispatch:
            inputs:
              target: { }
              flavor:
                type: choice
                options: [debug, release]
                default: release
              odd:
                type: choice
        """
        // `{ }` (with a space) isn't followed: the file is left out.
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: yaml))

        let fixed = yaml.replacingOccurrences(of: "target: { }", with: "target: {}")
        let inputs = try XCTUnwrap(GitHubWorkflowDispatchParser.inputs(in: fixed))
        XCTAssertEqual(inputs.map(\.name), ["target", "flavor", "odd"])
        XCTAssertEqual(inputs[1].options, ["debug", "release"])
        XCTAssertEqual(inputs[1].defaultValue, "release")
        XCTAssertEqual(inputs[2].kind, .string, "A choice without options is free text")
    }

    func testUnreadableFilesAreLeftOut() {
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "on:\n\tworkflow_dispatch:\n"), "Tabs")
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "on:\n  workflow_dispatch:\n    inputs: *shared\n"), "Anchors")
        XCTAssertNil(GitHubWorkflowDispatchParser.inputs(in: "on:\n  workflow_dispatch:\n    inputs:\n      a:\n        type: &t string\n"))
    }

    func testInputValidation() {
        let choice = CodeWorkflowInput(name: "c", summary: nil, kind: .choice, defaultValue: nil, options: ["a", "b"], isRequired: true)
        XCTAssertFalse(choice.accepts(nil))
        XCTAssertFalse(choice.accepts("z"))
        XCTAssertTrue(choice.accepts("b"))
        let number = CodeWorkflowInput(name: "n", summary: nil, kind: .number, defaultValue: nil, isRequired: false)
        XCTAssertTrue(number.accepts(""), "Optional and empty")
        XCTAssertTrue(number.accepts("2.5"))
        XCTAssertFalse(number.accepts("two"))
    }
}
