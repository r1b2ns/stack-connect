import Foundation

/// The locale to format values with so they match the language the app is
/// actually showing.
///
/// `Locale.current` follows the device language, but the bundle may resolve
/// a different localization (e.g. the device prefers a language the app
/// doesn't ship, or the per-app language differs). Formatting with
/// `Locale.current` then mixes languages on one screen: English labels next
/// to "19 min et 17 s" / "avant-hier". This takes the language from the
/// localization the bundle picked and keeps everything else (region, hour
/// cycle, calendar, first weekday...) from the user's current locale.
///
/// Public only so the widget views compiled into the unit-test target (which
/// see this module without `@testable`) can use `Locale.app`; the widget
/// extension compiles its own copy of this file.
public enum AppLocale {

    /// The app's formatting locale, for `Bundle.main` and `Locale.current`.
    public static var current: Locale {
        resolve(preferredLocalizations: Bundle.main.preferredLocalizations, current: .current)
    }

    /// - Parameters:
    ///   - preferredLocalizations: The bundle's resolved localizations, best
    ///     first (`Bundle.preferredLocalizations`).
    ///   - current: The user's locale; its region and preferences are kept.
    public static func resolve(preferredLocalizations: [String], current: Locale) -> Locale {
        guard let localization = preferredLocalizations.first,
              localization.caseInsensitiveCompare("Base") != .orderedSame else {
            return current
        }
        let language = Locale.Language(identifier: localization)
        guard let languageCode = language.languageCode else { return current }
        // Same language already (and no explicit script/variant to apply):
        // keep the user's locale untouched.
        if current.language.languageCode == languageCode,
           language.script == nil || language.script == current.language.script,
           language.region == nil || language.region == current.language.region {
            return current
        }
        var components = Locale.Components(locale: current)
        components.languageComponents = Locale.Language.Components(identifier: localization)
        // Setting the language drops the region; put the user's back so the
        // clock, units and calendar stay theirs ("en" + France -> 24h clock).
        components.region = current.region
        return Locale(components: components)
    }
}

extension Locale {
    /// The locale formatted values should use: the language the app is
    /// showing, with the user's region. See `AppLocale`.
    public static var app: Locale { AppLocale.current }
}
