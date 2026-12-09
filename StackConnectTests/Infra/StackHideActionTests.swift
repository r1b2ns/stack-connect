import XCTest
@testable import StackConnect

/// The app's own "hide from this list" action (stored as `isArchived`): its
/// Hide / Show copy and eye icons, shared by the app, project and repository
/// lists.
final class StackHideActionTests: XCTestCase {

    // MARK: - Action

    func testAVisibleItemOffersHideWithTheSlashedEye() {
        XCTAssertEqual(StackHideAction.title(isHidden: false), "Hide")
        XCTAssertEqual(StackHideAction.systemImage(isHidden: false), "eye.slash")
    }

    func testAHiddenItemOffersShowWithTheEye() {
        XCTAssertEqual(StackHideAction.title(isHidden: true), "Show")
        XCTAssertEqual(StackHideAction.systemImage(isHidden: true), "eye")
    }

    // MARK: - State and lists

    func testTheHiddenStateAndListsUseTheSlashedEye() {
        XCTAssertEqual(StackHideAction.hiddenTitle, "Hidden")
        XCTAssertEqual(StackHideAction.hiddenSystemImage, "eye.slash")
        XCTAssertEqual(StackHideAction.hiddenAppsTitle, "Hidden Apps")
        XCTAssertEqual(ArchivedCodeRepositoriesCopy.title, "Hidden Repositories")
    }

    // MARK: - Toasts

    func testToastsFollowTheNewState() {
        XCTAssertEqual(StackHideAction.appToast(isHidden: true), "App hidden")
        XCTAssertEqual(StackHideAction.appToast(isHidden: false), "App visible again")
        XCTAssertEqual(StackHideAction.repositoryToast(isHidden: true), "Repository hidden")
        XCTAssertEqual(StackHideAction.repositoryToast(isHidden: false), "Repository visible again")
        XCTAssertEqual(StackHideAction.stateToast(isHidden: true), "Hidden")
        XCTAssertEqual(StackHideAction.stateToast(isHidden: false), "Visible")
        XCTAssertEqual(StackHideAction.toastSystemImage(isHidden: true), "eye.slash")
        XCTAssertEqual(StackHideAction.toastSystemImage(isHidden: false), "eye")
    }

    // MARK: - Portuguese

    func testPortugueseUsesEsconderAndMostrar() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "pt-BR", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))

        XCTAssertEqual(String(localized: "hideItem.action.hide", bundle: bundle), "Esconder")
        XCTAssertEqual(String(localized: "hideItem.action.show", bundle: bundle), "Mostrar")
        XCTAssertEqual(String(localized: "hideItem.state.hidden", bundle: bundle), "Escondido")
        XCTAssertEqual(String(localized: "hideItem.state.visible", bundle: bundle), "Visível")
        XCTAssertEqual(String(localized: "Hidden Apps", bundle: bundle), "Apps escondidos")
        XCTAssertEqual(String(localized: "App visible again", bundle: bundle), "App visível de novo")
    }

    func testTheReportsHideKeepsItsOwnTranslation() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "pt-BR", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))

        // The reports screen's plain "Hide" / "Hidden" keys are a different
        // string from the hide-from-list action's.
        XCTAssertEqual(String(localized: "Hide", bundle: bundle), "Ocultar")
        XCTAssertEqual(String(localized: "Hidden", bundle: bundle), "Ocultos")
    }
}
