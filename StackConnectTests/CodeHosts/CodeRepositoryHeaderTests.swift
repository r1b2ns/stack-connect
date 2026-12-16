import XCTest
import SwiftUI
@testable import StackConnect

/// The repository home header (2026-12-16 redesign): labelled, plural-aware
/// counts with a compact bold number, the owner line, "Fork of …", and how
/// each action button looks for a state.
@MainActor
final class CodeRepositoryHeaderTests: XCTestCase {

    private let english = Locale(identifier: "en_US")

    // MARK: - Counts

    func testStarAndForkCountsAreLabelledAndPluralAware() {
        XCTAssertEqual(String(CodeRepositoryCountLabel.stars(1, locale: english).characters), "1 star")
        XCTAssertEqual(String(CodeRepositoryCountLabel.stars(31, locale: english).characters), "31 stars")
        XCTAssertEqual(String(CodeRepositoryCountLabel.stars(0, locale: english).characters), "0 stars")
        XCTAssertEqual(String(CodeRepositoryCountLabel.forks(1, locale: english).characters), "1 fork")
        XCTAssertEqual(String(CodeRepositoryCountLabel.forks(16, locale: english).characters), "16 forks")
    }

    func testLargeCountsUseTheCompactNumber() {
        let label = String(CodeRepositoryCountLabel.stars(12_400, locale: english).characters)

        XCTAssertEqual(label, "12K stars")
        XCTAssertEqual(CodeRepositoryCountLabel.compact(1_234, locale: english), "1.2K")
    }

    func testTheNumberIsTheOnlyBoldRunAndTurnsPrimary() throws {
        let label = CodeRepositoryCountLabel.forks(16, locale: english)
        let bold = label.runs.filter { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true }

        XCTAssertEqual(bold.count, 1)
        XCTAssertEqual(String(label[try XCTUnwrap(bold.first).range].characters), "16")

        let emphasized = CodeRepositoryCountLabel.emphasized(label)
        let colored = emphasized.runs.filter { $0[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] != nil }
        XCTAssertEqual(colored.map { String(emphasized[$0.range].characters) }, ["16"], "Only the number is drawn in the primary colour")
    }

    func testATranslationWithoutABoldRunIsKeptAsIs() {
        let plain = AttributedString("31 stars")

        XCTAssertEqual(CodeRepositoryCountLabel.compacting(plain, count: 31, locale: english), plain)
    }

    // MARK: - Owner line

    func testTheOwnerLineShowsTheNamespaceAndVisibility() {
        let repository = CodeHostFixtures.repository(.github, path: "bitcoindevkit/BDKSwiftExampleWallet", visibility: .public)

        let info = CodeRepositoryHeaderInfo(repository: repository, extras: nil)

        XCTAssertEqual(info.owner, "bitcoindevkit")
        XCTAssertEqual(info.visibility, CodeRepositoryVisibility.public.title)
        XCTAssertNil(info.forkedFrom)
    }

    func testANestedNamespaceAndAFork() {
        let repository = CodeHostFixtures.repository(.gitlab, path: "northwind/mobile/app")

        let info = CodeRepositoryHeaderInfo(repository: repository, extras: CodeRepositoryExtras(forkedFrom: "upstream/app"))

        XCTAssertEqual(info.owner, "northwind/mobile")
        XCTAssertEqual(info.forkedFrom, "Fork of upstream/app")
    }

    func testAPathWithoutOwnerFallsBackToTheHostAndAnEmptyParentIsNoFork() {
        let repository = CodeHostFixtures.repository(.github, path: "solo")

        let info = CodeRepositoryHeaderInfo(repository: repository, extras: CodeRepositoryExtras(forkedFrom: ""))

        XCTAssertEqual(info.owner, CodeHostKind.github.displayName)
        XCTAssertNil(info.forkedFrom)
    }

    // MARK: - Action buttons

    private func state(starred: Bool? = nil, watching: Bool? = nil, inProject: Bool = false,
                       starring: Bool = false, togglingWatch: Bool = false) -> CodeRepositoryActionsState {
        var state = CodeRepositoryActionsState(host: .github)
        state.isEnabled = true
        state.isStarred = starred
        state.isWatching = watching
        state.isInProject = inProject
        state.isStarring = starring
        state.isTogglingWatch = togglingWatch
        return state
    }

    func testStarIsAFilledYellowStarOnceStarred() {
        let off = CodeRepositoryActionAppearance.star(state(starred: false))
        let unknown = CodeRepositoryActionAppearance.star(state(starred: nil))
        let on = CodeRepositoryActionAppearance.star(state(starred: true))

        XCTAssertEqual(off.systemImage, "star")
        XCTAssertEqual(off.tint, .primary)
        XCTAssertEqual(off.accessibilityLabel, CodeRepositoryActionsCopy.star)
        XCTAssertFalse(off.isSelected)
        XCTAssertEqual(unknown, off, "Unknown reads as not starred")
        XCTAssertEqual(on.systemImage, "star.fill")
        XCTAssertEqual(on.tint, .yellow)
        XCTAssertEqual(on.accessibilityLabel, CodeRepositoryActionsCopy.starred)
        XCTAssertTrue(on.isSelected)
        XCTAssertNil(on.title, "Icon only")
    }

    func testWatchIsAFilledTintedBellWhileWatching() {
        let off = CodeRepositoryActionAppearance.watch(state(watching: false))
        let on = CodeRepositoryActionAppearance.watch(state(watching: true))

        XCTAssertEqual(off.systemImage, "bell")
        XCTAssertEqual(off.accessibilityLabel, CodeRepositoryActionsCopy.watch)
        XCTAssertEqual(on.systemImage, "bell.fill")
        XCTAssertEqual(on.tint, .accentColor)
        XCTAssertEqual(on.accessibilityLabel, CodeRepositoryActionsCopy.watching)
        XCTAssertTrue(on.isSelected)
    }

    func testInFlightWritesShowASpinner() {
        XCTAssertTrue(CodeRepositoryActionAppearance.star(state(starring: true)).isBusy)
        XCTAssertTrue(CodeRepositoryActionAppearance.watch(state(togglingWatch: true)).isBusy)
        XCTAssertFalse(CodeRepositoryActionAppearance.star(state()).isBusy)
    }

    func testProjectIsTheWideButtonWithPlusOrCheckmark() {
        let add = CodeRepositoryActionAppearance.project(state(inProject: false))
        let linked = CodeRepositoryActionAppearance.project(state(inProject: true))

        XCTAssertEqual(add.title, CodeRepositoryActionsCopy.addToProject)
        XCTAssertEqual(add.systemImage, "plus")
        XCTAssertFalse(add.isSelected)
        XCTAssertEqual(linked.title, CodeRepositoryActionsCopy.inProject)
        XCTAssertEqual(linked.systemImage, "checkmark")
        XCTAssertTrue(linked.isSelected)
    }

    func testForkIsAnIconButtonNamedFork() {
        let fork = CodeRepositoryActionAppearance.fork(state())

        XCTAssertNil(fork.title)
        XCTAssertEqual(fork.systemImage, "arrow.triangle.branch")
        XCTAssertEqual(fork.accessibilityLabel, CodeRepositoryActionsCopy.fork)
    }
}
