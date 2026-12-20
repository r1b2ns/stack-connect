import XCTest

/// Regression: the onboarding progress bar drifted off the screen's center
/// when only one of Back / Skip was shown, or when their localized titles
/// had different widths (French app lock step: no Back, "Passer"). The bar
/// must sit on the window's horizontal center on every step, including the
/// StackConnect Push pages (no Skip, Back only from the paywall on).
final class OnboardingTopBarUITests: PushOnboardingUITestCase {

    private let tolerance: CGFloat = 1

    func testProgressBarIsCenteredOnEveryKindOfStep() {
        launchOnboarding(language: "en", locale: "en_US")
        assertProgressCenteredThroughTheOnboarding()
    }

    func testProgressBarIsCenteredInFrench() {
        launchOnboarding(language: "fr", locale: "fr_FR")
        assertProgressCenteredThroughTheOnboarding()
    }

    // MARK: Helpers

    private var progress: XCUIElement { element("onboarding.progress") }
    private var pushProgress: XCUIElement { element("pushOnboarding.progress") }
    private var onboardingBack: XCUIElement { app.buttons["onboarding.back"] }
    private var onboardingSkip: XCUIElement { app.buttons["onboarding.skip"] }

    /// The whole onboarding in `language` (the push pages are always offered:
    /// the fake store has connected accounts), with an app lock the device
    /// "can" use so its step is offered.
    private func launchOnboarding(language: String, locale: String) {
        let app = XCUIApplication()
        app.launchArguments = [
            "-StackFakeData", "YES",
            "-StackFakeDataReset", "YES",
            "-StackFakeShowOnboarding", "YES",
            "-StackFakePushDelay", "50",
            "-StackFakeAppLock", "available",
            "-AppleLanguages", "(\(language))",
            "-AppleLocale", locale
        ]
        app.launchForUITests()
        self.app = app
    }

    /// Skips from the welcome pages to the first step with Back and Skip
    /// (the profile), on to the push pages (neither Back nor Skip on the
    /// first page, Back from page 2 on, the permission page included),
    /// declines the paywall and
    /// ends on the app lock step (Skip and no Back), checking the bar on
    /// each kind of step.
    private func assertProgressCenteredThroughTheOnboarding(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(onboardingSkip.waitForExistence(timeout: launchTimeout), "The onboarding", file: file, line: line)

        skip(until: { self.progress.exists && self.onboardingBack.exists && self.onboardingSkip.exists },
             description: "a step with Back and Skip", file: file, line: line)
        assertCentered(progress, back: onboardingBack, skip: onboardingSkip, file: file, line: line)

        skip(until: { self.step("live").exists }, description: "the push pages", file: file, line: line)
        assertCentered(pushProgress, back: back, skip: nil, file: file, line: line)

        walkToPaywall(file: file, line: line)
        assertCentered(pushProgress, back: back, skip: nil, file: file, line: line)
        tapSecondary(file: file, line: line)

        XCTAssertTrue(waitFor({ self.progress.exists && !self.onboardingBack.exists && self.onboardingSkip.exists },
                              timeout: stepTimeout),
                      "Reached the app lock step (Skip and no Back)", file: file, line: line)
        assertCentered(progress, back: onboardingBack, skip: onboardingSkip, file: file, line: line)
    }

    private func skip(until condition: @escaping () -> Bool, description: String,
                      file: StaticString, line: UInt) {
        for _ in 0..<15 {
            if waitFor(condition, timeout: 2) { return }
            guard onboardingSkip.exists, onboardingSkip.isHittable else { continue }
            onboardingSkip.tap()
        }
        XCTAssertTrue(waitFor(condition, timeout: stepTimeout), "Reached \(description)", file: file, line: line)
    }

    private func waitFor(_ condition: @escaping () -> Bool, timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate { _, _ in condition() }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: nil)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    private func assertCentered(_ bar: XCUIElement, back: XCUIElement, skip: XCUIElement?,
                                file: StaticString, line: UInt) {
        XCTAssertTrue(bar.waitForExistence(timeout: stepTimeout), "The progress bar", file: file, line: line)
        let window = app.windows.firstMatch.frame
        let frame = bar.frame
        XCTAssertGreaterThan(frame.width, 0, "The progress bar has a width", file: file, line: line)
        XCTAssertEqual(frame.midX, window.midX, accuracy: tolerance,
                       "Progress bar midX \(frame.midX) should be the window's midX \(window.midX) "
                       + "(Back: \(back.exists), Skip: \(skip?.exists ?? false))",
                       file: file, line: line)
        if back.exists {
            XCTAssertLessThanOrEqual(back.frame.maxX, frame.minX, "Back does not cover the bar", file: file, line: line)
        }
        if let skip, skip.exists {
            XCTAssertGreaterThanOrEqual(skip.frame.minX, frame.maxX, "Skip does not cover the bar", file: file, line: line)
        }
    }
}
