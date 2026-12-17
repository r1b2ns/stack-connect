import UIKit
import XCTest
@testable import StackConnect

/// `StackProjectIcon` coding (old projects, unknown kinds, unsafe values),
/// initials and the tile's fallbacks.
final class StackProjectIconModelTests: XCTestCase {

    private func decodeProject(_ raw: String) throws -> StackProject {
        try JSONDecoder().decode(StackProject.self, from: Data(raw.utf8))
    }

    private func projectJSON(icon: String) -> String {
        #"{"id":"5C0FFEE0-0000-4000-8000-000000000009","name":"Contoso","createdAt":0,"sortIndex":0,"items":[{"type":"appStoreApp","accountId":"asc","appId":"1001"}],"icon":\#(icon)}"#
    }

    // MARK: - Coding

    /// Projects saved before icons existed keep the default look.
    func testAProjectWithoutAnIconDecodes() throws {
        let raw = #"{"id":"5C0FFEE0-0000-4000-8000-000000000002","name":"Old","createdAt":0,"sortIndex":2,"color":"green","items":[]}"#

        let project = try decodeProject(raw)

        XCTAssertNil(project.icon)
        XCTAssertEqual(project.color, .green)
        XCTAssertEqual(project.appearance, StackProjectAppearance(color: .green, icon: nil))
    }

    func testEveryIconKindRoundTrips() throws {
        let icons: [StackProjectIcon] = [
            .initials, .symbol("bolt.fill"), .photo(fileName: "A1B2.jpg"), .app(StackProjectFixtures.iosItem)
        ]
        for icon in icons {
            let project = StackProject(name: "Contoso", items: [StackProjectFixtures.iosItem],
                                       createdAt: Date(timeIntervalSince1970: 0), color: .purple, icon: icon)

            let decoded = try JSONDecoder().decode(StackProject.self, from: JSONEncoder().encode(project))

            XCTAssertEqual(decoded, project, "\(icon)")
        }
    }

    func testTheIconIsAFlatObjectWithAStableType() throws {
        let data = try JSONEncoder().encode(StackProjectIcon.app(StackProjectFixtures.iosItem))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)

        XCTAssertEqual(object, ["type": "app", "item": ["type": "appStoreApp", "accountId": "asc", "appId": "1001"]])
    }

    /// A kind written by a newer version reads as the default look, and the
    /// project itself still loads.
    func testAnUnknownIconKindReadsAsTheDefaultLook() throws {
        let project = try decodeProject(projectJSON(icon: #"{"type":"emoji","value":"🚀"}"#))

        XCTAssertNil(project.icon)
        XCTAssertEqual(project.name, "Contoso")
    }

    /// A stored file name can never point outside the photos folder.
    func testAPhotoPathOutsideTheStoreIsRejected() throws {
        for name in ["../secrets.jpg", "a/b.jpg", ".hidden", ""] {
            let project = try decodeProject(projectJSON(icon: #"{"type":"photo","fileName":"\#(name)"}"#))
            XCTAssertNil(project.icon, name)
        }
    }

    /// Repositories and Firebase projects have no store icon.
    func testAnItemWithoutAStoreIconCantBeTheIcon() throws {
        let project = try decodeProject(projectJSON(icon: #"{"type":"app","item":{"type":"firebaseProject","accountId":"fb","projectId":"p"}}"#))

        XCTAssertNil(project.icon)
    }

    // MARK: - Initials

    func testInitials() {
        XCTAssertEqual(StackProjectIcon.initials(of: "Contoso Mobile"), "VM")
        XCTAssertEqual(StackProjectIcon.initials(of: "contoso"), "V")
        XCTAssertEqual(StackProjectIcon.initials(of: "  acme – checkout web  "), "AC")
        XCTAssertNil(StackProjectIcon.initials(of: "  — !! "))
    }

    // MARK: - Tile

    private func tile(name: String = "Contoso Mobile", icon: StackProjectIcon?, items: [StackProjectItem] = [StackProjectFixtures.iosItem],
                      color: StackProjectColor? = .pink) -> StackProjectTile {
        StackProjectTile(
            name: name, appearance: StackProjectAppearance(color: color, icon: icon), items: items,
            photoURL: { URL(fileURLWithPath: "/store/\($0)") },
            app: { item in
                item == StackProjectFixtures.iosItem ? (URL(string: "https://example.com/icon.png")!, "Contoso") : nil
            }
        )
    }

    func testTheTileOfEachKind() {
        XCTAssertEqual(tile(icon: nil), StackProjectTile(content: .symbol(StackProjectIcon.defaultSymbol), color: .pink))
        XCTAssertEqual(tile(icon: .initials).content, .initials("VM"))
        XCTAssertEqual(tile(icon: .symbol("leaf.fill")).content, .symbol("leaf.fill"))
        XCTAssertEqual(tile(icon: .photo(fileName: "p.jpg")).content, .photo(URL(fileURLWithPath: "/store/p.jpg")))
        XCTAssertEqual(tile(icon: .app(StackProjectFixtures.iosItem)).content,
                       .app(iconURL: URL(string: "https://example.com/icon.png")!, title: "Contoso"))
    }

    /// The app is no longer linked (or its icon is unknown): the default look
    /// on the project's color.
    func testAnUnlinkedAppFallsBackToTheDefaultLook() {
        let unlinked = tile(icon: .app(StackProjectFixtures.iosItem), items: [StackProjectFixtures.azureItem])
        let unknownIcon = tile(icon: .app(StackProjectFixtures.androidItem), items: [StackProjectFixtures.androidItem])

        XCTAssertEqual(unlinked, StackProjectTile(content: .symbol(StackProjectIcon.defaultSymbol), color: .pink))
        XCTAssertEqual(unknownIcon.content, .symbol(StackProjectIcon.defaultSymbol))

        let project = StackProject(name: "Contoso", items: [StackProjectFixtures.azureItem], icon: .app(StackProjectFixtures.iosItem))
        XCTAssertNil(project.effectiveIcon, "the stored reference stays, the drawn icon falls back")
        XCTAssertEqual(project.icon, .app(StackProjectFixtures.iosItem))
    }

    func testOtherFallbacks() {
        XCTAssertEqual(tile(name: "!!", icon: .initials).content, .symbol(StackProjectIcon.defaultSymbol), "a name without letters")
        XCTAssertEqual(tile(icon: .symbol("rocket.fill")).content, .symbol(StackProjectIcon.defaultSymbol), "a symbol this version doesn't offer")
    }

    func testAStagedPhotoWins() {
        let staged = URL(fileURLWithPath: "/staging/s.jpg")
        let tile = StackProjectTile(name: "V", appearance: StackProjectAppearance(icon: .initials), items: [], stagedPhoto: staged,
                                    photoURL: { URL(fileURLWithPath: $0) }, app: { _ in nil })

        XCTAssertEqual(tile.content, .photo(staged))
    }

    func testTheSymbolCatalog() {
        XCTAssertEqual(StackProjectIcon.symbols.first, StackProjectIcon.defaultSymbol)
        XCTAssertEqual(StackProjectIcon.symbols.count, 55)
        XCTAssertEqual(Set(StackProjectIcon.symbols).count, StackProjectIcon.symbols.count, "no duplicates")
        for symbol in StackProjectIcon.symbols {
            XCTAssertNotEqual(StackProjectIconCopy.symbolName(symbol), StackProjectIconCopy.symbolTab, "\(symbol) has a VoiceOver name")
            XCTAssertFalse(StackProjectIconCopy.symbolName(symbol).isEmpty, "\(symbol) has a non-empty VoiceOver name")
        }
    }

    /// Every offered name is a real SF Symbol (a typo would draw nothing).
    func testEverySymbolExists() {
        for symbol in StackProjectIcon.symbols {
            XCTAssertNotNil(UIImage(systemName: symbol), "\(symbol) is an SF Symbol")
        }
    }

    /// The VoiceOver names are unique, so two cells never read the same.
    func testTheSymbolNamesAreUnique() {
        let names = StackProjectIcon.symbols.map(StackProjectIconCopy.symbolName)
        XCTAssertEqual(Set(names).count, names.count)
    }

    func testTheSectionsHoldEverySymbolExactlyOnce() {
        let sections = StackProjectIcon.SymbolSection.allCases
        let flattened = sections.flatMap(\.symbols)

        XCTAssertEqual(flattened, StackProjectIcon.symbols, "the catalog is the sections, in order")
        XCTAssertEqual(Set(flattened).count, flattened.count, "no symbol in two sections")
        XCTAssertEqual(sections.first, .general)
        XCTAssertEqual(StackProjectIcon.SymbolSection.general.symbols.first, StackProjectIcon.defaultSymbol, "the default leads the first section")
        for section in sections {
            XCTAssertFalse(section.symbols.isEmpty, "\(section) has symbols")
            XCTAssertFalse(StackProjectIconCopy.title(of: section).isEmpty, "\(section) has a title")
        }
        XCTAssertEqual(Set(sections.map(StackProjectIconCopy.title(of:))).count, sections.count, "distinct titles")
    }

    /// The symbols offered before the catalog grew keep decoding and drawing
    /// as themselves: their stored names never change.
    func testTheOriginalSymbolsStillDecode() throws {
        let original = [
            "square.stack.3d.up.fill", "bolt.fill", "folder.fill", "star.fill", "heart.fill", "cart.fill", "globe",
            "gamecontroller.fill", "leaf.fill", "briefcase.fill", "book.fill", "music.note", "car.fill",
            "cross.case.fill", "chart.bar.fill"
        ]
        for name in original {
            let project = try decodeProject(projectJSON(icon: #"{"type":"symbol","name":"\#(name)"}"#))

            XCTAssertEqual(project.icon, .symbol(name))
            XCTAssertTrue(StackProjectIcon.symbols.contains(name), "\(name) is still offered")
            XCTAssertEqual(tile(icon: .symbol(name)).content, .symbol(name), "\(name) draws as itself")
        }
    }
}
