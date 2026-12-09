import XCTest
@testable import StackConnect

/// Formatted values follow the language the app shows, not the device's,
/// while keeping the user's region (regression: an English run detail showed
/// "19 min et 17 s" and "avant-hier" on a French-region device).
final class AppLocaleTests: XCTestCase {

    // MARK: - Resolution

    func testBundleLanguageWinsOverADifferentCurrentLanguage() {
        let locale = AppLocale.resolve(preferredLocalizations: ["en"], current: Locale(identifier: "fr_FR"))

        XCTAssertEqual(locale.language.languageCode, "en")
        XCTAssertEqual(locale.region, "FR", "The user's region is kept")
    }

    func testBundleLanguageWithRegionKeepsTheUsersRegion() {
        let locale = AppLocale.resolve(preferredLocalizations: ["pt-BR", "en"], current: Locale(identifier: "en_US"))

        XCTAssertEqual(locale.language.languageCode, "pt")
        XCTAssertEqual(locale.language.region, "BR", "The localization's variant is kept for the language")
        XCTAssertEqual(locale.region, "US", "The user's region still drives region formats")
    }

    func testSameLanguageKeepsTheCurrentLocaleUntouched() {
        let current = Locale(identifier: "fr_FR")

        XCTAssertEqual(AppLocale.resolve(preferredLocalizations: ["fr"], current: current), current)
    }

    func testNoUsableLocalizationFallsBackToTheCurrentLocale() {
        let current = Locale(identifier: "fr_FR")

        XCTAssertEqual(AppLocale.resolve(preferredLocalizations: [], current: current), current)
        XCTAssertEqual(AppLocale.resolve(preferredLocalizations: ["Base"], current: current), current)
    }

    // MARK: - Formatting

    func testRunDurationIsFormattedInTheBundleLanguage() {
        let locale = AppLocale.resolve(preferredLocalizations: ["en"], current: Locale(identifier: "fr_FR"))

        let text = Duration.seconds(1157).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated).locale(locale))

        XCTAssertTrue(text.contains("min"), text)
        XCTAssertFalse(text.contains("et"), "No French conjunction in an English UI: \(text)")
    }

    func testRelativeDateIsFormattedInTheBundleLanguage() {
        let locale = AppLocale.resolve(preferredLocalizations: ["en"], current: Locale(identifier: "fr_FR"))
        let text = Date.now.addingTimeInterval(-2 * 86_400)
            .formatted(Date.RelativeFormatStyle(presentation: .named).locale(locale))

        XCTAssertFalse(text.contains("avant") || text.contains("il y a"), "No French relative date in an English UI: \(text)")
    }

    /// The `formatted(date:time:)` sites were rewritten to
    /// `Date.FormatStyle(date:time:locale: .app)`: month names follow the app.
    func testAbbreviatedDateIsFormattedInTheBundleLanguage() {
        let locale = AppLocale.resolve(preferredLocalizations: ["en"], current: Locale(identifier: "fr_FR"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 2, day: 3, hour: 12)) ?? .now

        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale)
        style.timeZone = calendar.timeZone
        let text = date.formatted(style)

        XCTAssertTrue(text.contains("Feb"), "English month name: \(text)")
        XCTAssertFalse(text.contains("févr"), text)
    }

    func testListIsFormattedInTheBundleLanguage() {
        let locale = AppLocale.resolve(preferredLocalizations: ["en"], current: Locale(identifier: "fr_FR"))

        XCTAssertEqual(["Build", "Deploy"].formatted(.list(type: .and).locale(locale)), "Build and Deploy")
    }

    func testTimeKeepsTheUsersRegionalClock() {
        let locale = AppLocale.resolve(preferredLocalizations: ["en"], current: Locale(identifier: "fr_FR"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let date = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 14, minute: 57)) ?? .now

        var style = Date.FormatStyle(date: .omitted, time: .shortened).locale(locale)
        style.timeZone = calendar.timeZone
        let text = date.formatted(style)

        XCTAssertTrue(text.contains("14:57"), "A French region keeps its 24-hour clock: \(text)")
    }
}
