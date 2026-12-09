import XCTest
@testable import StackConnect

/// The unified diff parser (GitHub `patch`, GitLab `diff`) and the on-device
/// line diff (Azure DevOps), with their caps.
final class CodeDiffTests: XCTestCase {

    // MARK: - Unified diff parser

    func testAPatchBecomesHunksWithLineNumbers() {
        let patch = """
        @@ -41,4 +41,5 @@ struct ProjectDashboardLayout
         /// Rows.
        -static let columns = 2
        +/// One column on iPhone.
        +static func columns() -> Int { 1 }

         var rows = []
        @@ -90,2 +91,2 @@
        -old
        +new
         end
        """

        let diff = CodeUnifiedDiffParser.parse(patch)

        XCTAssertEqual(diff.hunks.count, 2)
        let first = diff.hunks[0]
        XCTAssertEqual(first.oldStart, 41)
        XCTAssertEqual(first.newCount, 5)
        XCTAssertEqual(first.section, "struct ProjectDashboardLayout")
        XCTAssertEqual(first.header, "@@ -41,4 +41,5 @@ struct ProjectDashboardLayout")
        XCTAssertEqual(first.lines.map(\.kind), [.context, .removed, .added, .added, .context, .context])
        XCTAssertEqual(first.lines.map(\.oldNumber), [41, 42, nil, nil, 43, 44])
        XCTAssertEqual(first.lines.map(\.newNumber), [41, nil, 42, 43, 44, 45])
        XCTAssertEqual(first.lines[1].text, "static let columns = 2")
        XCTAssertEqual(first.lines[4].text, "", "A context line made of one space")
        let second = diff.hunks[1]
        XCTAssertNil(second.section)
        XCTAssertEqual(second.lines.map(\.oldNumber), [90, nil, 91])
        XCTAssertEqual(second.lines.map(\.newNumber), [nil, 91, 92])
        XCTAssertEqual(diff.additions, 3)
        XCTAssertEqual(diff.deletions, 2)
    }

    func testGitHeadersAreSkippedAndTheMissingNewlineMarkerDropped() {
        let patch = """
        diff --git a/a.txt b/a.txt
        index 83db48f..bf269f4 100644
        --- a/a.txt
        +++ b/a.txt
        @@ -1 +1 @@
        -one
        \\ No newline at end of file
        +two
        \\ No newline at end of file
        """

        let diff = CodeUnifiedDiffParser.parse(patch)

        XCTAssertEqual(diff.hunks.count, 1)
        XCTAssertEqual(diff.hunks[0].oldCount, 1, "A missing count is 1")
        XCTAssertEqual(diff.hunks[0].lines.map(\.text), ["one", "two"])
        XCTAssertEqual(diff.hunks[0].lines.map(\.kind), [.removed, .added])
    }

    func testCarriageReturnsAndTrimmedBlankContextLines() {
        let patch = "@@ -1,3 +1,3 @@\r\n a\r\n\r\n-b\r\n+c\r\n"

        let diff = CodeUnifiedDiffParser.parse(patch)

        XCTAssertEqual(diff.hunks[0].lines.map(\.text), ["a", "", "b", "c"])
        XCTAssertEqual(diff.hunks[0].lines.map(\.kind), [.context, .context, .removed, .added])
        XCTAssertEqual(diff.hunks[0].lines.last?.newNumber, 3)
    }

    func testABinaryMarkerIsBinary() {
        XCTAssertTrue(CodeUnifiedDiffParser.parse("Binary files a/icon.png and b/icon.png differ\n").isBinary)
        XCTAssertFalse(CodeUnifiedDiffParser.parse("").isBinary)
        XCTAssertTrue(CodeUnifiedDiffParser.parse("").isEmpty)
    }

    func testOnlyTheFirstFileOfAMultiFileDiffIsRead() {
        let patch = """
        diff --git a/a b/a
        @@ -1 +1 @@
        -a
        +b
        diff --git a/c b/c
        @@ -1 +1 @@
        -c
        +d
        """

        XCTAssertEqual(CodeUnifiedDiffParser.parse(patch).hunks.count, 1)
    }

    func testHeaders() {
        XCTAssertEqual(CodeUnifiedDiffParser.parseHeader("@@ -0,0 +1,13 @@"),
                       .init(oldStart: 0, oldCount: 0, newStart: 1, newCount: 13, section: nil))
        XCTAssertEqual(CodeUnifiedDiffParser.parseHeader("@@ -3 +3,2 @@ func x()")?.section, "func x()")
        XCTAssertNil(CodeUnifiedDiffParser.parseHeader("@@ nonsense @@"))
        XCTAssertNil(CodeUnifiedDiffParser.parseHeader("not a header"))
    }

    func testLineCounts() {
        let counts = CodeUnifiedDiffParser.lineCounts("@@ -1,2 +1,3 @@\n a\n+b\n+c\n-d\n")
        XCTAssertEqual(counts.additions, 2)
        XCTAssertEqual(counts.deletions, 1)
    }

    func testAPatchOverTheCapIsTooLarge() {
        let huge = "@@ -1 +1 @@\n+" + String(repeating: "x", count: CodeLineDiff.maxBytes + 1)
        let file = CodeFileChange(path: "a", kind: .modified, additions: 1, deletions: 0, patch: huge)

        XCTAssertTrue(CodeUnifiedDiffParser.diff(of: file).isTooLarge)
    }

    // MARK: - Line diff

    func testIdenticalContentsHaveNoHunks() {
        let text = "a\nb\nc\n"
        XCTAssertTrue(CodeLineDiff.diff(old: text, new: text).isEmpty)
    }

    func testOneChangedLineGetsThreeLinesOfContext() {
        let old = (1...20).map { "line \($0)" }
        var new = old
        new[9] = "changed"

        let diff = CodeLineDiff.diff(old: old.joined(separator: "\n"), new: new.joined(separator: "\n"))

        XCTAssertEqual(diff.hunks.count, 1)
        let hunk = diff.hunks[0]
        XCTAssertEqual(hunk.header, "@@ -7,7 +7,7 @@")
        XCTAssertEqual(hunk.lines.map(\.kind), [.context, .context, .context, .removed, .added, .context, .context, .context])
        XCTAssertEqual(hunk.lines[3].oldNumber, 10)
        XCTAssertEqual(hunk.lines[4].newNumber, 10)
        XCTAssertEqual(hunk.lines[4].text, "changed")
    }

    func testDistantChangesMakeTwoHunksAndCloseOnesMerge() {
        let old = (1...40).map { "l\($0)" }
        var distant = old
        distant[2] = "x"
        distant[30] = "y"
        var close = old
        close[2] = "x"
        close[7] = "y"

        XCTAssertEqual(CodeLineDiff.diff(old: old.joined(separator: "\n"), new: distant.joined(separator: "\n")).hunks.count, 2)
        XCTAssertEqual(CodeLineDiff.diff(old: old.joined(separator: "\n"), new: close.joined(separator: "\n")).hunks.count, 1)
    }

    func testAnAddedFileAndADeletedFile() {
        let added = CodeLineDiff.diff(old: nil, new: Data("a\nb\n".utf8))
        XCTAssertEqual(added.hunks.first?.header, "@@ -0,0 +1,2 @@")
        XCTAssertEqual(added.additions, 2)

        let deleted = CodeLineDiff.diff(old: Data("a\nb\nc\n".utf8), new: nil)
        XCTAssertEqual(deleted.hunks.first?.header, "@@ -1,3 +0,0 @@")
        XCTAssertEqual(deleted.deletions, 3)
    }

    func testInsertionAtTheTopStartsAtLineZeroOfTheOldSide() {
        let diff = CodeLineDiff.diff(old: "a\n", new: "new\na\n", context: 0)
        XCTAssertEqual(diff.hunks.first?.header, "@@ -0,0 +1,1 @@")
    }

    func testBinaryAndOversizedContents() {
        XCTAssertTrue(CodeLineDiff.diff(old: Data([0x50, 0x00, 0x01]), new: Data("a".utf8)).isBinary)
        XCTAssertTrue(CodeLineDiff.diff(old: Data([0xFF, 0xFE, 0xFD]), new: Data("a".utf8)).isBinary, "Not UTF-8")
        XCTAssertTrue(CodeLineDiff.diff(old: Data(count: CodeLineDiff.maxBytes + 1), new: nil).isTooLarge)
        let manyLines = String(repeating: "x\n", count: CodeLineDiff.maxLines + 1)
        XCTAssertTrue(CodeLineDiff.diff(old: "", new: manyLines).isTooLarge)
    }

    func testMyersFindsTheShortestScript() {
        // The paper's example: ABCABBA → CBABAC takes 5 edits.
        let old = "ABCABBA".map(String.init)
        let new = "CBABAC".map(String.init)

        let edits = CodeLineDiff.editScript(old, new)

        XCTAssertEqual(edits.filter { if case .equal = $0 { return false } else { return true } }.count, 5)
        XCTAssertEqual(apply(edits, old: old, new: new), new)
    }

    func testEditScriptsRebuildTheNewSideEvenPastTheEditCap() {
        var generator = SeededGenerator(seed: 42)
        for _ in 0..<50 {
            let old = (0..<Int.random(in: 0...40, using: &generator)).map { _ in String(Int.random(in: 0...5, using: &generator)) }
            let new = (0..<Int.random(in: 0...40, using: &generator)).map { _ in String(Int.random(in: 0...5, using: &generator)) }

            XCTAssertEqual(apply(CodeLineDiff.editScript(old, new), old: old, new: new), new)
            XCTAssertEqual(apply(CodeLineDiff.editScript(old, new, maxEditDistance: 2), old: old, new: new), new)
        }
    }

    /// The new side rebuilt from `edits`; every old line is used once, in order.
    private func apply(_ edits: [CodeLineDiff.Edit], old: [String], new: [String]) -> [String] {
        var result: [String] = []
        var oldIndex = 0
        for edit in edits {
            switch edit {
            case let .equal(x, y):
                XCTAssertEqual(x, oldIndex)
                XCTAssertEqual(old[x], new[y])
                result.append(old[x])
                oldIndex += 1
            case let .delete(x):
                XCTAssertEqual(x, oldIndex)
                oldIndex += 1
            case let .insert(y):
                result.append(new[y])
            }
        }
        XCTAssertEqual(oldIndex, old.count)
        return result
    }
}

/// A deterministic random generator (SplitMix64) for repeatable tests.
private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
