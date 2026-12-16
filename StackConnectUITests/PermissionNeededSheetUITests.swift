import XCTest

/// Regression ("the text reads badly"): `StackPermissionNeededSheet`'s
/// permission pill took the provider's tint as its text colour (GitHub's
/// near-black vanished in dark mode) and the glass sheet let the list behind
/// bleed through. On fake data, GitLab's read-only token opens the sheet
/// from Star; the pill's own pixels must reach WCAG AA contrast (4.5:1)
/// between its text and its fill, in dark and in light.
final class PermissionNeededSheetUITests: XCTestCase {

    private var app: XCUIApplication!
    private var originalAppearance: XCUIDevice.Appearance = .unspecified

    override func setUpWithError() throws {
        continueAfterFailure = false
        originalAppearance = XCUIDevice.shared.appearance
    }

    override func tearDownWithError() throws {
        app?.terminate()
        app = nil
        XCUIDevice.shared.appearance = originalAppearance
    }

    func testThePermissionPillReadsInDarkMode() {
        assertThePermissionPillReads(in: .dark, shot: "permission-sheet-dark")
    }

    func testThePermissionPillReadsInLightMode() {
        assertThePermissionPillReads(in: .light, shot: "permission-sheet-light")
    }

    // MARK: - Helpers

    private func assertThePermissionPillReads(in appearance: XCUIDevice.Appearance, shot: String,
                                              file: StaticString = #filePath, line: UInt = #line) {
        XCUIDevice.shared.appearance = appearance
        app = CodeNavigationUITest.launch(codeBrowsing: true, discovery: true, gitlab: true)
        app.openCodeRepository(CodeNavigationUITest.gitlabRepository)

        let star = app.buttons["codeRepositoryHome.star"].firstMatch
        XCTAssertTrue(star.waitForExistence(timeout: 15), "The Star button", file: file, line: line)
        star.tap()

        let sheet = app.element("codeCI.readOnlySheet")
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "The read-only sheet", file: file, line: line)
        let pill = app.element("permissionNeeded.permission")
        XCTAssertTrue(pill.waitForExistence(timeout: 5), "The permission pill", file: file, line: line)
        XCTAssertTrue(pill.isHittable, "The pill is on screen", file: file, line: line)
        XCTAssertFalse(pill.label.isEmpty, "The permission's name", file: file, line: line)

        // Let the presentation settle before sampling pixels.
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "settle")], timeout: 1)
        let full = XCTAttachment(screenshot: app.screenshot())
        full.name = shot
        full.lifetime = .keepAlways
        add(full)

        let ratio = Self.contrastRatio(of: pill.screenshot().image)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "Pill text vs fill contrast \(ratio)", file: file, line: line)
    }

    /// The contrast between the darkest and the lightest pixels of `image`:
    /// on the pill, its text and its fill.
    private static func contrastRatio(of image: UIImage) -> Double {
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        func channel(_ value: UInt8) -> Double {
            let c = Double(value) / 255
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        var darkest = 1.0, lightest = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let luminance = 0.2126 * channel(pixels[index]) + 0.7152 * channel(pixels[index + 1]) + 0.0722 * channel(pixels[index + 2])
            darkest = min(darkest, luminance)
            lightest = max(lightest, luminance)
        }
        return (lightest + 0.05) / (darkest + 0.05)
    }
}
